import { defineSecret } from 'firebase-functions/params';
import { HttpsError, onCall } from 'firebase-functions/v2/https';
import Stripe from 'stripe';
import { db } from './firebase';
import { getStripeClient } from './payments';

const stripeSecretKey = defineSecret('STRIPE_SECRET_KEY');

export const MIN_PAYOUT_CENTS = 100; // $1.00 minimum payout

/**
 * Extracts total USD cents from a Stripe Balance array (`available` or `pending`).
 */
export function extractUsdBalanceCents(
  entries: ReadonlyArray<{ currency?: string; amount?: number }> | undefined
): number {
  if (!Array.isArray(entries)) return 0;
  return entries.reduce((sum, entry) => {
    if (
      String(entry.currency || '').toLowerCase() === 'usd' &&
      typeof entry.amount === 'number' &&
      Number.isFinite(entry.amount)
    ) {
      return sum + Math.round(entry.amount);
    }
    return sum;
  }, 0);
}

/**
 * Aggregates MTD and YTD released/forfeited artist earnings (in cents) from booking records.
 */
export function aggregateReleasedEarningsCents(
  bookings: ReadonlyArray<{
    escrowStatus?: unknown;
    artistPayoutCents?: unknown;
    depositPaidCents?: unknown;
    releasedAtMs?: unknown;
  }>,
  nowDate: Date = new Date()
): { mtdCents: number; ytdCents: number; ytdYear: string } {
  const targetYear = nowDate.getUTCFullYear();
  const targetMonth = nowDate.getUTCMonth();

  let mtdCents = 0;
  let ytdCents = 0;

  for (const booking of bookings) {
    const escrow = String(booking.escrowStatus || '').trim().toLowerCase();
    if (escrow !== 'released' && escrow !== 'forfeited_to_artist') {
      continue;
    }

    const cents =
      typeof booking.artistPayoutCents === 'number' &&
      Number.isFinite(booking.artistPayoutCents)
        ? Math.round(booking.artistPayoutCents)
        : typeof booking.depositPaidCents === 'number' &&
            Number.isFinite(booking.depositPaidCents)
          ? Math.round(booking.depositPaidCents)
          : 0;

    if (cents <= 0) continue;

    const releasedMs =
      typeof booking.releasedAtMs === 'number' &&
      Number.isFinite(booking.releasedAtMs)
        ? booking.releasedAtMs
        : nowDate.getTime();
    const dt = new Date(releasedMs);

    if (dt.getUTCFullYear() === targetYear) {
      ytdCents += cents;
      if (dt.getUTCMonth() === targetMonth) {
        mtdCents += cents;
      }
    }
  }

  return {
    mtdCents,
    ytdCents,
    ytdYear: String(targetYear),
  };
}

function readTimestampMs(raw: unknown): number | null {
  if (!raw) return null;
  if (typeof raw === 'number' && Number.isFinite(raw)) return raw;
  if (typeof raw === 'object' && raw !== null && 'toMillis' in raw) {
    const fn = (raw as { toMillis?: () => number }).toMillis;
    if (typeof fn === 'function') return fn.call(raw);
  }
  if (typeof raw === 'string') {
    const parsed = Date.parse(raw);
    return Number.isNaN(parsed) ? null : parsed;
  }
  return null;
}

/**
 * Callable Cloud Function: Fetch Live Artist Stripe Balance + YTD/MTD Released Earnings.
 */
export const getArtistStripeEarnings = onCall(
  { secrets: [stripeSecretKey] },
  async (request) => {
    if (!request.auth || !request.auth.uid) {
      throw new HttpsError(
        'unauthenticated',
        'Please sign in to view your live Stripe earnings.'
      );
    }
    if (request.auth.token?.firebase?.sign_in_provider === 'anonymous') {
      throw new HttpsError(
        'unauthenticated',
        'Please sign in to your artist account to view earnings.'
      );
    }

    const uid = request.auth.uid;
    const now = new Date();
    const financialsSnap = await db
      .collection('artists')
      .doc(uid)
      .collection('private')
      .doc('financials')
      .get();

    const financials = (
      financialsSnap.exists ? financialsSnap.data() : {}
    ) as Record<string, unknown>;
    const stripeAccountId = String(financials.stripeAccountId || '').trim();
    const externalAccountLabel = String(
      financials.externalAccountLabel || ''
    ).trim();

    if (!stripeAccountId.startsWith('acct_')) {
      return {
        hasAccount: false,
        stripeAccountId: '',
        availableCents: 0,
        pendingCents: 0,
        mtdCents: 0,
        ytdCents: 0,
        ytdYear: String(now.getUTCFullYear()),
        externalAccountLabel: '',
      };
    }

    const stripe = getStripeClient();
    const [balance, bookingsSnap] = await Promise.all([
      stripe.balance.retrieve({}, { stripeAccount: stripeAccountId }),
      db
        .collection('bookings')
        .where('artistId', '==', uid)
        .where('escrowStatus', 'in', ['released', 'forfeited_to_artist'])
        .get(),
    ]);

    const availableCents = extractUsdBalanceCents(balance.available);
    const pendingCents = extractUsdBalanceCents(balance.pending);

    const normalizedBookings = bookingsSnap.docs.map((doc) => {
      const d = doc.data() as Record<string, unknown>;
      return {
        escrowStatus: d.escrowStatus,
        artistPayoutCents: d.artistPayoutCents,
        depositPaidCents: d.depositPaidCents,
        releasedAtMs:
          readTimestampMs(d.escrowReleasedAt) ??
          readTimestampMs(d.cancelledAt) ??
          readTimestampMs(d.updatedAt),
      };
    });

    const { mtdCents, ytdCents, ytdYear } = aggregateReleasedEarningsCents(
      normalizedBookings,
      now
    );

    return {
      hasAccount: true,
      stripeAccountId,
      availableCents,
      pendingCents,
      mtdCents,
      ytdCents,
      ytdYear,
      externalAccountLabel,
    };
  }
);

/**
 * Callable Cloud Function: Initiate Instant (or Standard) Payout from Artist's Connected Stripe Balance.
 */
export const createArtistInstantPayout = onCall(
  { secrets: [stripeSecretKey] },
  async (request) => {
    if (!request.auth || !request.auth.uid) {
      throw new HttpsError(
        'unauthenticated',
        'Please sign in to initiate a payout.'
      );
    }
    if (request.auth.token?.firebase?.sign_in_provider === 'anonymous') {
      throw new HttpsError(
        'unauthenticated',
        'Please sign in to your artist account to transfer funds.'
      );
    }

    const uid = request.auth.uid;
    const data = (request.data || {}) as {
      amountCents?: number;
      method?: string;
      idempotencyKey?: string;
    };

    const financialsSnap = await db
      .collection('artists')
      .doc(uid)
      .collection('private')
      .doc('financials')
      .get();
    const financials = (
      financialsSnap.exists ? financialsSnap.data() : {}
    ) as Record<string, unknown>;

    const stripeAccountId = String(financials.stripeAccountId || '').trim();
    if (!stripeAccountId.startsWith('acct_')) {
      throw new HttpsError(
        'failed-precondition',
        'Connect your Stripe payout account before transferring funds.'
      );
    }
    if (financials.payoutsEnabled === false) {
      throw new HttpsError(
        'failed-precondition',
        'Your Stripe account is not enabled for payouts yet. Finish verification in Stripe Express.'
      );
    }

    const stripe = getStripeClient();
    const balance = await stripe.balance.retrieve(
      {},
      { stripeAccount: stripeAccountId }
    );
    const availableCents = extractUsdBalanceCents(balance.available);

    const requestedCents =
      typeof data.amountCents === 'number' &&
      Number.isFinite(data.amountCents) &&
      data.amountCents > 0
        ? Math.round(data.amountCents)
        : availableCents;

    if (requestedCents < MIN_PAYOUT_CENTS) {
      throw new HttpsError(
        'failed-precondition',
        'You need at least $1.00 in available funds to initiate a payout.'
      );
    }
    if (requestedCents > availableCents) {
      throw new HttpsError(
        'failed-precondition',
        'Requested payout exceeds your currently available Stripe balance.'
      );
    }

    const method: Stripe.PayoutCreateParams['method'] =
      data.method === 'standard' ? 'standard' : 'instant';

    const rawClientKey =
      typeof data.idempotencyKey === 'string'
        ? data.idempotencyKey.trim().replace(/[^A-Za-z0-9_-]+/g, '_')
        : '';
    const resolvedIdempotencyKey = rawClientKey
      ? `payout_${uid}_${rawClientKey.slice(0, 64)}`
      : `payout_${uid}_${method}_${requestedCents}_${Math.floor(Date.now() / 30000)}`;

    try {
      const payout = await stripe.payouts.create(
        {
          amount: requestedCents,
          currency: 'usd',
          method,
          description: 'Flash.Ink Artist Payout',
          metadata: {
            artist_id: uid,
          },
        },
        {
          stripeAccount: stripeAccountId,
          idempotencyKey: resolvedIdempotencyKey,
        }
      );

      return {
        initiated: true,
        payoutId: payout.id,
        amountCents: payout.amount,
        method: payout.method,
        status: payout.status,
        arrivalDate: payout.arrival_date
          ? new Date(payout.arrival_date * 1000).toISOString()
          : null,
      };
    } catch (err: unknown) {
      const message =
        err instanceof Error ? err.message : 'Unable to initiate Stripe payout.';
      throw new HttpsError('failed-precondition', message);
    }
  }
);
