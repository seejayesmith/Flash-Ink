import * as crypto from 'crypto';
import { defineSecret } from 'firebase-functions/params';
import { HttpsError, onCall } from 'firebase-functions/v2/https';
import { admin, db } from './firebase';
import { formatUsdFromCents, getStripeClient } from './payments';

const stripeSecretKey = defineSecret('STRIPE_SECRET_KEY');

export const CHECK_IN_CODE_TTL_MS = 24 * 60 * 60 * 1000; // 24 hours
export const MAX_CHECK_IN_ATTEMPTS = 5;

const activeEscrowReleasesInFlight = new Set<string>();

/**
 * Strips any `cal_` calendar-appointment prefix to resolve the underlying booking ID.
 */
export function normalizeBookingId(rawId: unknown): string {
  const clean = typeof rawId === 'string' ? rawId.trim() : '';
  if (!clean) return '';
  return clean.startsWith('cal_') ? clean.slice(4) : clean;
}

/**
 * Generates a cryptographically secure 6-digit numeric check-in code.
 */
export function generateSixDigitCheckInCode(): string {
  return String(crypto.randomInt(100000, 1000000));
}

/**
 * Computes a salted SHA-256 hash of a booking's check-in code.
 */
export function hashCheckInCode(bookingId: string, code: string): string {
  const normalizedBooking = normalizeBookingId(bookingId);
  const normalizedCode = code.trim();
  return crypto
    .createHash('sha256')
    .update(`${normalizedBooking}:${normalizedCode}`)
    .digest('hex');
}

/**
 * Constant-time verification of a candidate 6-digit check-in code against its stored hash.
 */
export function verifyCheckInCodeHash(
  bookingId: string,
  candidateCode: string,
  expectedHash: string
): boolean {
  const cleanCode = candidateCode.trim();
  if (!/^\d{6}$/.test(cleanCode) || !expectedHash || expectedHash.length !== 64) {
    return false;
  }
  const actualHash = hashCheckInCode(bookingId, cleanCode);
  const a = Buffer.from(actualHash, 'hex');
  const b = Buffer.from(expectedHash, 'hex');
  if (a.length !== b.length) return false;
  return crypto.timingSafeEqual(a, b);
}

/**
 * Returns true if the check-in code expiration timestamp has passed.
 */
export function isCheckInCodeExpired(
  expiresAtMs: unknown,
  nowMs: number = Date.now()
): boolean {
  if (typeof expiresAtMs !== 'number' || !Number.isFinite(expiresAtMs)) {
    return true;
  }
  return expiresAtMs <= nowMs;
}

export type EscrowReleaseGuardResult =
  | 'release'
  | 'already_released'
  | 'releasing_in_progress'
  | 'not_held'
  | 'no_payout';

/**
 * Evaluates whether a booking's escrow deposit is eligible to be transferred to the artist.
 */
export function canReleaseEscrowFromState(params: {
  escrowStatus: unknown;
  bookingStatus: unknown;
  artistPayoutCents: unknown;
}): EscrowReleaseGuardResult {
  const escrow = String(params.escrowStatus || '').trim().toLowerCase();
  const status = String(params.bookingStatus || '').trim().toLowerCase();

  if (escrow === 'released') {
    return 'already_released';
  }
  if (escrow === 'releasing') {
    return 'releasing_in_progress';
  }
  if (
    escrow !== 'held' ||
    status === 'canceled' ||
    status === 'cancelled' ||
    status === 'refunded' ||
    status === 'payment_failed' ||
    status === 'overbooked_refund_pending'
  ) {
    return 'not_held';
  }

  const payoutCents =
    typeof params.artistPayoutCents === 'number' &&
    Number.isFinite(params.artistPayoutCents)
      ? Math.round(params.artistPayoutCents)
      : 0;
  if (payoutCents <= 0) {
    return 'no_payout';
  }

  return 'release';
}

async function resolveBookingDocId(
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
 * Callable Cloud Function: Generate (or retrieve active) 6-digit Mutual Check-In Code.
 *
 * Only the booking's authenticated client may call this function. The plaintext code
 * is stored in `bookings/{bookingId}/private/checkin` (inaccessible to client SDKs)
 * and returned directly to the client so they can share it with their artist in person.
 */
export const generateCheckInCode = onCall(async (request) => {
  if (!request.auth || !request.auth.uid) {
    throw new HttpsError(
      'unauthenticated',
      'Please sign in to generate a studio check-in code.'
    );
  }
  if (request.auth.token?.firebase?.sign_in_provider === 'anonymous') {
    throw new HttpsError(
      'unauthenticated',
      'Please sign in to your account to check in.'
    );
  }

  const callerUid = request.auth.uid;
  const data = (request.data || {}) as {
    bookingId?: string;
    appointmentId?: string;
  };

  const bookingId = await resolveBookingDocId(data.bookingId, data.appointmentId);
  if (!bookingId) {
    throw new HttpsError('invalid-argument', 'A valid bookingId is required.');
  }

  const bookingRef = db.collection('bookings').doc(bookingId);
  const bookingSnap = await bookingRef.get();
  if (!bookingSnap.exists) {
    throw new HttpsError('not-found', 'Booking not found.');
  }

  const bookingData = (bookingSnap.data() || {}) as Record<string, unknown>;
  if (String(bookingData.clientId || '').trim() !== callerUid) {
    throw new HttpsError(
      'permission-denied',
      'Only the client who booked this session can generate the check-in code.'
    );
  }

  const escrowStatus = String(bookingData.escrowStatus || '').trim().toLowerCase();
  if (escrowStatus === 'released') {
    return {
      bookingId,
      alreadyReleased: true,
      escrowStatus: 'released',
      checkInCode: '',
      expiresAt: null,
    };
  }
  if (escrowStatus !== 'held') {
    throw new HttpsError(
      'failed-precondition',
      'This booking does not have an active deposit held in escrow.'
    );
  }

  const checkInRef = bookingRef.collection('private').doc('checkin');
  const existingSnap = await checkInRef.get();
  const nowMs = Date.now();

  if (existingSnap.exists) {
    const existing = (existingSnap.data() || {}) as Record<string, unknown>;
    const existingCode = typeof existing.code === 'string' ? existing.code.trim() : '';
    const existingExpiresMs = existing.expiresAtMs;
    const attempts = typeof existing.attempts === 'number' ? existing.attempts : 0;
    if (
      /^\d{6}$/.test(existingCode) &&
      !isCheckInCodeExpired(existingExpiresMs, nowMs) &&
      attempts < MAX_CHECK_IN_ATTEMPTS &&
      !existing.usedAt
    ) {
      return {
        bookingId,
        alreadyReleased: false,
        escrowStatus: 'held',
        checkInCode: existingCode,
        expiresAt: new Date(existingExpiresMs as number).toISOString(),
      };
    }
  }

  const code = generateSixDigitCheckInCode();
  const codeHash = hashCheckInCode(bookingId, code);
  const expiresAtMs = nowMs + CHECK_IN_CODE_TTL_MS;

  await checkInRef.set({
    bookingId,
    clientId: callerUid,
    artistId: String(bookingData.artistId || '').trim(),
    code,
    codeHash,
    attempts: 0,
    expiresAtMs,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    usedAt: null,
  });

  return {
    bookingId,
    alreadyReleased: false,
    escrowStatus: 'held',
    checkInCode: code,
    expiresAt: new Date(expiresAtMs).toISOString(),
  };
});

/**
 * Callable Cloud Function: Release Escrowed Deposit to Artist's Connected Stripe Account.
 *
 * Supports mutual in-person check-in:
 * - Artist submits the client's 6-digit check-in code, OR
 * - Client directly confirms in-person check-in from their authenticated session.
 *
 * Uses an atomic Firestore `releasing` lock + Stripe idempotency key to guarantee
 * a deposit can never be transferred twice.
 */
export const releaseEscrowPayout = onCall(
  { secrets: [stripeSecretKey] },
  async (request) => {
    if (!request.auth || !request.auth.uid) {
      throw new HttpsError(
        'unauthenticated',
        'Please sign in to release the escrowed deposit.'
      );
    }
    if (request.auth.token?.firebase?.sign_in_provider === 'anonymous') {
      throw new HttpsError(
        'unauthenticated',
        'Please sign in to your account to complete check-in.'
      );
    }

    const callerUid = request.auth.uid;
    const data = (request.data || {}) as {
      bookingId?: string;
      appointmentId?: string;
      checkInCode?: string;
    };

    const bookingId = await resolveBookingDocId(data.bookingId, data.appointmentId);
    if (!bookingId) {
      throw new HttpsError('invalid-argument', 'A valid bookingId is required.');
    }

    const bookingRef = db.collection('bookings').doc(bookingId);
    const checkInRef = bookingRef.collection('private').doc('checkin');
    const appointmentRef = db.collection('appointments').doc(`cal_${bookingId}`);

    const preBookingSnap = await bookingRef.get();
    if (!preBookingSnap.exists) {
      throw new HttpsError('not-found', 'Booking not found.');
    }

    const preBookingData = (preBookingSnap.data() || {}) as Record<string, unknown>;
    const clientId = String(preBookingData.clientId || '').trim();
    const artistId = String(preBookingData.artistId || '').trim();
    const isArtistCaller = callerUid === artistId;
    const isClientCaller = callerUid === clientId;

    if (!isArtistCaller && !isClientCaller) {
      throw new HttpsError(
        'permission-denied',
        'You are not authorized to release escrow for this booking.'
      );
    }

    // If the artist is initiating release, require and verify the client's 6-digit code atomically.
    if (isArtistCaller) {
      const candidateCode =
        typeof data.checkInCode === 'string' ? data.checkInCode.trim() : '';
      if (!/^\d{6}$/.test(candidateCode)) {
        throw new HttpsError(
          'invalid-argument',
          'Enter the 6-digit check-in code shown on your client\'s phone.'
        );
      }

      const checkInOutcome = await db.runTransaction(async (tx) => {
        const checkInSnap = await tx.get(checkInRef);
        if (!checkInSnap.exists) {
          return { status: 'missing' as const };
        }

        const checkInData = (checkInSnap.data() || {}) as Record<string, unknown>;
        const attempts =
          typeof checkInData.attempts === 'number' ? checkInData.attempts : 0;
        if (attempts >= MAX_CHECK_IN_ATTEMPTS) {
          return { status: 'exhausted' as const };
        }
        if (isCheckInCodeExpired(checkInData.expiresAtMs)) {
          return { status: 'expired' as const };
        }

        const expectedHash = String(checkInData.codeHash || '').trim();
        if (!verifyCheckInCodeHash(bookingId, candidateCode, expectedHash)) {
          tx.set(
            checkInRef,
            {
              attempts: attempts + 1,
              lastFailedAttemptAt: admin.firestore.FieldValue.serverTimestamp(),
            },
            { merge: true }
          );
          return { status: 'invalid' as const };
        }

        return { status: 'valid' as const };
      });

      if (checkInOutcome.status === 'missing') {
        throw new HttpsError(
          'failed-precondition',
          'Ask your client to open their appointment and tap "Show Check-In Code" first.'
        );
      }
      if (checkInOutcome.status === 'exhausted') {
        throw new HttpsError(
          'resource-exhausted',
          'Too many incorrect code attempts. Ask your client to generate a new check-in code.'
        );
      }
      if (checkInOutcome.status === 'expired') {
        throw new HttpsError(
          'deadline-exceeded',
          'That check-in code has expired. Ask your client to generate a fresh code.'
        );
      }
      if (checkInOutcome.status === 'invalid') {
        throw new HttpsError(
          'permission-denied',
          'Incorrect check-in code. Please double-check the 6 digits on your client\'s screen.'
        );
      }
    }

    // Verify artist has an active Stripe Connect account ready to receive transfers.
    const financialsSnap = await db
      .collection('artists')
      .doc(artistId)
      .collection('private')
      .doc('financials')
      .get();
    const financialsData = (financialsSnap.data() || {}) as Record<string, unknown>;
    const artistStripeAccountId = String(financialsData.stripeAccountId || '').trim();

    if (!artistStripeAccountId.startsWith('acct_')) {
      throw new HttpsError(
        'failed-precondition',
        'The artist does not have a connected Stripe payout account yet.'
      );
    }

    const isLocalConcurrentInFlight = activeEscrowReleasesInFlight.has(bookingId);
    activeEscrowReleasesInFlight.add(bookingId);

    try {
      // Atomically lock escrow state to `releasing` so concurrent calls cannot double-transfer.
      const claimResult = await db.runTransaction(async (tx) => {
        const snap = await tx.get(bookingRef);
        if (!snap.exists) {
          throw new HttpsError('not-found', 'Booking not found.');
        }
        const bData = (snap.data() || {}) as Record<string, unknown>;
        const payoutCents =
          typeof bData.artistPayoutCents === 'number'
            ? Math.round(bData.artistPayoutCents)
            : typeof bData.depositPaidCents === 'number'
              ? Math.round(bData.depositPaidCents)
              : typeof bData.depositAmountCents === 'number'
                ? Math.round(bData.depositAmountCents)
                : 0;

        const guard = canReleaseEscrowFromState({
          escrowStatus: bData.escrowStatus,
          bookingStatus: bData.status,
          artistPayoutCents: payoutCents,
        });

        if (guard === 'already_released') {
          return {
            alreadyReleased: true as const,
            transferId: String(bData.stripeTransferId || '').trim(),
            amountCents: payoutCents,
            transferGroup: String(bData.transferGroup || `booking_${bookingId}`),
            chargeId: String(bData.chargeId || '').trim(),
            flashTitle: String(bData.flashTitle || 'Tattoo Session').trim(),
            clientName: String(bData.clientName || 'Client').trim(),
            artistName: String(bData.artistName || 'Artist').trim(),
          };
        }

        if (guard === 'releasing_in_progress') {
          if (isLocalConcurrentInFlight || payoutCents <= 0) {
            throw new HttpsError(
              'aborted',
              'Deposit release is already in progress. Please wait a moment.'
            );
          }
          // Reclaim an orphaned `releasing` lock from a crashed/split-brain prior attempt;
          // Stripe's idempotencyKey returns the existing transfer safely without double-paying.
        } else if (guard === 'no_payout') {
          throw new HttpsError(
            'failed-precondition',
            'This booking has no deposit amount eligible for payout.'
          );
        } else if (guard !== 'release') {
          throw new HttpsError(
            'failed-precondition',
            'This deposit is not currently held in escrow and cannot be released.'
          );
        }

        tx.set(
          bookingRef,
          {
            escrowStatus: 'releasing',
            escrowReleaseStartedAt: admin.firestore.FieldValue.serverTimestamp(),
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
          },
          { merge: true }
        );

        return {
          alreadyReleased: false as const,
          transferId: '',
          amountCents: payoutCents,
          transferGroup: String(bData.transferGroup || `booking_${bookingId}`),
          chargeId: String(bData.chargeId || '').trim(),
          flashTitle: String(bData.flashTitle || 'Tattoo Session').trim(),
          clientName: String(bData.clientName || 'Client').trim(),
          artistName: String(bData.artistName || 'Artist').trim(),
        };
      });

      if (claimResult.alreadyReleased) {
        return {
          released: true,
          alreadyReleased: true,
          bookingId,
          transferId: claimResult.transferId,
          amountCents: claimResult.amountCents,
          escrowStatus: 'released',
        };
      }

      // Execute Stripe Separate Charges & Transfers payout to the artist's connected account.
      let transferId = '';
      try {
        const stripe = getStripeClient();
        const transfer = await stripe.transfers.create(
          {
            amount: claimResult.amountCents,
            currency: 'usd',
            destination: artistStripeAccountId,
            transfer_group: claimResult.transferGroup,
            ...(claimResult.chargeId
              ? { source_transaction: claimResult.chargeId }
              : {}),
            description: `Flash.Ink Deposit Release: ${claimResult.flashTitle}`,
            metadata: {
              booking_id: bookingId,
              appointment_id: `cal_${bookingId}`,
              artist_id: artistId,
              client_id: clientId,
              released_by_uid: callerUid,
              released_by_role: isArtistCaller ? 'artist' : 'client',
            },
          },
          { idempotencyKey: `escrow_release_${bookingId}` }
        );
        transferId = transfer.id;
      } catch (err: unknown) {
        const message =
          err instanceof Error ? err.message : 'Stripe transfer failed.';
        // Roll escrowStatus back to `held` so the artist or client can safely retry.
        await bookingRef.set(
          {
            escrowStatus: 'held',
            lastEscrowReleaseError: message,
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
          },
          { merge: true }
        );
        if (err instanceof HttpsError) throw err;
        throw new HttpsError(
          'internal',
          `Unable to transfer deposit to Stripe right now: ${message}`
        );
      }

      // Finalize Firestore booking, appointment, check-in record, and notifications.
      const nowIso = new Date().toISOString();
      const depositDisplay = formatUsdFromCents(claimResult.amountCents);

      try {
        await db.runTransaction(async (tx) => {
          const nowTs = admin.firestore.FieldValue.serverTimestamp();
          const aptSnap = await tx.get(appointmentRef);

          tx.set(
            bookingRef,
            {
              status: 'completed',
              escrowStatus: 'released',
              stripeTransferId: transferId,
              escrowReleasedAt: nowTs,
              checkedInAt: nowTs,
              releasedByUid: callerUid,
              releasedByRole: isArtistCaller ? 'artist' : 'client',
              lastEscrowReleaseError: admin.firestore.FieldValue.delete(),
              updatedAt: nowTs,
            },
            { merge: true }
          );

          if (aptSnap.exists) {
            tx.set(
              appointmentRef,
              {
                status: 'completed',
                escrowStatus: 'released',
                stripeTransferId: transferId,
                checkedInAt: nowIso,
                updatedAt: nowIso,
              },
              { merge: true }
            );
          }

          tx.set(
            checkInRef,
            {
              usedAt: nowTs,
              releasedByUid: callerUid,
              stripeTransferId: transferId,
            },
            { merge: true }
          );

          const artistNotifId = `notif_escrow_artist_${bookingId}`;
          tx.set(
            db.collection('notifications').doc(artistNotifId),
            {
              id: artistNotifId,
              senderId: clientId,
              recipientId: artistId,
              category: 'payout_released',
              type: 'payout_released',
              title: 'Deposit Released!',
              body: `$${depositDisplay} for "${claimResult.flashTitle}" with ${claimResult.clientName} has been transferred to your Stripe account.`,
              message: `$${depositDisplay} deposit transferred to your Stripe account.`,
              appointmentId: `cal_${bookingId}`,
              bookingId,
              createdAt: nowIso,
            },
            { merge: true }
          );

          const clientNotifId = `notif_escrow_client_${bookingId}`;
          tx.set(
            db.collection('notifications').doc(clientNotifId),
            {
              id: clientNotifId,
              senderId: artistId,
              recipientId: clientId,
              category: 'checkin_confirmed',
              type: 'checkin_confirmed',
              title: 'Checked In!',
              body: `Your $${depositDisplay} deposit for "${claimResult.flashTitle}" has been released to ${claimResult.artistName}. Have a great session!`,
              message: `Checked in! $${depositDisplay} deposit released to ${claimResult.artistName}.`,
              appointmentId: `cal_${bookingId}`,
              bookingId,
              createdAt: nowIso,
            },
            { merge: true }
          );
        });
      } catch (finalizeErr: unknown) {
        console.error(
          '[releaseEscrowPayout] SPLIT_BRAIN_FINALIZE_FAILED: Stripe transfer succeeded but Firestore finalization failed',
          JSON.stringify({
            bookingId,
            transferId,
            amountCents: claimResult.amountCents,
            artistId,
            clientId,
            error:
              finalizeErr instanceof Error
                ? finalizeErr.message
                : String(finalizeErr),
          })
        );
        throw finalizeErr;
      }

      return {
        released: true,
        alreadyReleased: false,
        bookingId,
        transferId,
        amountCents: claimResult.amountCents,
        escrowStatus: 'released',
      };
    } finally {
      activeEscrowReleasesInFlight.delete(bookingId);
    }
  }
);
