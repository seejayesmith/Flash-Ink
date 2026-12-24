import { defineSecret } from 'firebase-functions/params';
import { HttpsError, onCall } from 'firebase-functions/v2/https';
import { admin, db } from './firebase';
import { normalizeBookingId } from './escrow';
import { formatUsdFromCents, getStripeClient } from './payments';
import { extractDateKey } from './schedule';

const stripeSecretKey = defineSecret('STRIPE_SECRET_KEY');

export const DEFAULT_CANCELLATION_WINDOW_HOURS = 48;

const activeCancelsInFlight = new Set<string>();

export type CancellationAction = 'artist_cancel' | 'client_cancel' | 'no_show';
export type CancellationFinancialOutcome =
  | 'full_refund_to_client'
  | 'forfeit_to_artist'
  | 'no_escrow_cancel';

export interface CancellationPolicyDecision {
  outcome: CancellationFinancialOutcome;
  bookingStatus: 'cancelled' | 'no_show';
  escrowStatusTarget: 'refunded' | 'forfeited_to_artist' | 'canceled';
  windowHours: number;
  hoursUntilAppointment: number | null;
}

function zonedWallClockToUtcMs(
  year: number,
  month: number,
  day: number,
  hour: number,
  minute: number,
  timeZone: string
): number | null {
  try {
    const utcGuess = Date.UTC(year, month - 1, day, hour, minute, 0, 0);
    const formatter = new Intl.DateTimeFormat('en-US', {
      timeZone,
      hour12: false,
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
      second: '2-digit',
    });
    const parts = formatter.formatToParts(new Date(utcGuess));
    const lookup: Record<string, number> = {};
    for (const part of parts) {
      if (part.type !== 'literal') {
        lookup[part.type] = Number(part.value);
      }
    }
    const tzHour = lookup.hour === 24 ? 0 : lookup.hour;
    const asUtc = Date.UTC(
      lookup.year,
      lookup.month - 1,
      lookup.day,
      tzHour,
      lookup.minute,
      lookup.second || 0,
      0
    );
    const offsetMs = asUtc - utcGuess;
    return utcGuess - offsetMs;
  } catch (_) {
    return null;
  }
}

/**
 * Resolves the scheduled appointment start timestamp in epoch milliseconds
 * from `selectedDate` (YYYY-MM-DD or ISO), optional `startMinutes` from midnight,
 * and optional studio IANA `timeZone`.
 */
export function resolveAppointmentStartMs(
  selectedDate: unknown,
  startMinutes?: unknown,
  timeZone?: unknown
): number | null {
  const raw = typeof selectedDate === 'string' ? selectedDate.trim() : '';
  if (!raw) return null;

  const hasStartMinutes =
    typeof startMinutes === 'number' && Number.isFinite(startMinutes);

  if (hasStartMinutes) {
    const dateKey = extractDateKey(raw);
    const dateMatch = dateKey ? /^(\d{4})-(\d{2})-(\d{2})$/.exec(dateKey) : null;
    if (dateMatch) {
      const year = Number(dateMatch[1]);
      const month = Number(dateMatch[2]);
      const day = Number(dateMatch[3]);
      const mins = Math.max(0, Math.min(23 * 60 + 59, Math.floor(startMinutes)));
      const hour = Math.floor(mins / 60);
      const minute = mins % 60;
      const cleanTz = typeof timeZone === 'string' ? timeZone.trim() : '';
      if (cleanTz) {
        const zoned = zonedWallClockToUtcMs(
          year,
          month,
          day,
          hour,
          minute,
          cleanTz
        );
        if (zoned !== null) return zoned;
      }
      return Date.UTC(year, month - 1, day, hour, minute, 0, 0);
    }
  }

  const dateOnlyMatch = /^(\d{4})-(\d{2})-(\d{2})$/.exec(raw);
  if (dateOnlyMatch) {
    const year = Number(dateOnlyMatch[1]);
    const month = Number(dateOnlyMatch[2]) - 1;
    const day = Number(dateOnlyMatch[3]);
    return Date.UTC(year, month, day, 12, 0, 0, 0);
  }

  const parsed = Date.parse(raw);
  return Number.isNaN(parsed) ? null : parsed;
}

/**
 * Resolves an artist's configured cancellation notice window in hours (default 48h).
 */
export function resolveCancellationWindowHours(
  artistData: Record<string, unknown>
): number {
  const raw = artistData.cancellationWindowHours;
  if (typeof raw === 'number' && Number.isFinite(raw) && raw >= 0 && raw <= 336) {
    return Math.floor(raw);
  }
  return DEFAULT_CANCELLATION_WINDOW_HOURS;
}

/**
 * Pure policy engine deciding whether a cancellation/no-show triggers a full Stripe refund
 * to the client or forfeits the held deposit to the artist's connected Stripe account.
 */
export function evaluateCancellationPolicy(params: {
  action: CancellationAction;
  escrowStatus: unknown;
  appointmentStartMs: number | null;
  nowMs?: number;
  cancellationWindowHours?: number;
}): CancellationPolicyDecision {
  const nowMs = params.nowMs ?? Date.now();
  const windowHours =
    typeof params.cancellationWindowHours === 'number' &&
    Number.isFinite(params.cancellationWindowHours) &&
    params.cancellationWindowHours >= 0
      ? Math.floor(params.cancellationWindowHours)
      : DEFAULT_CANCELLATION_WINDOW_HOURS;

  const escrow = String(params.escrowStatus || '').trim().toLowerCase();
  const hoursUntil =
    params.appointmentStartMs !== null
      ? (params.appointmentStartMs - nowMs) / (60 * 60 * 1000)
      : null;

  if (escrow !== 'held') {
    return {
      outcome: 'no_escrow_cancel',
      bookingStatus: params.action === 'no_show' ? 'no_show' : 'cancelled',
      escrowStatusTarget: 'canceled',
      windowHours,
      hoursUntilAppointment: hoursUntil,
    };
  }

  if (params.action === 'artist_cancel') {
    return {
      outcome: 'full_refund_to_client',
      bookingStatus: 'cancelled',
      escrowStatusTarget: 'refunded',
      windowHours,
      hoursUntilAppointment: hoursUntil,
    };
  }

  if (params.action === 'no_show') {
    return {
      outcome: 'forfeit_to_artist',
      bookingStatus: 'no_show',
      escrowStatusTarget: 'forfeited_to_artist',
      windowHours,
      hoursUntilAppointment: hoursUntil,
    };
  }

  // Client-initiated cancellation: full refund if outside notice window; forfeit if late.
  const isWithinNoticeWindow =
    hoursUntil !== null ? hoursUntil >= windowHours : true;

  if (isWithinNoticeWindow) {
    return {
      outcome: 'full_refund_to_client',
      bookingStatus: 'cancelled',
      escrowStatusTarget: 'refunded',
      windowHours,
      hoursUntilAppointment: hoursUntil,
    };
  }

  return {
    outcome: 'forfeit_to_artist',
    bookingStatus: 'cancelled',
    escrowStatusTarget: 'forfeited_to_artist',
    windowHours,
    hoursUntilAppointment: hoursUntil,
  };
}

async function resolveBookingDocIdForCancel(
  rawBookingId?: unknown,
  rawAppointmentId?: unknown
): Promise<string> {
  const directId = normalizeBookingId(rawBookingId);
  if (directId) {
    const snap = await db.collection('bookings').doc(directId).get();
    if (snap.exists) return directId;
  }

  const aptId = typeof rawAppointmentId === 'string' ? rawAppointmentId.trim() : '';
  if (aptId) {
    const stripped = normalizeBookingId(aptId);
    if (stripped && stripped !== directId) {
      const snap = await db.collection('bookings').doc(stripped).get();
      if (snap.exists) return stripped;
    }
    const aptSnap = await db.collection('appointments').doc(aptId).get();
    if (aptSnap.exists) {
      const linkedBookingId = normalizeBookingId(aptSnap.data()?.bookingId);
      if (linkedBookingId) return linkedBookingId;
    }
  }

  return directId || normalizeBookingId(rawAppointmentId);
}

/**
 * Callable Cloud Function: Cancel Booking or Mark No-Show with Policy-Based Stripe Refund/Forfeit.
 *
 * - Artist cancel -> 100% full Stripe refund to the client.
 * - Client cancel >= 48h (or artist's configured window) before session -> 100% full Stripe refund.
 * - Client cancel < 48h before session -> Held deposit transferred to artist's Stripe Connect account.
 * - Artist marks No-Show (once session start time has passed) -> Held deposit transferred to artist.
 */
export const cancelBookingWithRefund = onCall(
  { secrets: [stripeSecretKey] },
  async (request) => {
    if (!request.auth || !request.auth.uid) {
      throw new HttpsError(
        'unauthenticated',
        'Please sign in to cancel or update this appointment.'
      );
    }
    if (request.auth.token?.firebase?.sign_in_provider === 'anonymous') {
      throw new HttpsError(
        'unauthenticated',
        'Please sign in to your account to manage bookings.'
      );
    }

    const callerUid = request.auth.uid;
    const data = (request.data || {}) as {
      bookingId?: string;
      appointmentId?: string;
      reason?: string;
      isNoShow?: boolean;
    };

    const bookingId = await resolveBookingDocIdForCancel(
      data.bookingId,
      data.appointmentId
    );
    if (!bookingId) {
      throw new HttpsError('invalid-argument', 'A valid bookingId is required.');
    }

    const bookingRef = db.collection('bookings').doc(bookingId);
    const appointmentRef = db.collection('appointments').doc(`cal_${bookingId}`);

    const preBookingSnap = await bookingRef.get();
    if (!preBookingSnap.exists) {
      throw new HttpsError('not-found', 'Booking not found.');
    }

    const preBooking = (preBookingSnap.data() || {}) as Record<string, unknown>;
    const clientId = String(preBooking.clientId || '').trim();
    const artistId = String(preBooking.artistId || '').trim();
    const isArtistCaller = callerUid === artistId;
    const isClientCaller = callerUid === clientId;

    if (!isArtistCaller && !isClientCaller) {
      throw new HttpsError(
        'permission-denied',
        'You are not authorized to cancel this booking.'
      );
    }

    const isNoShow = data.isNoShow === true;
    if (isNoShow && !isArtistCaller) {
      throw new HttpsError(
        'permission-denied',
        'Only the artist can mark an appointment as a no-show.'
      );
    }

    const action: CancellationAction = isNoShow
      ? 'no_show'
      : isArtistCaller
        ? 'artist_cancel'
        : 'client_cancel';

    const artistRef = db.collection('artists').doc(artistId);
    const financialsRef = artistRef.collection('private').doc('financials');
    const [artistSnap, financialsSnap] = await Promise.all([
      artistRef.get(),
      financialsRef.get(),
    ]);
    const artistData = (artistSnap.exists ? artistSnap.data() : {}) as Record<
      string,
      unknown
    >;
    const financialsData = (
      financialsSnap.exists ? financialsSnap.data() : {}
    ) as Record<string, unknown>;

    const windowHours = resolveCancellationWindowHours(artistData);
    const appointmentStartMs = resolveAppointmentStartMs(
      preBooking.selectedDateKey || preBooking.selectedDate,
      preBooking.startMinutes,
      preBooking.studioTimeZone || artistData.timeZone
    );
    const nowMs = Date.now();

    if (isNoShow && appointmentStartMs !== null && nowMs < appointmentStartMs) {
      throw new HttpsError(
        'failed-precondition',
        'You can only mark a client as a no-show after the scheduled start time.'
      );
    }

    const reason =
      typeof data.reason === 'string' && data.reason.trim().length > 0
        ? data.reason.trim().slice(0, 300)
        : isNoShow
          ? 'Client no-show'
          : isArtistCaller
            ? 'Cancelled by artist'
            : 'Cancelled by client';

    const isLocalCancelInFlight = activeCancelsInFlight.has(bookingId);
    activeCancelsInFlight.add(bookingId);

    try {
      // Atomically claim transition lock on the booking.
      const claimResult = await db.runTransaction(async (tx) => {
        const snap = await tx.get(bookingRef);
        if (!snap.exists) {
          throw new HttpsError('not-found', 'Booking not found.');
        }
        const bData = (snap.data() || {}) as Record<string, unknown>;
        const currentStatus = String(bData.status || '').trim().toLowerCase();
        const currentEscrow = String(bData.escrowStatus || '').trim().toLowerCase();

        if (
          currentStatus === 'cancelled' ||
          currentStatus === 'canceled' ||
          currentStatus === 'refunded' ||
          currentStatus === 'no_show'
        ) {
          return {
            alreadyProcessed: true as const,
            decision: null,
            outcome: (currentEscrow === 'forfeited_to_artist'
              ? 'forfeit_to_artist'
              : currentEscrow === 'refunded'
                ? 'full_refund_to_client'
                : 'no_escrow_cancel') as CancellationFinancialOutcome,
            paymentIntentId: String(
              bData.stripePaymentIntentId || bData.paymentIntentId || ''
            ).trim(),
            chargeId: String(bData.chargeId || '').trim(),
            transferGroup: String(bData.transferGroup || `booking_${bookingId}`),
            depositCents:
              typeof bData.artistPayoutCents === 'number'
                ? Math.round(bData.artistPayoutCents)
                : typeof bData.depositPaidCents === 'number'
                  ? Math.round(bData.depositPaidCents)
                  : 0,
            totalChargeCents:
              typeof bData.totalChargeCents === 'number'
                ? Math.round(bData.totalChargeCents)
                : 0,
            refundId: String(bData.stripeRefundId || '').trim(),
            transferId: String(bData.stripeTransferId || '').trim(),
            flashId: String(bData.flashId || '').trim(),
            flashTitle: String(bData.flashTitle || 'Tattoo Session').trim(),
            clientName: String(bData.clientName || 'Client').trim(),
            artistName: String(bData.artistName || 'Artist').trim(),
            promoReserved: bData.promoReserved === true,
            promoRestored: bData.promoRestored === true,
          };
        }

        if (currentEscrow === 'released' || currentStatus === 'completed') {
          throw new HttpsError(
            'failed-precondition',
            'This appointment has already been checked in and its deposit released.'
          );
        }
        if (currentEscrow === 'releasing') {
          throw new HttpsError(
            'aborted',
            'A payment update is already in progress for this booking. Please wait a moment.'
          );
        }

        const isOrphanedCancelLock =
          (currentEscrow === 'refunding' || currentEscrow === 'forfeiting') &&
          !isLocalCancelInFlight;

        if (
          (currentEscrow === 'refunding' || currentEscrow === 'forfeiting') &&
          isLocalCancelInFlight
        ) {
          throw new HttpsError(
            'aborted',
            'A payment update is already in progress for this booking. Please wait a moment.'
          );
        }

        const decision = evaluateCancellationPolicy({
          action,
          escrowStatus: isOrphanedCancelLock ? 'held' : currentEscrow,
          appointmentStartMs,
          nowMs,
          cancellationWindowHours: windowHours,
        });

        const lockEscrow =
          decision.outcome === 'full_refund_to_client'
            ? 'refunding'
            : decision.outcome === 'forfeit_to_artist'
              ? 'forfeiting'
              : 'canceled';

        tx.set(
          bookingRef,
          {
            escrowStatus: lockEscrow,
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
          },
          { merge: true }
        );

        return {
          alreadyProcessed: false as const,
          decision,
          outcome: decision.outcome,
          paymentIntentId: String(
            bData.stripePaymentIntentId || bData.paymentIntentId || ''
          ).trim(),
          chargeId: String(bData.chargeId || '').trim(),
          transferGroup: String(bData.transferGroup || `booking_${bookingId}`),
          depositCents:
            typeof bData.artistPayoutCents === 'number'
              ? Math.round(bData.artistPayoutCents)
              : typeof bData.depositPaidCents === 'number'
                ? Math.round(bData.depositPaidCents)
                : typeof bData.depositAmountCents === 'number'
                  ? Math.round(bData.depositAmountCents)
                  : 0,
          totalChargeCents:
            typeof bData.totalChargeCents === 'number'
              ? Math.round(bData.totalChargeCents)
              : 0,
          refundId: '',
          transferId: '',
          flashId: String(bData.flashId || '').trim(),
          flashTitle: String(bData.flashTitle || 'Tattoo Session').trim(),
          clientName: String(bData.clientName || 'Client').trim(),
          artistName: String(bData.artistName || 'Artist').trim(),
          promoReserved: bData.promoReserved === true,
          promoRestored: bData.promoRestored === true,
        };
      });

      if (claimResult.alreadyProcessed) {
        return {
          cancelled: true,
          alreadyProcessed: true,
          bookingId,
          outcome: claimResult.outcome,
          refundId: claimResult.refundId || null,
          transferId: claimResult.transferId || null,
          amountCents:
            claimResult.outcome === 'full_refund_to_client'
              ? claimResult.totalChargeCents || claimResult.depositCents
              : claimResult.depositCents,
        };
      }

      const decision = claimResult.decision!;
      let stripeRefundId = '';
      let stripeTransferId = '';

      // Execute Stripe refund or artist forfeit transfer.
      try {
        if (decision.outcome === 'full_refund_to_client') {
          if (!claimResult.paymentIntentId) {
            throw new HttpsError(
              'failed-precondition',
              'Cannot issue refund because no Stripe PaymentIntent is linked to this booking.'
            );
          }
          const stripe = getStripeClient();
          const refund = await stripe.refunds.create(
            {
              payment_intent: claimResult.paymentIntentId,
              reason: 'requested_by_customer',
              metadata: {
                booking_id: bookingId,
                cancelled_by_role: isArtistCaller ? 'artist' : 'client',
                cancellation_reason: reason,
              },
            },
            { idempotencyKey: `cancel_refund_${bookingId}` }
          );
          stripeRefundId = refund.id;
        } else if (decision.outcome === 'forfeit_to_artist') {
          const artistStripeAccountId = String(
            financialsData.stripeAccountId || ''
          ).trim();
          if (!artistStripeAccountId.startsWith('acct_')) {
            throw new HttpsError(
              'failed-precondition',
              'Artist does not have a connected Stripe account to receive the forfeited deposit.'
            );
          }
          const stripe = getStripeClient();
          const transfer = await stripe.transfers.create(
            {
              amount: claimResult.depositCents,
              currency: 'usd',
              destination: artistStripeAccountId,
              transfer_group: claimResult.transferGroup,
              ...(claimResult.chargeId
                ? { source_transaction: claimResult.chargeId }
                : {}),
              description: isNoShow
                ? `Flash.Ink No-Show Deposit Forfeit: ${claimResult.flashTitle}`
                : `Flash.Ink Late Cancellation Deposit Forfeit: ${claimResult.flashTitle}`,
              metadata: {
                booking_id: bookingId,
                artist_id: artistId,
                client_id: clientId,
                outcome: decision.bookingStatus,
                cancellation_reason: reason,
              },
            },
            { idempotencyKey: `forfeit_transfer_${bookingId}` }
          );
          stripeTransferId = transfer.id;
        }
      } catch (err: unknown) {
        const message =
          err instanceof Error ? err.message : 'Stripe refund/transfer failed.';
        // Roll back escrowStatus to `held` if it was held before this call.
        if (decision.outcome !== 'no_escrow_cancel') {
          await bookingRef.set(
            {
              escrowStatus: 'held',
              lastCancelError: message,
              updatedAt: admin.firestore.FieldValue.serverTimestamp(),
            },
            { merge: true }
          );
        }
        if (err instanceof HttpsError) throw err;
        throw new HttpsError(
          'internal',
          `Unable to process payment adjustment with Stripe: ${message}`
        );
      }

      // Finalize Firestore booking, appointment, promo restoration, and notifications.
      const nowIso = new Date().toISOString();
      const amountCents =
        decision.outcome === 'full_refund_to_client'
          ? claimResult.totalChargeCents || claimResult.depositCents
          : claimResult.depositCents;
      const amountDisplay = formatUsdFromCents(amountCents);
      const shouldRestorePromo =
        decision.outcome === 'full_refund_to_client' &&
        claimResult.promoReserved &&
        !claimResult.promoRestored &&
        clientId.length > 0;

      try {
        await db.runTransaction(async (tx) => {
          const nowTs = admin.firestore.FieldValue.serverTimestamp();
          const userRef = shouldRestorePromo
            ? db.collection('users').doc(clientId)
            : null;
          const [aptSnap, userSnap] = await Promise.all([
            tx.get(appointmentRef),
            userRef ? tx.get(userRef) : Promise.resolve(null),
          ]);

          tx.set(
            bookingRef,
            {
              status:
                decision.outcome === 'full_refund_to_client'
                  ? 'refunded'
                  : decision.bookingStatus,
              escrowStatus: decision.escrowStatusTarget,
              cancellationReason: reason,
              cancelledByUid: callerUid,
              cancelledByRole: isArtistCaller ? 'artist' : 'client',
              cancelledAt: nowTs,
              ...(stripeRefundId ? { stripeRefundId } : {}),
              ...(stripeTransferId ? { stripeTransferId } : {}),
              ...(shouldRestorePromo ? { promoRestored: true } : {}),
              lastCancelError: admin.firestore.FieldValue.delete(),
              updatedAt: nowTs,
            },
            { merge: true }
          );

          if (aptSnap.exists) {
            tx.set(
              appointmentRef,
              {
                status: 'cancelled',
                escrowStatus: decision.escrowStatusTarget,
                cancellationReason: reason,
                ...(stripeRefundId ? { stripeRefundId } : {}),
                ...(stripeTransferId ? { stripeTransferId } : {}),
                updatedAt: nowIso,
              },
              { merge: true }
            );
          }

          if (userRef && userSnap && shouldRestorePromo) {
            const uData = (
              userSnap.exists ? userSnap.data() : {}
            ) as Record<string, unknown>;
            const currentRemaining =
              typeof uData.free_bookings_remaining === 'number'
                ? Math.max(0, Math.floor(uData.free_bookings_remaining))
                : 0;
            tx.set(
              userRef,
              {
                uid: clientId,
                free_bookings_remaining: currentRemaining + 1,
                updatedAt: nowTs,
              },
              { merge: true }
            );
          }

          const clientNotifBody =
            decision.outcome === 'full_refund_to_client'
              ? `Your appointment for "${claimResult.flashTitle}" was cancelled. A full $${amountDisplay} refund has been issued to your original payment method.`
              : decision.outcome === 'forfeit_to_artist'
                ? isNoShow
                  ? `Your "${claimResult.flashTitle}" session was marked as a no-show. Per studio policy, the $${amountDisplay} deposit was released to ${claimResult.artistName}.`
                  : `Your "${claimResult.flashTitle}" session was cancelled within ${windowHours} hours of start time. Per studio policy, the $${amountDisplay} deposit was released to ${claimResult.artistName}.`
                : `Your appointment for "${claimResult.flashTitle}" has been cancelled.`;

          const artistNotifBody =
            decision.outcome === 'full_refund_to_client'
              ? `"${claimResult.flashTitle}" with ${claimResult.clientName} was cancelled and the $${amountDisplay} deposit was refunded.`
              : decision.outcome === 'forfeit_to_artist'
                ? isNoShow
                  ? `${claimResult.clientName} was marked as a no-show for "${claimResult.flashTitle}". The $${amountDisplay} deposit was transferred to your Stripe account.`
                  : `${claimResult.clientName} cancelled "${claimResult.flashTitle}" late. The $${amountDisplay} deposit was transferred to your Stripe account.`
                : `"${claimResult.flashTitle}" with ${claimResult.clientName} was cancelled.`;

          const clientNotifId = `notif_cancel_client_${bookingId}`;
          tx.set(
            db.collection('notifications').doc(clientNotifId),
            {
              id: clientNotifId,
              senderId: artistId,
              recipientId: clientId,
              category: 'booking_cancelled',
              type: 'booking_cancelled',
              title: isNoShow ? 'Appointment Marked No-Show' : 'Appointment Cancelled',
              body: clientNotifBody,
              message: clientNotifBody,
              appointmentId: `cal_${bookingId}`,
              bookingId,
              createdAt: nowIso,
            },
            { merge: true }
          );

          const artistNotifId = `notif_cancel_artist_${bookingId}`;
          tx.set(
            db.collection('notifications').doc(artistNotifId),
            {
              id: artistNotifId,
              senderId: clientId,
              recipientId: artistId,
              category: 'booking_cancelled',
              type: 'booking_cancelled',
              title: isNoShow ? 'No-Show Recorded' : 'Appointment Cancelled',
              body: artistNotifBody,
              message: artistNotifBody,
              appointmentId: `cal_${bookingId}`,
              bookingId,
              createdAt: nowIso,
            },
            { merge: true }
          );
        });
      } catch (finalizeErr: unknown) {
        console.error(
          '[cancelBookingWithRefund] SPLIT_BRAIN_FINALIZE_FAILED: Stripe adjustment succeeded but Firestore finalization failed',
          JSON.stringify({
            bookingId,
            stripeRefundId,
            stripeTransferId,
            amountCents,
            outcome: decision.outcome,
            error:
              finalizeErr instanceof Error
                ? finalizeErr.message
                : String(finalizeErr),
          })
        );
        throw finalizeErr;
      }

      return {
        cancelled: true,
        alreadyProcessed: false,
        bookingId,
        outcome: decision.outcome,
        refundId: stripeRefundId || null,
        transferId: stripeTransferId || null,
        amountCents,
        windowHours,
      };
    } finally {
      activeCancelsInFlight.delete(bookingId);
    }
  }
);
