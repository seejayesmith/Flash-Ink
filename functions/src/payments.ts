import { defineSecret } from 'firebase-functions/params';
import { onCall, HttpsError, onRequest } from 'firebase-functions/v2/https';
import { onSchedule } from 'firebase-functions/v2/scheduler';
import Stripe from 'stripe';
import { admin, db } from './firebase';
import {
  ActiveDayLockEntry,
  appendBookedSlotIfAbsent,
  assertNoDayLockOverlap,
  assertSlotIsAvailable,
  buildDayLockId,
  buildFlashLockId,
  CHECKOUT_LOCK_TTL_MS,
  CHECKOUT_LOCKS_COLLECTION,
  extractDateKey,
  generateServerBookingId,
  normalizeSlotLabel,
  pruneExpiredDayLocks,
} from './schedule';
import {
  assertIntervalIsAvailable,
  DEFAULT_FALLBACK_BUFFER_MINUTES,
  DEFAULT_FALLBACK_DURATION_MINUTES,
  formatMinutesToTimeLabel,
  parseDurationStringMinutes,
  parseTimeLabelToMinutes,
} from './scheduling/intervalUtils';
import {
  formatDurationLabel,
  validateTouchUpEligibility,
} from './touchups';
import { assertAgeVerifiedUser } from './onboarding';

export { generateServerBookingId } from './schedule';

const stripeSecretKey = defineSecret('STRIPE_SECRET_KEY');
const stripeWebhookSecret = defineSecret('STRIPE_WEBHOOK_SECRET');
const stripeConnectWebhookSecret = defineSecret('STRIPE_CONNECT_WEBHOOK_SECRET');

const DEFAULT_FREE_BOOKINGS_ALLOWANCE = 2;
export const ABANDONED_CHECKOUT_GRACE_MS = 2 * 60 * 1000; // 2-minute grace past 10-min checkout lock
const STRIPE_WEBHOOK_EVENTS_COLLECTION = 'stripe_webhook_events';
const TERMINAL_OR_CONFIRMED_BOOKING_STATUSES = new Set([
  'deposit_confirmed',
  'confirmed',
  'completed',
  'refunded',
  'no_show',
  'overbooked_refund_pending',
]);
const MIN_CUSTOM_DEPOSIT_FLOOR_DOLLARS = 20;
const DEFAULT_CUSTOM_MIN_DEPOSIT_DOLLARS = 50;
const PAYABLE_CUSTOM_REQUEST_STATUSES = new Set(['quoted', 'accepted']);

export interface ValidatedCustomRequestPricing {
  depositCents: number;
  totalPriceCents: number;
  minDepositCents: number;
  status: 'quoted' | 'accepted';
}

export const resolveArtistMinDepositCents = (
  artistData: Record<string, unknown>
): number => {
  const rawMinDeposit = artistData.minDeposit;
  const minDepositDollars =
    typeof rawMinDeposit === 'number' &&
    Number.isFinite(rawMinDeposit) &&
    rawMinDeposit > 0
      ? Math.max(MIN_CUSTOM_DEPOSIT_FLOOR_DOLLARS, rawMinDeposit)
      : DEFAULT_CUSTOM_MIN_DEPOSIT_DOLLARS;
  return Math.round(minDepositDollars * 100);
};

export const validatePayableCustomRequest = (params: {
  reqData: Record<string, unknown>;
  artistData: Record<string, unknown>;
  clientUid: string;
  targetArtistId: string;
}): ValidatedCustomRequestPricing => {
  const { reqData, artistData, clientUid, targetArtistId } = params;

  if (
    String(reqData.clientId || '').trim() !== clientUid ||
    String(reqData.artistId || '').trim() !== targetArtistId
  ) {
    throw new HttpsError(
      'permission-denied',
      'You are not authorized to pay for this custom request.'
    );
  }

  const normalizedStatus =
    typeof reqData.status === 'string'
      ? reqData.status.trim().toLowerCase()
      : '';
  if (!PAYABLE_CUSTOM_REQUEST_STATUSES.has(normalizedStatus)) {
    throw new HttpsError(
      'failed-precondition',
      'This custom request has not been quoted by the artist yet or is no longer payable.'
    );
  }

  const minDepositCents = resolveArtistMinDepositCents(artistData);

  if (reqData.deposit !== undefined && reqData.deposit !== null) {
    if (
      typeof reqData.deposit !== 'number' ||
      !Number.isFinite(reqData.deposit)
    ) {
      throw new HttpsError(
        'failed-precondition',
        'Custom request deposit amount is invalid.'
      );
    }
  }

  const depositDollars =
    typeof reqData.deposit === 'number'
      ? reqData.deposit
      : minDepositCents / 100;
  const depositCents = Math.round(depositDollars * 100);

  if (depositCents < minDepositCents) {
    throw new HttpsError(
      'failed-precondition',
      `Custom request deposit must be at least $${(minDepositCents / 100).toFixed(2)}.`
    );
  }

  const fullDollars =
    typeof reqData.estimatedPrice === 'number' &&
    Number.isFinite(reqData.estimatedPrice) &&
    reqData.estimatedPrice > 0
      ? Math.max(reqData.estimatedPrice, depositDollars)
      : depositDollars * 3;
  const totalPriceCents = Math.round(fullDollars * 100);

  return {
    depositCents,
    totalPriceCents,
    minDepositCents,
    status: normalizedStatus as 'quoted' | 'accepted',
  };
};

export const getStripeClient = (): Stripe => {
  const secretKey = stripeSecretKey.value() || process.env.STRIPE_SECRET_KEY || '';
  if (!secretKey) {
    throw new HttpsError(
      'failed-precondition',
      'Stripe payment processing is not configured on the server.'
    );
  }
  return new Stripe(secretKey, {
    apiVersion: '2025-02-24.acacia',
  });
};

interface PaymentConfig {
  platformFeePercent: number;
  platformFeeFlatCents: number;
  requireArtistStripeConnect: boolean;
  defaultFreeBookingsAllowance: number;
}

async function loadPaymentConfig(): Promise<PaymentConfig> {
  const configSnap = await db.collection('core_config').doc('payments').get();
  const data = (configSnap.exists ? configSnap.data() : {}) as Record<string, unknown>;

  const feePercent =
    typeof data.platformFeePercent === 'number' && data.platformFeePercent >= 0
      ? data.platformFeePercent
      : 0; // Phase A launch default: 0% platform fee; adjust in core_config/payments for Phase B.
  const feeFlatCents =
    typeof data.platformFeeFlatCents === 'number' && data.platformFeeFlatCents >= 0
      ? Math.round(data.platformFeeFlatCents)
      : 0;
  const requireArtistStripeConnect = data.requireArtistStripeConnect !== false;
  const defaultFreeBookingsAllowance =
    typeof data.defaultFreeBookingsAllowance === 'number' &&
    data.defaultFreeBookingsAllowance >= 0
      ? Math.floor(data.defaultFreeBookingsAllowance)
      : DEFAULT_FREE_BOOKINGS_ALLOWANCE;

  return {
    platformFeePercent: feePercent,
    platformFeeFlatCents: feeFlatCents,
    requireArtistStripeConnect,
    defaultFreeBookingsAllowance,
  };
}

function readTimestampMillis(raw: unknown): number {
  if (raw instanceof admin.firestore.Timestamp) {
    return raw.toMillis();
  }
  if (typeof raw === 'string') {
    const parsed = Date.parse(raw);
    return Number.isNaN(parsed) ? 0 : parsed;
  }
  return 0;
}

export function canTransitionBookingToFailure(currentStatus: unknown): boolean {
  const normalized = String(currentStatus || '').trim().toLowerCase();
  if (!normalized) return true;
  return !TERMINAL_OR_CONFIRMED_BOOKING_STATUSES.has(normalized);
}

export function canConfirmBookingFromStatus(
  currentStatus: unknown
): 'confirm' | 'already_confirmed' | 'reject_stale' {
  const normalized = String(currentStatus || '').trim().toLowerCase();
  if (normalized === 'deposit_confirmed' || normalized === 'confirmed') {
    return 'already_confirmed';
  }
  if (
    normalized === 'canceled' ||
    normalized === 'cancelled' ||
    normalized === 'payment_failed' ||
    normalized === 'expired' ||
    normalized === 'completed' ||
    normalized === 'refunded' ||
    normalized === 'no_show' ||
    normalized === 'overbooked_refund_pending'
  ) {
    return 'reject_stale';
  }
  return 'confirm';
}

export function isSettledTerminalBookingState(
  statusRaw: unknown,
  escrowStatusRaw?: unknown
): boolean {
  const s = String(statusRaw || '').trim().toLowerCase();
  const e = String(escrowStatusRaw || '').trim().toLowerCase();
  return (
    s === 'completed' ||
    s === 'refunded' ||
    s === 'no_show' ||
    e === 'released' ||
    e === 'refunded' ||
    e === 'forfeited_to_artist'
  );
}

export function shouldApplyAccountUpdateEvent(
  lastEventCreated: unknown,
  incomingEventCreated: unknown
): boolean {
  if (
    typeof lastEventCreated === 'number' &&
    Number.isFinite(lastEventCreated) &&
    typeof incomingEventCreated === 'number' &&
    Number.isFinite(incomingEventCreated) &&
    incomingEventCreated < lastEventCreated
  ) {
    return false;
  }
  return true;
}

export function formatUsdFromCents(cents: number): string {
  const safeCents = Number.isFinite(cents) ? Math.round(cents) : 0;
  if (safeCents % 100 === 0) {
    return String(safeCents / 100);
  }
  return (safeCents / 100).toFixed(2);
}

async function mergeCustomUserClaims(
  uid: string,
  patch: Record<string, unknown>
): Promise<void> {
  const userRecord = await admin.auth().getUser(uid);
  const existingClaims = (userRecord.customClaims || {}) as Record<string, unknown>;
  await admin.auth().setCustomUserClaims(uid, {
    ...existingClaims,
    ...patch,
  });
}

function isFlashExclusive(flashRecord: Record<string, unknown>): boolean {
  if (flashRecord.isExclusive === false) return false;
  const status = String(flashRecord.status || 'available').trim().toLowerCase();
  return status !== 'repeatable';
}

function isFlashClaimed(flashRecord: Record<string, unknown>): boolean {
  if (flashRecord.isClaimed === true) return true;
  const status = String(flashRecord.status || 'available').trim().toLowerCase();
  return status === 'claimed';
}

function applyLockReleaseWritesInTx(params: {
  tx: FirebaseFirestore.Transaction;
  nowMs: number;
  nowTs: FirebaseFirestore.Timestamp;
  bookingId: string;
  dayLockRef: FirebaseFirestore.DocumentReference | null;
  dayLockSnap: FirebaseFirestore.DocumentSnapshot | null;
  legacySlotLockRef: FirebaseFirestore.DocumentReference | null;
  legacySlotLockSnap: FirebaseFirestore.DocumentSnapshot | null;
  flashLockRef: FirebaseFirestore.DocumentReference | null;
  flashLockSnap: FirebaseFirestore.DocumentSnapshot | null;
}): void {
  const {
    tx,
    nowMs,
    nowTs,
    bookingId,
    dayLockRef,
    dayLockSnap,
    legacySlotLockRef,
    legacySlotLockSnap,
    flashLockRef,
    flashLockSnap,
  } = params;

  if (dayLockRef && dayLockSnap && dayLockSnap.exists) {
    const dayData = (dayLockSnap.data() || {}) as Record<string, unknown>;
    const pruned = pruneExpiredDayLocks(dayData.locks, nowMs);
    if (bookingId) {
      delete pruned[bookingId];
    }
    const remainingEntries = Object.values(pruned);
    if (remainingEntries.length === 0) {
      tx.delete(dayLockRef);
    } else {
      const maxExpMs = Math.max(...remainingEntries.map((e) => e.expiresAtMs));
      tx.set(dayLockRef, {
        ...(dayData.artistId ? { artistId: dayData.artistId } : {}),
        ...(dayData.dateKey ? { dateKey: dayData.dateKey } : {}),
        locks: pruned,
        expiresAt: admin.firestore.Timestamp.fromMillis(maxExpMs),
        updatedAt: nowTs,
      });
    }
  }

  if (legacySlotLockRef && legacySlotLockSnap && legacySlotLockSnap.exists) {
    const lockOwnerBooking = String(
      legacySlotLockSnap.data()?.bookingId || ''
    ).trim();
    if (bookingId && lockOwnerBooking === bookingId) {
      tx.delete(legacySlotLockRef);
    }
  }

  if (flashLockRef && flashLockSnap && flashLockSnap.exists) {
    const flashOwnerBooking = String(
      flashLockSnap.data()?.bookingId || ''
    ).trim();
    if (bookingId && flashOwnerBooking === bookingId) {
      tx.delete(flashLockRef);
    }
  }
}

async function cleanupCheckoutLocks(params: {
  dayLockId?: string;
  slotLockId?: string;
  flashLockId?: string;
  bookingId?: string;
  markStatus?: 'payment_failed' | 'canceled' | 'expired';
}): Promise<boolean> {
  const { dayLockId, slotLockId, flashLockId, bookingId, markStatus } = params;
  const cleanBookingId = (bookingId || '').trim();
  const effectiveDayLockId = (dayLockId || '').trim();
  const legacySlotLockId =
    slotLockId && slotLockId.trim() !== effectiveDayLockId
      ? slotLockId.trim()
      : '';
  const cleanFlashLockId = (flashLockId || '').trim();

  if (
    !cleanBookingId &&
    !effectiveDayLockId &&
    !legacySlotLockId &&
    !cleanFlashLockId
  ) {
    return false;
  }

  const bookingRef = cleanBookingId
    ? db.collection('bookings').doc(cleanBookingId)
    : null;
  const dayLockRef = effectiveDayLockId
    ? db.collection(CHECKOUT_LOCKS_COLLECTION).doc(effectiveDayLockId)
    : null;
  const legacySlotLockRef = legacySlotLockId
    ? db.collection(CHECKOUT_LOCKS_COLLECTION).doc(legacySlotLockId)
    : null;
  const flashLockRef = cleanFlashLockId
    ? db.collection(CHECKOUT_LOCKS_COLLECTION).doc(cleanFlashLockId)
    : null;

  return db.runTransaction(async (tx) => {
    const nowMs = Date.now();
    const nowTs = admin.firestore.Timestamp.fromMillis(nowMs);

    const [bookingSnap, dayLockSnap, legacySlotLockSnap, flashLockSnap] =
      await Promise.all([
        bookingRef ? tx.get(bookingRef) : Promise.resolve(null),
        dayLockRef ? tx.get(dayLockRef) : Promise.resolve(null),
        legacySlotLockRef ? tx.get(legacySlotLockRef) : Promise.resolve(null),
        flashLockRef ? tx.get(flashLockRef) : Promise.resolve(null),
      ]);

    const bookingData = (
      bookingSnap && bookingSnap.exists ? bookingSnap.data() : {}
    ) as Record<string, unknown>;
    const normalizedCurrentStatus = String(bookingData.status || '')
      .trim()
      .toLowerCase();
    const canMarkFailure =
      bookingSnap !== null &&
      bookingSnap.exists &&
      (markStatus === 'expired'
        ? normalizedCurrentStatus === 'pending_payment'
        : canTransitionBookingToFailure(bookingData.status));

    if (markStatus === 'expired' && !canMarkFailure) {
      return false;
    }

    let inferredDayLockRef: FirebaseFirestore.DocumentReference | null = null;
    let inferredDayLockSnap: FirebaseFirestore.DocumentSnapshot | null = null;
    const bookingDayLockId = String(
      bookingData.dayLockId || bookingData.slotLockId || ''
    ).trim();
    if (!dayLockRef && bookingDayLockId.startsWith('day_')) {
      inferredDayLockRef = db
        .collection(CHECKOUT_LOCKS_COLLECTION)
        .doc(bookingDayLockId);
      inferredDayLockSnap = await tx.get(inferredDayLockRef);
    }

    const clientId = String(bookingData.clientId || '').trim();
    const shouldRestorePromo =
      canMarkFailure &&
      bookingData.promoReserved === true &&
      bookingData.promoRestored !== true &&
      clientId.length > 0;
    const userRef = shouldRestorePromo
      ? db.collection('users').doc(clientId)
      : null;
    const userSnap = userRef ? await tx.get(userRef) : null;

    applyLockReleaseWritesInTx({
      tx,
      nowMs,
      nowTs,
      bookingId: cleanBookingId,
      dayLockRef: dayLockRef || inferredDayLockRef,
      dayLockSnap: dayLockSnap || inferredDayLockSnap,
      legacySlotLockRef,
      legacySlotLockSnap,
      flashLockRef,
      flashLockSnap,
    });

    if (bookingRef && canMarkFailure && markStatus) {
      tx.set(
        bookingRef,
        {
          status: markStatus,
          escrowStatus: 'canceled',
          ...(shouldRestorePromo ? { promoRestored: true } : {}),
          updatedAt: nowTs,
        },
        { merge: true }
      );
    }

    if (userRef && userSnap && shouldRestorePromo) {
      const uData = (userSnap.exists ? userSnap.data() : {}) as Record<
        string,
        unknown
      >;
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

    return Boolean(bookingRef && canMarkFailure && markStatus);
  });
}

interface PersistedStripeStatus {
  hasAccount: boolean;
  stripeAccountId: string;
  stripePayoutsReady: boolean;
  payoutsEnabled: boolean;
  chargesEnabled: boolean;
  detailsSubmitted: boolean;
  currentlyDue: string[];
  externalAccountLabel: string;
}

export function resolveStripeConnectRedirectBaseUrl(): string {
  const configured = (process.env.STRIPE_CONNECT_REDIRECT_URL || '').trim();
  if (configured.startsWith('https://') || configured.startsWith('http://localhost')) {
    return configured.replace(/\/+$/, '');
  }
  const projectId =
    process.env.GCLOUD_PROJECT ||
    process.env.GCP_PROJECT ||
    admin.app().options.projectId ||
    'flash-ink';
  const region = process.env.FUNCTION_REGION || 'us-central1';
  if (process.env.FUNCTIONS_EMULATOR === 'true') {
    return `http://127.0.0.1:5001/${projectId}/${region}/stripeConnectRedirect`;
  }
  return `https://${region}-${projectId}.cloudfunctions.net/stripeConnectRedirect`;
}

function extractStripeAccountSummary(account: Stripe.Account): {
  isReady: boolean;
  externalAccountLabel: string;
  externalAccountLast4: string;
  externalAccountType: string;
  currentlyDue: string[];
} {
  const isReady =
    account.details_submitted === true &&
    account.charges_enabled === true &&
    account.payouts_enabled === true;

  let externalAccountLabel = '';
  let externalAccountLast4 = '';
  let externalAccountType = '';
  const externalAccounts = account.external_accounts?.data || [];
  if (externalAccounts.length > 0) {
    const primary = externalAccounts[0];
    if (primary.object === 'bank_account') {
      externalAccountType = 'bank_account';
      externalAccountLast4 = primary.last4 || '';
      externalAccountLabel = `${primary.bank_name || 'Bank Account'} •••• ${primary.last4 || ''}`.trim();
    } else if (primary.object === 'card') {
      externalAccountType = 'card';
      externalAccountLast4 = primary.last4 || '';
      externalAccountLabel = `${primary.brand || 'Debit Card'} •••• ${primary.last4 || ''}`.trim();
    }
  }

  const currentlyDue = account.requirements?.currently_due || [];
  return {
    isReady,
    externalAccountLabel,
    externalAccountLast4,
    externalAccountType,
    currentlyDue,
  };
}

function writeStripeAccountStateInTx(params: {
  tx: FirebaseFirestore.Transaction;
  financialsRef: FirebaseFirestore.DocumentReference;
  artistRef: FirebaseFirestore.DocumentReference;
  account: Stripe.Account;
  summary: ReturnType<typeof extractStripeAccountSummary>;
  eventCreated?: number;
}): void {
  const { tx, financialsRef, artistRef, account, summary, eventCreated } = params;
  tx.set(
    financialsRef,
    {
      stripeAccountId: account.id,
      payoutsEnabled: account.payouts_enabled === true,
      chargesEnabled: account.charges_enabled === true,
      detailsSubmitted: account.details_submitted === true,
      requirementsCurrentlyDue: summary.currentlyDue,
      ...(typeof eventCreated === 'number' && Number.isFinite(eventCreated)
        ? { lastStripeAccountEventCreated: eventCreated }
        : {}),
      ...(summary.externalAccountLabel
        ? {
            externalAccountLabel: summary.externalAccountLabel,
            externalAccountLast4: summary.externalAccountLast4,
            externalAccountType: summary.externalAccountType,
          }
        : {}),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    },
    { merge: true }
  );
  tx.set(
    artistRef,
    {
      stripePayoutsReady: summary.isReady,
      ...(!summary.isReady ? { isBooksOpen: false } : {}),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    },
    { merge: true }
  );
}

async function persistStripeAccountState(
  uid: string,
  account: Stripe.Account,
  eventCreated?: number
): Promise<PersistedStripeStatus> {
  const summary = extractStripeAccountSummary(account);
  const financialsRef = db
    .collection('artists')
    .doc(uid)
    .collection('private')
    .doc('financials');
  const artistRef = db.collection('artists').doc(uid);

  const txResult = await db.runTransaction(async (tx) => {
    const finSnap = await tx.get(financialsRef);
    const lastCreated = finSnap.exists
      ? finSnap.data()?.lastStripeAccountEventCreated
      : undefined;
    if (!shouldApplyAccountUpdateEvent(lastCreated, eventCreated)) {
      const existingData = (finSnap.exists ? finSnap.data() : {}) as Record<
        string,
        unknown
      >;
      return {
        applied: false as const,
        status: {
          hasAccount: true,
          stripeAccountId: String(existingData.stripeAccountId || account.id),
          stripePayoutsReady:
            existingData.payoutsEnabled === true &&
            existingData.chargesEnabled === true &&
            existingData.detailsSubmitted === true,
          payoutsEnabled: existingData.payoutsEnabled === true,
          chargesEnabled: existingData.chargesEnabled === true,
          detailsSubmitted: existingData.detailsSubmitted === true,
          currentlyDue: Array.isArray(existingData.requirementsCurrentlyDue)
            ? (existingData.requirementsCurrentlyDue as string[])
            : summary.currentlyDue,
          externalAccountLabel: String(
            existingData.externalAccountLabel || summary.externalAccountLabel
          ),
        },
      };
    }

    writeStripeAccountStateInTx({
      tx,
      financialsRef,
      artistRef,
      account,
      summary,
      eventCreated,
    });

    return {
      applied: true as const,
      status: {
        hasAccount: true,
        stripeAccountId: account.id,
        stripePayoutsReady: summary.isReady,
        payoutsEnabled: account.payouts_enabled === true,
        chargesEnabled: account.charges_enabled === true,
        detailsSubmitted: account.details_submitted === true,
        currentlyDue: summary.currentlyDue,
        externalAccountLabel: summary.externalAccountLabel,
      },
    };
  });

  if (txResult.applied && summary.isReady) {
    await mergeCustomUserClaims(uid, {
      role: 'artist',
      isArtist: true,
      isClient: true,
      stripeAccountId: account.id,
      verifiedArtist: true,
    });
  }

  return txResult.status;
}

/**
 * Callable Cloud Function: Create or Resume Live Stripe Connect Express Onboarding Link
 *
 * Creates (or reuses) a Stripe Connect Express account tied to the authenticated artist's
 * Firebase UID, stores `stripeAccountId` in `artists/{uid}/private/financials`, and issues
 * a single-use hosted Stripe Account Link (`account_onboarding`).
 */
export const createStripeConnectAccountLink = onCall(
  { secrets: [stripeSecretKey] },
  async (request) => {
    if (!request.auth || !request.auth.uid) {
      throw new HttpsError(
        'unauthenticated',
        'Please sign in to connect your Stripe payout account.'
      );
    }
    if (request.auth.token?.firebase?.sign_in_provider === 'anonymous') {
      throw new HttpsError(
        'unauthenticated',
        'Please create an artist account before connecting Stripe.'
      );
    }

    const uid = request.auth.uid;
    const data = (request.data || {}) as {
      email?: string;
      artistName?: string;
      returnOrigin?: string;
    };

    const stripe = getStripeClient();
    const artistRef = db.collection('artists').doc(uid);
    const financialsRef = artistRef.collection('private').doc('financials');
    const settingsRef = artistRef.collection('private').doc('settings');

    const [artistSnap, financialsSnap, settingsSnap] = await Promise.all([
      artistRef.get(),
      financialsRef.get(),
      settingsRef.get(),
    ]);

    if (!artistSnap.exists && request.auth.token?.isArtist !== true) {
      throw new HttpsError(
        'failed-precondition',
        'Complete artist onboarding before connecting a Stripe payout account.'
      );
    }

    const artistData = (artistSnap.data() || {}) as Record<string, unknown>;
    const financialsData = (financialsSnap.data() || {}) as Record<string, unknown>;
    const settingsData = (settingsSnap.data() || {}) as Record<string, unknown>;

    const resolvedEmail = (
      (typeof data.email === 'string' ? data.email : '') ||
      (typeof settingsData.email === 'string' ? settingsData.email : '') ||
      request.auth.token.email ||
      ''
    ).trim();

    const resolvedName = (
      (typeof data.artistName === 'string' ? data.artistName : '') ||
      (typeof artistData.name === 'string' ? artistData.name : '') ||
      request.auth.token.name ||
      ''
    ).trim();

    let existingAccountId =
      typeof financialsData.stripeAccountId === 'string'
        ? financialsData.stripeAccountId.trim()
        : '';

    let account: Stripe.Account | null = null;
    if (existingAccountId.startsWith('acct_')) {
      try {
        const retrieved = await stripe.accounts.retrieve(existingAccountId, {
          expand: ['external_accounts'],
        });
        if (!('deleted' in retrieved && retrieved.deleted)) {
          account = retrieved as Stripe.Account;
        }
      } catch (retrieveErr: unknown) {
        const errCode =
          retrieveErr && typeof retrieveErr === 'object' && 'code' in retrieveErr
            ? String((retrieveErr as { code?: unknown }).code || '')
            : '';
        const statusCode =
          retrieveErr && typeof retrieveErr === 'object' && 'statusCode' in retrieveErr
            ? Number((retrieveErr as { statusCode?: unknown }).statusCode || 0)
            : 0;
        const msg =
          retrieveErr instanceof Error ? retrieveErr.message : String(retrieveErr || '');
        const isMissingAccount =
          errCode === 'resource_missing' ||
          errCode === 'account_invalid' ||
          statusCode === 404 ||
          /no such account/i.test(msg);
        if (!isMissingAccount) {
          throw new HttpsError(
            'unavailable',
            'Unable to verify your existing Stripe payout account right now. Please try again shortly.'
          );
        }
        account = null;
      }
    }

    if (!account) {
      account = await stripe.accounts.create(
        {
          type: 'express',
          country: 'US',
          ...(resolvedEmail ? { email: resolvedEmail } : {}),
          business_type: 'individual',
          capabilities: {
            card_payments: { requested: true },
            transfers: { requested: true },
          },
          business_profile: {
            ...(resolvedName ? { name: resolvedName } : {}),
            product_description:
              'Tattoo artistry deposits and appointments booked through Flash.Ink.',
          },
          metadata: {
            firebaseUid: uid,
          },
        },
        {
          idempotencyKey: `connect_express_${uid}_${existingAccountId || 'init'}`,
        }
      );
      existingAccountId = account.id;
    } else if (account.metadata?.firebaseUid !== uid) {
      account = await stripe.accounts.update(account.id, {
        metadata: {
          ...(account.metadata || {}),
          firebaseUid: uid,
        },
      });
    }

    const persisted = await persistStripeAccountState(uid, account);
    const redirectBase = resolveStripeConnectRedirectBaseUrl();

    const accountLink = await stripe.accountLinks.create({
      account: account.id,
      refresh_url: `${redirectBase}?state=refresh`,
      return_url: `${redirectBase}?state=return`,
      type: 'account_onboarding',
    });

    return {
      url: accountLink.url,
      expiresAt: accountLink.expires_at,
      ...persisted,
    };
  }
);

/**
 * Callable Cloud Function: Live Sync of Artist Stripe Connect Account Readiness
 *
 * Queries Stripe's live Accounts API directly when the artist returns from the
 * hosted Stripe onboarding flow (so UI doesn't have to wait on webhook latency),
 * persists `stripePayoutsReady` to Firestore, and returns full verification status.
 */
export const syncStripeConnectStatus = onCall(
  { secrets: [stripeSecretKey] },
  async (request) => {
    if (!request.auth || !request.auth.uid) {
      throw new HttpsError(
        'unauthenticated',
        'Please sign in to check your Stripe payout status.'
      );
    }

    const uid = request.auth.uid;
    const financialsSnap = await db
      .collection('artists')
      .doc(uid)
      .collection('private')
      .doc('financials')
      .get();

    const financialsData = (financialsSnap.data() || {}) as Record<string, unknown>;
    const stripeAccountId =
      typeof financialsData.stripeAccountId === 'string'
        ? financialsData.stripeAccountId.trim()
        : '';

    if (!stripeAccountId.startsWith('acct_')) {
      return {
        hasAccount: false,
        stripeAccountId: '',
        stripePayoutsReady: false,
        payoutsEnabled: false,
        chargesEnabled: false,
        detailsSubmitted: false,
        currentlyDue: [] as string[],
        externalAccountLabel: '',
      };
    }

    const stripe = getStripeClient();
    const retrieved = await stripe.accounts.retrieve(stripeAccountId, {
      expand: ['external_accounts'],
    });
    if ('deleted' in retrieved && retrieved.deleted) {
      await db.collection('artists').doc(uid).set(
        {
          stripePayoutsReady: false,
          isBooksOpen: false,
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );
      return {
        hasAccount: false,
        stripeAccountId: '',
        stripePayoutsReady: false,
        payoutsEnabled: false,
        chargesEnabled: false,
        detailsSubmitted: false,
        currentlyDue: [] as string[],
        externalAccountLabel: '',
      };
    }

    return persistStripeAccountState(uid, retrieved as Stripe.Account);
  }
);

/**
 * Callable Cloud Function: Create Live Stripe Express Dashboard Login Link
 *
 * Generates a single-use login link to the Stripe Express Dashboard for artists
 * who have submitted their details, or seamlessly falls back to an onboarding link
 * if setup is still incomplete.
 */
export const createStripeExpressLoginLink = onCall(
  { secrets: [stripeSecretKey] },
  async (request) => {
    if (!request.auth || !request.auth.uid) {
      throw new HttpsError(
        'unauthenticated',
        'Please sign in to access your Stripe Express dashboard.'
      );
    }

    const uid = request.auth.uid;
    const financialsSnap = await db
      .collection('artists')
      .doc(uid)
      .collection('private')
      .doc('financials')
      .get();

    const financialsData = (financialsSnap.data() || {}) as Record<string, unknown>;
    const stripeAccountId =
      typeof financialsData.stripeAccountId === 'string'
        ? financialsData.stripeAccountId.trim()
        : '';

    const stripe = getStripeClient();
    if (stripeAccountId.startsWith('acct_')) {
      const retrieved = await stripe.accounts.retrieve(stripeAccountId);
      if (!('deleted' in retrieved && retrieved.deleted)) {
        const account = retrieved as Stripe.Account;
        await persistStripeAccountState(uid, account);
        if (account.details_submitted) {
          const loginLink = await stripe.accounts.createLoginLink(stripeAccountId);
          return {
            url: loginLink.url,
            type: 'login_link',
            stripeAccountId,
          };
        }
        const redirectBase = resolveStripeConnectRedirectBaseUrl();
        const onboardingLink = await stripe.accountLinks.create({
          account: stripeAccountId,
          refresh_url: `${redirectBase}?state=refresh`,
          return_url: `${redirectBase}?state=return`,
          type: 'account_onboarding',
        });
        return {
          url: onboardingLink.url,
          type: 'account_onboarding',
          stripeAccountId,
        };
      }
    }

    throw new HttpsError(
      'failed-precondition',
      'No Stripe account is connected yet. Connect Stripe first to manage payouts.'
    );
  }
);

/**
 * Public HTTPS Endpoint: Stripe Connect Return / Refresh Deep-Link Bridge
 *
 * Stripe requires HTTPS `return_url` and `refresh_url` targets. When Stripe finishes
 * or requests a link refresh, this endpoint bounces the mobile browser straight back
 * into Flash.Ink via `flashapp://stripe-connect?status=return|refresh` with a branded
 * fallback button.
 */
export const stripeConnectRedirect = onRequest((req, res) => {
  const rawState = String(req.query.state || 'return').toLowerCase();
  const status = rawState === 'refresh' ? 'refresh' : 'return';
  const deepLink = `flashapp://stripe-connect?status=${status}`;
  const headline =
    status === 'refresh'
      ? 'Refreshing your Stripe session…'
      : 'Stripe setup saved!';
  const subtitle =
    status === 'refresh'
      ? 'Tap below to return to Flash.Ink and generate a fresh Stripe link.'
      : 'Returning you to Flash.Ink to verify your payout status.';

  res
    .status(200)
    .set('Content-Type', 'text/html; charset=utf-8')
    .set('Cache-Control', 'no-store')
    .send(`<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <meta http-equiv="refresh" content="0;url=${deepLink}" />
  <title>Flash.Ink • Stripe Connect</title>
  <style>
    body {
      margin: 0;
      min-height: 100vh;
      display: flex;
      align-items: center;
      justify-content: center;
      background: #121414;
      color: #F9FAFA;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      padding: 24px;
      box-sizing: border-box;
    }
    .card {
      max-width: 380px;
      width: 100%;
      background: #1A1C1C;
      border: 1px solid #2E3232;
      border-radius: 20px;
      padding: 28px 24px;
      text-align: center;
    }
    h1 { font-size: 22px; margin: 0 0 10px; font-weight: 800; }
    p { font-size: 14px; line-height: 1.5; color: #919696; margin: 0 0 22px; }
    a.btn {
      display: inline-block;
      width: 100%;
      box-sizing: border-box;
      padding: 14px 20px;
      background: #EEC200;
      color: #121414;
      font-weight: 700;
      font-size: 15px;
      text-decoration: none;
      border-radius: 999px;
    }
    .hint { margin-top: 16px; font-size: 12px; color: #6B7272; }
  </style>
</head>
<body>
  <div class="card">
    <h1>${headline}</h1>
    <p>${subtitle}</p>
    <a class="btn" href="${deepLink}">Return to Flash.Ink</a>
    <p class="hint">Using the in-app browser? You can also tap <strong>Done</strong> in the corner.</p>
  </div>
  <script>
    window.location.replace(${JSON.stringify(deepLink)});
  </script>
</body>
</html>`);
});

/**
 * Callable Cloud Function: Create Stripe PaymentIntent for Flash Deposit
 *
 * Enforces server-authoritative pricing, artist Stripe Connect readiness,
 * first-2-bookings 0% platform fee allowance (`free_bookings_remaining`),
 * an atomic 10-minute checkout lock in Firestore, and Separate Charges & Transfers
 * escrow holding (`transfer_group`) until mutual in-person check-in.
 */
export const createPaymentIntent = onCall(
  { secrets: [stripeSecretKey] },
  async (request) => {
    if (!request.auth || !request.auth.uid) {
      throw new HttpsError(
        'unauthenticated',
        'Please sign in to pay a deposit and confirm your booking.'
      );
    }

    const signInProvider = request.auth.token?.firebase?.sign_in_provider;
    if (signInProvider === 'anonymous') {
      throw new HttpsError(
        'unauthenticated',
        'Please create or sign in to an account before booking.'
      );
    }

    const clientUid = request.auth.uid;
    await assertAgeVerifiedUser(clientUid, 'booking an appointment');

    const data = (request.data || {}) as {
      currency?: string;
      flashId?: string;
      flashTitle?: string;
      customRequestId?: string;
      parentAppointmentId?: string;
      healedPhotoUrl?: string;
      threadId?: string;
      customerEmail?: string;
      customerName?: string;
      customerPhone?: string;
      artistId?: string;
      bookingId?: string;
      selectedDate?: string;
      selectedTimeSlot?: string;
      startMinutes?: number;
      durationMinutes?: number;
      bufferMinutes?: number;
      holdId?: string;
      placement?: string;
      clientNotes?: string;
      isSilentAppointment?: boolean;
    };

    const targetArtistId = typeof data.artistId === 'string' ? data.artistId.trim() : '';
    if (!targetArtistId) {
      throw new HttpsError(
        'invalid-argument',
        'A valid artistId is required to create a booking deposit.'
      );
    }
    if (targetArtistId === clientUid) {
      throw new HttpsError(
        'failed-precondition',
        'Artists cannot book their own flash designs.'
      );
    }

    const dateKey = extractDateKey(data.selectedDate);
    const normalizedSlot = normalizeSlotLabel(data.selectedTimeSlot);
    const parsedStartMinutes =
      typeof data.startMinutes === 'number' && Number.isFinite(data.startMinutes)
        ? Math.floor(data.startMinutes)
        : parseTimeLabelToMinutes(normalizedSlot);
    if (!dateKey || !normalizedSlot || parsedStartMinutes === null) {
      throw new HttpsError(
        'invalid-argument',
        'A valid appointment date and time slot are required.'
      );
    }
    const cleanHoldId =
      typeof data.holdId === 'string' && data.holdId.trim().length > 0
        ? data.holdId.trim()
        : undefined;

    const bookingId = generateServerBookingId('INK');
    const flashId = typeof data.flashId === 'string' ? data.flashId.trim() : '';
    const customRequestId =
      typeof data.customRequestId === 'string' ? data.customRequestId.trim() : '';
    const parentAppointmentId =
      typeof data.parentAppointmentId === 'string'
        ? data.parentAppointmentId.trim()
        : '';
    const healedPhotoUrl =
      typeof data.healedPhotoUrl === 'string' ? data.healedPhotoUrl.trim() : '';
    const existingThreadId =
      typeof data.threadId === 'string' ? data.threadId.trim() : '';

    if (!flashId && !customRequestId && !parentAppointmentId) {
      throw new HttpsError(
        'invalid-argument',
        'A flashId, customRequestId, or parentAppointmentId is required so pricing can be verified on the server.'
      );
    }

    const currency = (data.currency || 'usd').toLowerCase();
    if (currency !== 'usd') {
      throw new HttpsError('invalid-argument', 'Only USD deposits are supported.');
    }

    // 1. Load payment config, artist profile, schedule, and private artist Stripe account.
    const [config, artistSnap, schedulePreSnap, financialsSnap] = await Promise.all([
      loadPaymentConfig(),
      db.collection('artists').doc(targetArtistId).get(),
      db.collection('artist_schedules').doc(targetArtistId).get(),
      db
        .collection('artists')
        .doc(targetArtistId)
        .collection('private')
        .doc('financials')
        .get(),
    ]);

    if (!artistSnap.exists) {
      throw new HttpsError('not-found', 'Artist profile could not be found.');
    }
    const artistData = (artistSnap.data() || {}) as Record<string, unknown>;
    const financialsData = (financialsSnap.exists ? financialsSnap.data() : {}) as Record<
      string,
      unknown
    >;

    const artistStripeAccountId =
      typeof financialsData.stripeAccountId === 'string'
        ? financialsData.stripeAccountId.trim()
        : '';
    const artistPayoutsEnabled =
      financialsData.payoutsEnabled === true &&
      financialsData.chargesEnabled === true;

    if (
      config.requireArtistStripeConnect &&
      (!artistStripeAccountId.startsWith('acct_') || !artistPayoutsEnabled)
    ) {
      throw new HttpsError(
        'failed-precondition',
        'This artist has not completed Stripe payout setup yet and cannot accept deposits right now.'
      );
    }

    const schedulePreData = (schedulePreSnap.exists ? schedulePreSnap.data() : {}) as Record<
      string,
      unknown
    >;
    const scheduleSlotDuration =
      typeof schedulePreData.slotDurationMinutes === 'number' &&
      schedulePreData.slotDurationMinutes > 0
        ? Math.floor(schedulePreData.slotDurationMinutes)
        : DEFAULT_FALLBACK_DURATION_MINUTES;
    let resolvedBufferMinutes =
      typeof schedulePreData.bufferDurationMinutes === 'number' &&
      schedulePreData.bufferDurationMinutes >= 0
        ? Math.floor(schedulePreData.bufferDurationMinutes)
        : DEFAULT_FALLBACK_BUFFER_MINUTES;

    // 2. Authoritative server-side price & availability resolution.
    let depositCents = 0;
    let totalPriceCents = 0;
    let resolvedTitle =
      typeof data.flashTitle === 'string' && data.flashTitle.trim().length > 0
        ? data.flashTitle.trim()
        : 'Tattoo Deposit';
    let resolvedImageUrl = '';
    let resolvedDuration = '2.0 hrs';
    let resolvedDurationMinutes = scheduleSlotDuration;
    let exclusiveFlash = false;
    let isTouchUp = false;
    let parentTattooTitle = '';
    let resolvedPlacement = String(data.placement || 'Forearm').trim();

    if (flashId) {
      const flashList = Array.isArray(artistData.flashArtworks)
        ? artistData.flashArtworks
        : [];
      const matched = flashList.find(
        (item) =>
          item &&
          typeof item === 'object' &&
          String((item as Record<string, unknown>).id || '').trim() === flashId
      ) as Record<string, unknown> | undefined;

      if (!matched) {
        throw new HttpsError(
          'not-found',
          'This flash artwork is no longer listed on the artist profile.'
        );
      }

      exclusiveFlash = isFlashExclusive(matched);
      if (exclusiveFlash && isFlashClaimed(matched)) {
        throw new HttpsError(
          'already-exists',
          'This one-off flash piece has already been claimed.'
        );
      }

      const depositDollars =
        typeof matched.deposit === 'number' && matched.deposit > 0
          ? matched.deposit
          : typeof artistData.minDeposit === 'number' && artistData.minDeposit > 0
            ? artistData.minDeposit
            : 50;
      const fullDollars =
        typeof matched.price === 'number' && matched.price > 0
          ? matched.price
          : typeof matched.fullPrice === 'number' && matched.fullPrice > 0
            ? matched.fullPrice
            : depositDollars * 3;

      depositCents = Math.round(depositDollars * 100);
      totalPriceCents = Math.round(fullDollars * 100);
      resolvedTitle =
        typeof matched.title === 'string' && matched.title.trim().length > 0
          ? matched.title.trim()
          : resolvedTitle;
      resolvedImageUrl =
        typeof matched.imageUrl === 'string' ? matched.imageUrl.trim() : '';
      resolvedDuration =
        typeof matched.estimatedTime === 'string' && matched.estimatedTime.trim().length > 0
          ? matched.estimatedTime.trim()
          : resolvedDuration;
      resolvedDurationMinutes = parseDurationStringMinutes(
        matched.estimatedTime,
        resolvedDurationMinutes
      );
    } else if (customRequestId) {
      const reqSnap = await db.collection('custom_requests').doc(customRequestId).get();
      if (!reqSnap.exists) {
        throw new HttpsError('not-found', 'Custom tattoo request could not be found.');
      }
      const reqData = (reqSnap.data() || {}) as Record<string, unknown>;
      const validatedCustom = validatePayableCustomRequest({
        reqData,
        artistData,
        clientUid,
        targetArtistId,
      });
      depositCents = validatedCustom.depositCents;
      totalPriceCents = validatedCustom.totalPriceCents;
      resolvedTitle =
        typeof reqData.category === 'string' && reqData.category.trim().length > 0
          ? `Custom: ${reqData.category.trim()}`
          : 'Custom Tattoo Deposit';
      resolvedImageUrl =
        typeof reqData.sketchImageUrl === 'string' ? reqData.sketchImageUrl.trim() : '';
      if (typeof reqData.durationMinutes === 'number' && reqData.durationMinutes > 0) {
        resolvedDurationMinutes = Math.max(
          15,
          Math.min(1440, Math.floor(reqData.durationMinutes))
        );
      }
      const hrs = resolvedDurationMinutes / 60;
      resolvedDuration = Number.isInteger(hrs) ? `${hrs} hrs` : `${hrs.toFixed(1)} hrs`;
    } else if (parentAppointmentId) {
      const validatedTouchUp = await validateTouchUpEligibility({
        clientUid,
        targetArtistId,
        parentAppointmentId,
      });
      if (validatedTouchUp.feeDollars <= 0) {
        throw new HttpsError(
          'failed-precondition',
          'This touch-up is complimentary ($0). Confirm directly without Stripe checkout.'
        );
      }
      isTouchUp = true;
      parentTattooTitle = validatedTouchUp.parentTitle;
      depositCents = Math.round(validatedTouchUp.feeDollars * 100);
      totalPriceCents = depositCents;
      resolvedTitle = `Touch-up: ${validatedTouchUp.parentTitle}`;
      resolvedImageUrl = healedPhotoUrl || validatedTouchUp.parentImageUrl;
      resolvedDurationMinutes = validatedTouchUp.durationMinutes;
      resolvedBufferMinutes = validatedTouchUp.bufferMinutes;
      resolvedDuration = formatDurationLabel(resolvedDurationMinutes);
      resolvedPlacement = validatedTouchUp.parentPlacement;
    }

    if (depositCents < 50 || depositCents > 1000000) {
      throw new HttpsError(
        'failed-precondition',
        'Deposit amount must be between $0.50 and $10,000.00.'
      );
    }

    // 3. Base platform fee (promo reservation & totalCharge are computed atomically in tx).
    const basePlatformFeeCents =
      Math.round(depositCents * (config.platformFeePercent / 100)) +
      config.platformFeeFlatCents;

    const resolvedEndMinutes =
      parsedStartMinutes + resolvedDurationMinutes + resolvedBufferMinutes;

    // 4. Pre-check appointments/bookings/locks/schedule collections for interval conflicts.
    await assertSlotIsAvailable(
      targetArtistId,
      dateKey,
      normalizedSlot,
      bookingId,
      clientUid,
      {
        startMinutes: parsedStartMinutes,
        durationMinutes: resolvedDurationMinutes,
        bufferMinutes: resolvedBufferMinutes,
        ignoreHoldId: cleanHoldId,
        isTouchUp,
      }
    );

    // 5. Atomically acquire per-day 10-minute checkout lock, reserve promo allowance,
    // and persist server-authoritative pending_payment booking document.
    const dayLockId = buildDayLockId(targetArtistId, dateKey);
    const flashLockId =
      flashId && exclusiveFlash ? buildFlashLockId(targetArtistId, flashId) : '';
    const dayLockRef = db.collection(CHECKOUT_LOCKS_COLLECTION).doc(dayLockId);
    const flashLockRef = flashLockId
      ? db.collection(CHECKOUT_LOCKS_COLLECTION).doc(flashLockId)
      : null;
    const scheduleRef = db.collection('artist_schedules').doc(targetArtistId);
    const artistRef = db.collection('artists').doc(targetArtistId);
    const bookingRef = db.collection('bookings').doc(bookingId);
    const userRef = db.collection('users').doc(clientUid);

    const nowMs = Date.now();
    const lockExpiresAtMs = nowMs + CHECKOUT_LOCK_TTL_MS;
    const nowTimestamp = admin.firestore.Timestamp.fromMillis(nowMs);
    const expiresAtTimestamp = admin.firestore.Timestamp.fromMillis(lockExpiresAtMs);
    const transferGroup = `booking_${bookingId}`;

    const txOutcome = await db.runTransaction(async (tx) => {
      const [
        bookingSnap,
        schedTxSnap,
        dayLockSnap,
        flashLockSnap,
        artistTxSnap,
        userTxSnap,
      ] = await Promise.all([
        tx.get(bookingRef),
        tx.get(scheduleRef),
        tx.get(dayLockRef),
        flashLockRef ? tx.get(flashLockRef) : Promise.resolve(null),
        flashId && exclusiveFlash ? tx.get(artistRef) : Promise.resolve(null),
        tx.get(userRef),
      ]);

      if (bookingSnap.exists) {
        throw new HttpsError(
          'already-exists',
          'A booking collision occurred. Please retry checkout.'
        );
      }

      // Re-verify schedule intervals inside transaction to eliminate race windows.
      if (schedTxSnap.exists) {
        const sched = (schedTxSnap.data() || {}) as Record<string, unknown>;
        assertIntervalIsAvailable({
          scheduleData: sched,
          dateKey,
          candidateStartMinutes: parsedStartMinutes,
          durationMinutes: resolvedDurationMinutes,
          bufferMinutes: resolvedBufferMinutes,
          nowMs,
          ignoreHoldId: cleanHoldId,
          isTouchUp,
        });
      }

      // Re-verify per-day atomic slot checkout locks against interval overlap.
      const activeDayLocks = pruneExpiredDayLocks(
        dayLockSnap.exists ? dayLockSnap.data()?.locks : undefined,
        nowMs
      );
      assertNoDayLockOverlap({
        activeLocks: activeDayLocks,
        candidateStart: parsedStartMinutes,
        candidateEnd: resolvedEndMinutes,
        clientUid,
        currentBookingId: bookingId,
      });

      // Re-verify exclusive flash artwork & flash lock.
      if (flashLockSnap && flashLockSnap.exists) {
        const lockData = (flashLockSnap.data() || {}) as Record<string, unknown>;
        const lockExp = readTimestampMillis(lockData.expiresAt);
        const lockBookingId = String(lockData.bookingId || '').trim();
        if (lockExp > nowMs && lockBookingId !== bookingId) {
          throw new HttpsError(
            'already-exists',
            'Another collector currently has this one-off flash piece reserved in checkout. Please try again in a few minutes.'
          );
        }
      }
      if (artistTxSnap && artistTxSnap.exists) {
        const freshArtist = (artistTxSnap.data() || {}) as Record<string, unknown>;
        const freshList = Array.isArray(freshArtist.flashArtworks)
          ? freshArtist.flashArtworks
          : [];
        const freshFlash = freshList.find(
          (item) =>
            item &&
            typeof item === 'object' &&
            String((item as Record<string, unknown>).id || '').trim() === flashId
        ) as Record<string, unknown> | undefined;
        if (freshFlash && isFlashExclusive(freshFlash) && isFlashClaimed(freshFlash)) {
          throw new HttpsError(
            'already-exists',
            'This one-off flash piece was just claimed by another collector.'
          );
        }
      }

      // Atomically reserve 1 promo credit inside the transaction so concurrent checkouts cannot reuse it.
      const userData = (
        userTxSnap.exists ? userTxSnap.data() : {}
      ) as Record<string, unknown>;
      const hasExistingAllowance =
        typeof userData.free_bookings_remaining === 'number';
      const currentRemaining = hasExistingAllowance
        ? Math.max(0, Math.floor(userData.free_bookings_remaining as number))
        : config.defaultFreeBookingsAllowance;
      const txPromoFeeWaived = currentRemaining > 0;
      const txPlatformFeeCents = txPromoFeeWaived ? 0 : basePlatformFeeCents;
      const txTotalChargeCents = depositCents + txPlatformFeeCents;
      const nextRemaining = txPromoFeeWaived
        ? Math.max(0, currentRemaining - 1)
        : currentRemaining;

      // Acquire per-day slot lock atomically (full document replacement so expired entries prune cleanly).
      const updatedDayLocks: Record<string, ActiveDayLockEntry> = {
        ...activeDayLocks,
        [bookingId]: {
          bookingId,
          holderClientId: clientUid,
          timeSlot: normalizedSlot,
          startMinutes: parsedStartMinutes,
          durationMinutes: resolvedDurationMinutes,
          bufferMinutes: resolvedBufferMinutes,
          endMinutes: resolvedEndMinutes,
          expiresAtMs: lockExpiresAtMs,
          createdAtMs: nowMs,
        },
      };
      const maxExpMs = Math.max(
        ...Object.values(updatedDayLocks).map((entry) => entry.expiresAtMs)
      );
      tx.set(dayLockRef, {
        lockType: 'day',
        artistId: targetArtistId,
        dateKey,
        locks: updatedDayLocks,
        expiresAt: admin.firestore.Timestamp.fromMillis(maxExpMs),
        updatedAt: nowTimestamp,
      });

      if (flashLockRef) {
        tx.set(flashLockRef, {
          lockType: 'flash',
          artistId: targetArtistId,
          flashId,
          bookingId,
          holderClientId: clientUid,
          createdAt: nowTimestamp,
          expiresAt: expiresAtTimestamp,
        });
      }

      tx.set(
        userRef,
        {
          uid: clientUid,
          free_bookings_remaining: nextRemaining,
          updatedAt: nowTimestamp,
        },
        { merge: true }
      );

      tx.set(
        bookingRef,
        {
          id: bookingId,
          bookingId,
          clientId: clientUid,
          artistId: targetArtistId,
          artistName: String(artistData.name || artistData.displayName || 'Artist'),
          artistAvatar: String(artistData.avatarUrl || artistData.photoUrl || ''),
          studioName: String(artistData.studioName || artistData.studioType || 'Studio'),
          studioLocation: String(artistData.location || ''),
          ...(flashId ? { flashId, flashIsExclusive: exclusiveFlash } : {}),
          ...(customRequestId ? { customRequestId } : {}),
          ...(cleanHoldId ? { holdId: cleanHoldId } : {}),
          ...(isTouchUp
            ? {
                isTouchUp: true,
                parentAppointmentId,
                parentTattooTitle,
                ...(healedPhotoUrl ? { healedPhotoUrl } : {}),
              }
            : {}),
          threadId:
            existingThreadId && existingThreadId.startsWith('dm_')
              ? existingThreadId
              : buildCanonicalThreadId(clientUid, targetArtistId),
          flashTitle: resolvedTitle,
          flashImageUrl: resolvedImageUrl,
          artworkImageUrl: resolvedImageUrl,
          estimatedTime: resolvedDuration,
          selectedDate: data.selectedDate || dateKey,
          selectedDateKey: dateKey,
          selectedTimeSlot: String(data.selectedTimeSlot || normalizedSlot).trim(),
          startMinutes: parsedStartMinutes,
          durationMinutes: resolvedDurationMinutes,
          bufferMinutes: resolvedBufferMinutes,
          endMinutes: resolvedEndMinutes,
          placement: resolvedPlacement,
          clientName: String(
            data.customerName || userData.displayName || userData.username || 'Client'
          ).trim(),
          clientEmail: String(data.customerEmail || request.auth?.token.email || '').trim(),
          clientPhone: String(
            data.customerPhone || request.auth?.token.phone_number || ''
          ).trim(),
          ...(data.clientNotes ? { clientNotes: String(data.clientNotes).trim() } : {}),
          isSilentAppointment: data.isSilentAppointment === true,
          depositAmount: Math.round(depositCents / 100),
          totalAmount: Math.round(totalPriceCents / 100),
          depositAmountCents: depositCents,
          totalPriceCents,
          platformFeeCents: txPlatformFeeCents,
          totalChargeCents: txTotalChargeCents,
          artistPayoutCents: depositCents,
          promoFeeWaived: txPromoFeeWaived,
          promoReserved: txPromoFeeWaived,
          promoRestored: false,
          transferGroup,
          dayLockId,
          slotLockId: dayLockId,
          ...(flashLockId ? { flashLockId } : {}),
          lockExpiresAt: expiresAtTimestamp,
          status: 'pending_payment',
          escrowStatus: 'pending',
          createdAt: nowTimestamp,
          updatedAt: nowTimestamp,
        },
        { merge: true }
      );

      return {
        promoFeeWaived: txPromoFeeWaived,
        platformFeeCents: txPlatformFeeCents,
        totalChargeCents: txTotalChargeCents,
        freeBookingsRemaining: nextRemaining,
      };
    });

    const {
      promoFeeWaived,
      platformFeeCents,
      totalChargeCents,
      freeBookingsRemaining,
    } = txOutcome;

    // 6. Create Stripe PaymentIntent held on platform account (Separate Charges & Transfers).
    let createdPaymentIntentId = '';
    try {
      const stripe = getStripeClient();
      const customerEmail =
        typeof data.customerEmail === 'string' && data.customerEmail.trim().length > 0
          ? data.customerEmail.trim()
          : request.auth.token.email || undefined;

      const params: Stripe.PaymentIntentCreateParams = {
        amount: totalChargeCents,
        currency,
        automatic_payment_methods: { enabled: true },
        transfer_group: transferGroup,
        payment_method_options: {
          card: {
            request_three_d_secure: 'automatic',
          },
        },
        description: `Flash.Ink Deposit: ${resolvedTitle}`,
        ...(customerEmail ? { receipt_email: customerEmail } : {}),
        metadata: {
          booking_id: bookingId,
          client_id: clientUid,
          artist_id: targetArtistId,
          artist_stripe_account_id: artistStripeAccountId,
          flash_id: flashId,
          flash_is_exclusive: exclusiveFlash ? 'true' : 'false',
          flash_title: resolvedTitle,
          custom_request_id: customRequestId,
          is_touch_up: isTouchUp ? 'true' : 'false',
          parent_appointment_id: parentAppointmentId,
          customer_name: String(data.customerName || '').trim(),
          selected_date: dateKey,
          selected_time_slot: String(data.selectedTimeSlot || normalizedSlot).trim(),
          start_minutes: String(parsedStartMinutes),
          duration_minutes: String(resolvedDurationMinutes),
          buffer_minutes: String(resolvedBufferMinutes),
          placement: resolvedPlacement,
          deposit_cents: String(depositCents),
          platform_fee_cents: String(platformFeeCents),
          total_price_cents: String(totalPriceCents),
          promo_fee_waived: promoFeeWaived ? 'true' : 'false',
          day_lock_id: dayLockId,
          slot_lock_id: dayLockId,
          flash_lock_id: flashLockId,
        },
      };

      const paymentIntent = await stripe.paymentIntents.create(params, {
        idempotencyKey: `pi_create_${bookingId}`,
      });
      createdPaymentIntentId = paymentIntent.id;

      await bookingRef.set(
        {
          stripePaymentIntentId: paymentIntent.id,
          paymentIntentId: paymentIntent.id,
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      return {
        clientSecret: paymentIntent.client_secret,
        id: paymentIntent.id,
        bookingId,
        lockExpiresAt: new Date(lockExpiresAtMs).toISOString(),
        depositCents,
        platformFeeCents,
        totalChargeCents,
        promoFeeWaived,
        freeBookingsRemaining,
      };
    } catch (err: unknown) {
      if (createdPaymentIntentId) {
        await getStripeClient()
          .paymentIntents.cancel(createdPaymentIntentId)
          .catch(() => undefined);
      }
      await cleanupCheckoutLocks({
        dayLockId,
        flashLockId: flashLockId || undefined,
        bookingId,
        markStatus: 'payment_failed',
      }).catch(() => undefined);

      if (err instanceof HttpsError) {
        throw err;
      }
      const message =
        err instanceof Error ? err.message : 'Unable to create Stripe PaymentIntent.';
      throw new HttpsError('internal', message);
    }
  }
);

/**
 * Callable Cloud Function: Release an active 10-minute checkout lock
 * when a collector cancels or backs out of Stripe PaymentSheet.
 */
export const releaseCheckoutLock = onCall(
  { secrets: [stripeSecretKey] },
  async (request) => {
    if (!request.auth || !request.auth.uid) {
      throw new HttpsError(
        'unauthenticated',
        'Sign in is required to release a checkout lock.'
      );
    }

    const clientUid = request.auth.uid;
    const data = (request.data || {}) as {
      bookingId?: string;
      artistId?: string;
      flashId?: string;
      selectedDate?: string;
      selectedTimeSlot?: string;
    };

    const bookingId = typeof data.bookingId === 'string' ? data.bookingId.trim() : '';
    if (!bookingId) {
      return { released: false };
    }

    const bookingRef = db.collection('bookings').doc(bookingId);
    const bookingSnap = await bookingRef.get();
    if (!bookingSnap.exists) {
      return { released: false };
    }

    const bookingData = (bookingSnap.data() || {}) as Record<string, unknown>;
    if (String(bookingData.clientId || '').trim() !== clientUid) {
      throw new HttpsError(
        'permission-denied',
        'Cannot release another user’s checkout lock.'
      );
    }
    if (String(bookingData.status || '').trim() !== 'pending_payment') {
      return { released: false };
    }

    const paymentIntentId = String(
      bookingData.stripePaymentIntentId || bookingData.paymentIntentId || ''
    ).trim();
    if (paymentIntentId.startsWith('pi_')) {
      try {
        const stripe = getStripeClient();
        await stripe.paymentIntents.cancel(paymentIntentId);
      } catch (cancelErr: unknown) {
        const code =
          cancelErr && typeof cancelErr === 'object' && 'code' in cancelErr
            ? String((cancelErr as { code?: unknown }).code || '')
            : '';
        if (
          code &&
          code !== 'payment_intent_unexpected_state' &&
          code !== 'resource_missing'
        ) {
          console.warn(
            'Non-fatal PaymentIntent cancel failure in releaseCheckoutLock:',
            cancelErr
          );
        }
      }
    }

    const rawDayOrSlotLockId = String(
      bookingData.dayLockId || bookingData.slotLockId || ''
    ).trim();
    const dayLockId = rawDayOrSlotLockId.startsWith('day_')
      ? rawDayOrSlotLockId
      : undefined;
    const slotLockId = rawDayOrSlotLockId.startsWith('slot_')
      ? rawDayOrSlotLockId
      : undefined;
    const flashLockId =
      typeof bookingData.flashLockId === 'string' &&
      bookingData.flashLockId.trim().length > 0
        ? bookingData.flashLockId.trim()
        : undefined;

    await cleanupCheckoutLocks({
      dayLockId,
      slotLockId,
      flashLockId,
      bookingId,
      markStatus: 'canceled',
    });

    return { released: true, bookingId };
  }
);

function buildCanonicalThreadId(clientId: string, artistId: string): string {
  const cleanClient = clientId.trim().replace(/[/\s]+/g, '_');
  const cleanArtist = artistId.trim().replace(/[/\s]+/g, '_');
  return `dm_${cleanClient}_${cleanArtist}`;
}

/**
 * Stripe Connect Webhook: Verify Artist Payout Account & Confirm Escrowed Deposits
 *
 * Handles:
 * - `account.updated`: Confirms Stripe Connect onboarding and records payout readiness
 *   inside `artists/{uid}/private/financials` plus public `stripePayoutsReady` flag.
 * - `payment_intent.succeeded`: Atomically confirms booking in escrow, marks one-off
 *   flash claimed, decrements `free_bookings_remaining`, creates confirmed appointment,
 *   provisions canonical deposit-gated chat (`chats/dm_{clientId}_{artistId}`), and clears locks.
 * - `payment_intent.payment_failed` / `payment_intent.canceled`: Releases 10-min checkout locks.
 */
export const stripeConnectWebhook = onRequest(
  {
    secrets: [
      stripeSecretKey,
      stripeWebhookSecret,
      stripeConnectWebhookSecret,
    ],
  },
  async (req, res) => {
    const sig = req.headers['stripe-signature'];
    const platformSecret = (
      stripeWebhookSecret.value() ||
      process.env.STRIPE_WEBHOOK_SECRET ||
      ''
    ).trim();
    const connectSecret = (
      process.env.STRIPE_CONNECT_WEBHOOK_SECRET !== undefined
        ? stripeConnectWebhookSecret.value() ||
          process.env.STRIPE_CONNECT_WEBHOOK_SECRET ||
          ''
        : ''
    ).trim();

    if (!sig || (!platformSecret && !connectSecret)) {
      res.status(400).send('Missing Stripe signature or webhook secret.');
      return;
    }

    let event: Stripe.Event | null = null;
    let verifiedSource: 'platform' | 'connect' = 'platform';
    let lastVerifyError: unknown = null;
    const stripe = getStripeClient();

    if (platformSecret) {
      try {
        event = stripe.webhooks.constructEvent(req.rawBody, sig, platformSecret);
        verifiedSource = 'platform';
      } catch (err: unknown) {
        lastVerifyError = err;
      }
    }

    if (!event && connectSecret && connectSecret !== platformSecret) {
      try {
        event = stripe.webhooks.constructEvent(req.rawBody, sig, connectSecret);
        verifiedSource = 'connect';
      } catch (err: unknown) {
        lastVerifyError = err;
      }
    }

    if (!event) {
      const message =
        lastVerifyError instanceof Error
          ? lastVerifyError.message
          : 'Unknown webhook error';
      res.status(400).send(`Webhook Error: ${message}`);
      return;
    }

    // Connected-account destinations may only mutate artist Connect status via account.updated.
    const isConnectedAccountEvent =
      verifiedSource === 'connect' ||
      (typeof event.account === 'string' && event.account.trim().length > 0);
    if (isConnectedAccountEvent && event.type !== 'account.updated') {
      res.status(200).json({ received: true, ignoredConnectedEvent: true });
      return;
    }

    const eventRef = db
      .collection(STRIPE_WEBHOOK_EVENTS_COLLECTION)
      .doc(event.id);

    if (event.type === 'account.updated') {
      const account = event.data.object as Stripe.Account;
      const uid = account.metadata?.firebaseUid;
      const summary = extractStripeAccountSummary(account);

      const acctTxResult = await db.runTransaction(async (tx) => {
        const eventSnap = await tx.get(eventRef);
        const financialsRef = uid
          ? db
              .collection('artists')
              .doc(uid)
              .collection('private')
              .doc('financials')
          : null;
        const artistRef = uid ? db.collection('artists').doc(uid) : null;
        const finSnap = financialsRef ? await tx.get(financialsRef) : null;

        if (eventSnap.exists && eventSnap.data()?.status === 'processed') {
          return { duplicate: true as const, shouldSetClaims: false };
        }

        let appliedAccountUpdate = false;
        if (uid && financialsRef && artistRef) {
          const existingStripeAccountId =
            finSnap && finSnap.exists
              ? String(finSnap.data()?.stripeAccountId || '').trim()
              : '';
          const matchesLinkedAccount =
            !existingStripeAccountId || existingStripeAccountId === account.id;
          const lastCreated =
            finSnap && finSnap.exists
              ? finSnap.data()?.lastStripeAccountEventCreated
              : undefined;
          if (
            matchesLinkedAccount &&
            shouldApplyAccountUpdateEvent(lastCreated, event.created)
          ) {
            writeStripeAccountStateInTx({
              tx,
              financialsRef,
              artistRef,
              account,
              summary,
              eventCreated: event.created,
            });
            appliedAccountUpdate = true;
          }
        }

        tx.set(eventRef, {
          eventId: event.id,
          type: event.type,
          status: 'processed',
          created: event.created,
          processedAt: admin.firestore.FieldValue.serverTimestamp(),
        });

        return {
          duplicate: false as const,
          shouldSetClaims: appliedAccountUpdate && summary.isReady,
        };
      });

      if (acctTxResult.duplicate) {
        res.status(200).json({ received: true, duplicate: true });
        return;
      }

      if (uid && acctTxResult.shouldSetClaims) {
        await mergeCustomUserClaims(uid, {
          role: 'artist',
          isArtist: true,
          isClient: true,
          stripeAccountId: account.id,
          verifiedArtist: true,
        });
      }
    } else if (event.type === 'payment_intent.succeeded') {
      const paymentIntent = event.data.object as Stripe.PaymentIntent;
      if ((paymentIntent.currency || '').toLowerCase() !== 'usd') {
        res.status(400).send('Unsupported payment currency.');
        return;
      }

      const metadata = paymentIntent.metadata || {};
      const bookingId = (metadata.booking_id || '').trim();
      const clientId = (metadata.client_id || '').trim();
      const artistId = (metadata.artist_id || '').trim();
      const flashId = (metadata.flash_id || '').trim();
      const flashIsExclusive = metadata.flash_is_exclusive === 'true';
      const promoFeeWaived = metadata.promo_fee_waived === 'true';
      const rawDayOrSlotLockId = (
        metadata.day_lock_id ||
        metadata.slot_lock_id ||
        ''
      ).trim();
      const metadataDateKey = extractDateKey(metadata.selected_date);
      const dayLockId = rawDayOrSlotLockId.startsWith('day_')
        ? rawDayOrSlotLockId
        : metadataDateKey && artistId
          ? buildDayLockId(artistId, metadataDateKey)
          : '';
      const legacySlotLockId = rawDayOrSlotLockId.startsWith('slot_')
        ? rawDayOrSlotLockId
        : '';
      const flashLockId = (metadata.flash_lock_id || '').trim();

      const chargeId =
        typeof paymentIntent.latest_charge === 'string'
          ? paymentIntent.latest_charge
          : paymentIntent.latest_charge?.id || '';

      if (bookingId && clientId && artistId) {
        const bookingRef = db.collection('bookings').doc(bookingId);
        const scheduleRef = db.collection('artist_schedules').doc(artistId);
        const artistRef = db.collection('artists').doc(artistId);
        const artistPrivateSettingsRef = artistRef
          .collection('private')
          .doc('settings');
        const userRef = db.collection('users').doc(clientId);
        const appointmentRef = db
          .collection('appointments')
          .doc(`cal_${bookingId}`);
        const canonicalThreadId = buildCanonicalThreadId(clientId, artistId);
        const canonicalThreadRef = db.collection('chats').doc(canonicalThreadId);
        const dayLockRef = dayLockId
          ? db.collection(CHECKOUT_LOCKS_COLLECTION).doc(dayLockId)
          : null;
        const legacySlotLockRef = legacySlotLockId
          ? db.collection(CHECKOUT_LOCKS_COLLECTION).doc(legacySlotLockId)
          : null;
        const flashLockRef = flashLockId
          ? db.collection(CHECKOUT_LOCKS_COLLECTION).doc(flashLockId)
          : null;

        let txResult:
          | { outcome: 'duplicate' }
          | { outcome: 'already_confirmed' }
          | { outcome: 'already_settled' }
          | { outcome: 'confirmed' }
          | {
              outcome: 'overbooked_refund';
              promoReserved: boolean;
              promoRestored: boolean;
            };
        try {
          txResult = await db.runTransaction(async (tx) => {
          const [
            eventSnap,
            bookingSnap,
            schedSnap,
            dayLockSnap,
            legacySlotLockSnap,
            flashLockSnap,
            artistSnap,
            artistPrivateSettingsSnap,
            userSnap,
            canonicalThreadSnap,
          ] = await Promise.all([
            tx.get(eventRef),
            tx.get(bookingRef),
            tx.get(scheduleRef),
            dayLockRef ? tx.get(dayLockRef) : Promise.resolve(null),
            legacySlotLockRef ? tx.get(legacySlotLockRef) : Promise.resolve(null),
            flashLockRef ? tx.get(flashLockRef) : Promise.resolve(null),
            tx.get(artistRef),
            tx.get(artistPrivateSettingsRef),
            promoFeeWaived ? tx.get(userRef) : Promise.resolve(null),
            tx.get(canonicalThreadRef),
          ]);

          if (eventSnap.exists && eventSnap.data()?.status === 'processed') {
            return { outcome: 'duplicate' as const };
          }

          const nowMs = Date.now();
          const nowTs = admin.firestore.Timestamp.fromMillis(nowMs);
          const nowIso = new Date(nowMs).toISOString();

          const existingBooking = (
            bookingSnap.exists ? bookingSnap.data() : {}
          ) as Record<string, unknown>;
          const transition = canConfirmBookingFromStatus(existingBooking.status);

          if (transition === 'already_confirmed') {
            tx.set(eventRef, {
              eventId: event.id,
              type: event.type,
              bookingId,
              status: 'processed',
              outcome: 'already_confirmed',
              created: event.created,
              processedAt: nowTs,
            });
            return { outcome: 'already_confirmed' as const };
          }

          if (
            isSettledTerminalBookingState(
              existingBooking.status,
              existingBooking.escrowStatus
            )
          ) {
            tx.set(eventRef, {
              eventId: event.id,
              type: event.type,
              bookingId,
              status: 'processed',
              outcome: 'already_settled',
              created: event.created,
              processedAt: nowTs,
            });
            return { outcome: 'already_settled' as const };
          }

          const depositCents =
            Number(metadata.deposit_cents) ||
            (typeof existingBooking.depositAmountCents === 'number'
              ? existingBooking.depositAmountCents
              : paymentIntent.amount);
          const platformFeeCents =
            Number(metadata.platform_fee_cents) ||
            (typeof existingBooking.platformFeeCents === 'number'
              ? existingBooking.platformFeeCents
              : 0);
          const totalPriceCents =
            Number(metadata.total_price_cents) ||
            (typeof existingBooking.totalPriceCents === 'number'
              ? existingBooking.totalPriceCents
              : depositCents * 3);

          const expectedChargeCents = depositCents + platformFeeCents;
          const receivedCents =
            typeof paymentIntent.amount_received === 'number' &&
            paymentIntent.amount_received > 0
              ? paymentIntent.amount_received
              : paymentIntent.amount;
          if (receivedCents < expectedChargeCents) {
            throw new Error(
              `PaymentIntent ${paymentIntent.id} received ${receivedCents} cents, expected at least ${expectedChargeCents} cents.`
            );
          }

          const isTouchUp =
            existingBooking.isTouchUp === true ||
            metadata.is_touch_up === 'true';
          const selectedDate = String(
            existingBooking.selectedDate || metadata.selected_date || ''
          ).trim();
          const selectedDateKey =
            extractDateKey(existingBooking.selectedDateKey) ||
            extractDateKey(selectedDate) ||
            metadataDateKey;
          const selectedTimeSlot = String(
            existingBooking.selectedTimeSlot || metadata.selected_time_slot || ''
          ).trim();
          const resolvedStartMin =
            typeof existingBooking.startMinutes === 'number'
              ? Math.floor(existingBooking.startMinutes)
              : String(metadata.start_minutes || '').trim().length > 0 &&
                  Number.isFinite(Number(metadata.start_minutes))
                ? Math.floor(Number(metadata.start_minutes))
                : parseTimeLabelToMinutes(selectedTimeSlot);
          const resolvedDurMin =
            typeof existingBooking.durationMinutes === 'number' &&
            existingBooking.durationMinutes > 0
              ? Math.floor(existingBooking.durationMinutes)
              : Number(metadata.duration_minutes) > 0
                ? Math.floor(Number(metadata.duration_minutes))
                : DEFAULT_FALLBACK_DURATION_MINUTES;
          const resolvedBufMin =
            typeof existingBooking.bufferMinutes === 'number' &&
            existingBooking.bufferMinutes >= 0
              ? Math.floor(existingBooking.bufferMinutes)
              : String(metadata.buffer_minutes || '').trim().length > 0 &&
                  Number.isFinite(Number(metadata.buffer_minutes)) &&
                  Number(metadata.buffer_minutes) >= 0
                ? Math.floor(Number(metadata.buffer_minutes))
                : DEFAULT_FALLBACK_BUFFER_MINUTES;
          const resolvedEndMin =
            typeof existingBooking.endMinutes === 'number' &&
            resolvedStartMin !== null &&
            existingBooking.endMinutes > resolvedStartMin
              ? Math.floor(existingBooking.endMinutes)
              : resolvedStartMin !== null
                ? resolvedStartMin + resolvedDurMin + resolvedBufMin
                : null;

          let overbookReason = '';
          if (transition === 'reject_stale') {
            overbookReason = `Booking was already ${String(existingBooking.status)}.`;
          }

          if (!overbookReason && artistSnap.exists && flashId && flashIsExclusive) {
            const aData = (artistSnap.data() || {}) as Record<string, unknown>;
            const artworks = Array.isArray(aData.flashArtworks)
              ? aData.flashArtworks
              : [];
            const matchedFlash = artworks.find(
              (item) =>
                item &&
                typeof item === 'object' &&
                String((item as Record<string, unknown>).id || '').trim() === flashId
            ) as Record<string, unknown> | undefined;
            if (matchedFlash && isFlashClaimed(matchedFlash)) {
              overbookReason = 'Exclusive flash artwork was already claimed.';
            }
          }

          if (
            !overbookReason &&
            schedSnap.exists &&
            selectedDateKey &&
            resolvedStartMin !== null
          ) {
            try {
              const schedData = (schedSnap.data() || {}) as Record<string, unknown>;
              const holdId =
                typeof existingBooking.holdId === 'string' &&
                existingBooking.holdId.trim().length > 0
                  ? existingBooking.holdId.trim()
                  : undefined;
              assertIntervalIsAvailable({
                scheduleData: schedData,
                dateKey: selectedDateKey,
                candidateStartMinutes: resolvedStartMin,
                durationMinutes: resolvedDurMin,
                bufferMinutes: resolvedBufMin,
                nowMs,
                ignoreHoldId: holdId,
                isTouchUp,
              });
            } catch (availErr: unknown) {
              overbookReason =
                availErr instanceof Error
                  ? availErr.message
                  : 'Time slot was claimed before late payment completed.';
            }
          }

          if (overbookReason) {
            tx.set(
              bookingRef,
              {
                status: 'overbooked_refund_pending',
                escrowStatus: 'refund_pending',
                overbookedReason: overbookReason,
                paymentIntentId: paymentIntent.id,
                stripePaymentIntentId: paymentIntent.id,
                ...(chargeId ? { chargeId } : {}),
                updatedAt: nowTs,
              },
              { merge: true }
            );

            applyLockReleaseWritesInTx({
              tx,
              nowMs,
              nowTs,
              bookingId,
              dayLockRef,
              dayLockSnap,
              legacySlotLockRef,
              legacySlotLockSnap,
              flashLockRef,
              flashLockSnap,
            });

            tx.set(eventRef, {
              eventId: event.id,
              type: event.type,
              bookingId,
              status: 'refund_pending',
              outcome: 'overbooked_refund',
              created: event.created,
              processedAt: nowTs,
            });

            return {
              outcome: 'overbooked_refund' as const,
              promoReserved: existingBooking.promoReserved === true,
              promoRestored: existingBooking.promoRestored === true,
            };
          }

          const threadId = canonicalThreadId;
          const threadRef = canonicalThreadRef;
          const parentAppointmentId = String(
            existingBooking.parentAppointmentId ||
              metadata.parent_appointment_id ||
              ''
          ).trim();
          const parentTattooTitle = String(
            existingBooking.parentTattooTitle || ''
          ).trim();
          const healedPhotoUrl = String(
            existingBooking.healedPhotoUrl || ''
          ).trim();

          const depositDollars = Math.round(depositCents / 100);
          const depositDisplay = formatUsdFromCents(depositCents);
          const receiptAmountNumeric = Number((depositCents / 100).toFixed(2));
          const fullPriceDollars = Math.round(totalPriceCents / 100);
          const flashTitle = String(
            existingBooking.flashTitle || metadata.flash_title || 'Flash Tattoo'
          ).trim();
          const clientName = String(
            existingBooking.clientName || metadata.customer_name || 'Client'
          ).trim();
          const artistName = String(
            existingBooking.artistName || 'Artist'
          ).trim();
          const placement = String(
            existingBooking.placement || metadata.placement || 'Forearm'
          ).trim();

          tx.set(
            bookingRef,
            {
              status: 'deposit_confirmed',
              escrowStatus: 'held',
              paymentIntentId: paymentIntent.id,
              stripePaymentIntentId: paymentIntent.id,
              ...(chargeId ? { chargeId } : {}),
              depositPaidCents: depositCents,
              platformFeeCents,
              totalChargeCents: receivedCents,
              artistPayoutCents: depositCents,
              transferGroup: paymentIntent.transfer_group || `booking_${bookingId}`,
              depositPaidAt: admin.firestore.FieldValue.serverTimestamp(),
              confirmedAt: admin.firestore.FieldValue.serverTimestamp(),
              updatedAt: admin.firestore.FieldValue.serverTimestamp(),
              ...(promoFeeWaived ? { promoConsumed: true } : {}),
            },
            { merge: true }
          );

          // Legacy pre-Batch-2 fallback: only decrement here if promo was NOT reserved at createPaymentIntent.
          if (
            promoFeeWaived &&
            existingBooking.promoReserved !== true &&
            existingBooking.promoConsumed !== true &&
            userSnap
          ) {
            const uData = (
              userSnap.exists ? userSnap.data() : {}
            ) as Record<string, unknown>;
            const currentRemaining =
              typeof uData.free_bookings_remaining === 'number'
                ? Math.floor(uData.free_bookings_remaining)
                : DEFAULT_FREE_BOOKINGS_ALLOWANCE;
            tx.set(
              userRef,
              {
                free_bookings_remaining: Math.max(0, currentRemaining - 1),
                updatedAt: admin.firestore.FieldValue.serverTimestamp(),
              },
              { merge: true }
            );
          }

          // Mark one-off flash piece as claimed on the artist document.
          if (artistSnap.exists && flashId && flashIsExclusive) {
            const aData = (artistSnap.data() || {}) as Record<string, unknown>;
            const artworks = Array.isArray(aData.flashArtworks)
              ? aData.flashArtworks
              : [];
            let modified = false;
            const updatedArtworks = artworks.map((item) => {
              if (
                item &&
                typeof item === 'object' &&
                String((item as Record<string, unknown>).id || '').trim() === flashId
              ) {
                modified = true;
                return {
                  ...(item as Record<string, unknown>),
                  status: 'claimed',
                  isClaimed: true,
                };
              }
              return item;
            });
            if (modified) {
              const availableCount = updatedArtworks.filter((item) => {
                if (!item || typeof item !== 'object') return false;
                return !isFlashClaimed(item as Record<string, unknown>);
              }).length;
              tx.set(
                artistRef,
                {
                  flashArtworks: updatedArtworks,
                  availablePieces: availableCount,
                  updatedAt: admin.firestore.FieldValue.serverTimestamp(),
                },
                { merge: true }
              );
            }
          }

          // Create/update authoritative confirmed appointment record.
          tx.set(
            appointmentRef,
            {
              id: `cal_${bookingId}`,
              bookingId,
              clientId,
              artistId,
              clientName,
              ...(existingBooking.clientAvatar
                ? { clientAvatar: existingBooking.clientAvatar }
                : {}),
              artistName,
              ...(existingBooking.artistAvatar
                ? { artistAvatar: existingBooking.artistAvatar }
                : {}),
              studioName: String(existingBooking.studioName || 'Studio'),
              studioAddress: String(existingBooking.studioLocation || ''),
              serviceType: isTouchUp
                ? flashTitle.startsWith('Touch-up')
                  ? flashTitle
                  : `Touch-up: ${flashTitle}`
                : `Flash: ${flashTitle}`,
              flashTitle,
              ...(isTouchUp
                ? {
                    isTouchUp: true,
                    ...(parentAppointmentId ? { parentAppointmentId } : {}),
                    ...(parentTattooTitle ? { parentTattooTitle } : {}),
                    ...(healedPhotoUrl ? { healedPhotoUrl } : {}),
                  }
                : {}),
              duration: String(existingBooking.estimatedTime || '2.0 hrs'),
              ...(resolvedStartMin !== null ? { startMinutes: resolvedStartMin } : {}),
              durationMinutes: resolvedDurMin,
              bufferMinutes: resolvedBufMin,
              ...(resolvedEndMin !== null ? { endMinutes: resolvedEndMin } : {}),
              time: selectedTimeSlot,
              scheduledDate: selectedDate || selectedDateKey || '',
              date: selectedDateKey || selectedDate,
              placement,
              notes: String(existingBooking.clientNotes || ''),
              isSilentAppointment: existingBooking.isSilentAppointment === true,
              depositPaid: depositDollars,
              depositPaidCents: depositCents,
              fullPrice: fullPriceDollars,
              balanceDue: Math.max(0, fullPriceDollars - depositDollars),
              artworkImageUrl: String(existingBooking.flashImageUrl || ''),
              visitType: isTouchUp ? 'Touch-up' : 'Flash Tattoo',
              status: 'confirmed',
              escrowStatus: 'held',
              paymentIntentId: paymentIntent.id,
              updatedAt: nowIso,
            },
            { merge: true }
          );

          // Atomically persist booked interval onto artist_schedules BEFORE deleting lock (closes C-03 trigger lag).
          if (selectedDateKey && resolvedStartMin !== null && resolvedEndMin !== null) {
            const schedData = (
              schedSnap.exists ? schedSnap.data() : {}
            ) as Record<string, unknown>;
            const updatedBookedSlots = appendBookedSlotIfAbsent(
              schedData.bookedSlots,
              {
                date: selectedDateKey,
                time: selectedTimeSlot || formatMinutesToTimeLabel(resolvedStartMin),
                startMinutes: resolvedStartMin,
                durationMinutes: resolvedDurMin,
                bufferMinutes: resolvedBufMin,
                endMinutes: resolvedEndMin,
              }
            );
            tx.set(
              scheduleRef,
              {
                artistId,
                bookedSlots: updatedBookedSlots,
                updatedAt: nowIso,
              },
              { merge: true }
            );
          }

          // Provision or update canonical deposit-gated chat thread (`dm_{clientId}_{artistId}`).
          const receiptMsgId = `msg_${bookingId}_receipt`;
          const receiptText = isTouchUp
            ? `Touch-up booked for "${parentTattooTitle || flashTitle}" on ${selectedDate} at ${selectedTimeSlot}. $${depositDisplay} fee paid.`
            : `Flash piece "${flashTitle}" claimed for ${selectedDate} at ${selectedTimeSlot}. Deposit of $${depositDisplay} received.`;
          const receiptMessage: Record<string, unknown> = {
            id: receiptMsgId,
            senderId: clientId,
            senderName: clientName,
            text: receiptText,
            timestamp: nowIso,
            isFromArtist: false,
            type: 'receipt',
            receiptAmount: receiptAmountNumeric,
            ...(selectedDate ? { appointmentDate: selectedDate } : {}),
            ...(selectedTimeSlot ? { appointmentTimeSlot: selectedTimeSlot } : {}),
            artistName,
            studioLocation: String(
              existingBooking.studioLocation || existingBooking.studioName || ''
            ),
            flashTitle,
            placement,
            flashImageUrl: String(existingBooking.flashImageUrl || ''),
          };

          // For Flash bookings, optionally append the artist's customizable
          // plain-text confirmation message right below the receipt card.
          const DEFAULT_FLASH_CONFIRMATION_MESSAGE =
            'Thanks for booking! Please arrive 10 minutes early, eat beforehand, and bring a valid photo ID. Feel free to message me here if you have any questions before your session.';
          const privateSettingsData = (
            artistPrivateSettingsSnap.exists
              ? artistPrivateSettingsSnap.data()
              : {}
          ) as Record<string, unknown>;
          const confirmationEnabled =
            typeof privateSettingsData.flashBookingConfirmationEnabled === 'boolean'
              ? privateSettingsData.flashBookingConfirmationEnabled
              : true;
          const rawConfirmationMessage =
            typeof privateSettingsData.flashBookingConfirmationMessage === 'string'
              ? privateSettingsData.flashBookingConfirmationMessage.trim()
              : '';
          const resolvedConfirmationText = (
            rawConfirmationMessage || DEFAULT_FLASH_CONFIRMATION_MESSAGE
          ).slice(0, 1000);

          const confirmationMsgId = `msg_${bookingId}_confirmation`;
          const confirmationIso = new Date(nowMs + 1).toISOString();
          const confirmationMessage: Record<string, unknown> | null =
            !isTouchUp && confirmationEnabled && resolvedConfirmationText.length > 0
              ? {
                  id: confirmationMsgId,
                  senderId: artistId,
                  senderName: artistName,
                  text: resolvedConfirmationText,
                  timestamp: confirmationIso,
                  isFromArtist: true,
                  type: 'text',
                }
              : null;

          const baseThreadPayload: Record<string, unknown> = {
            id: threadId,
            artistId,
            clientId,
            clientName,
            artistName,
            ...(existingBooking.clientAvatar
              ? { clientAvatar: existingBooking.clientAvatar }
              : {}),
            ...(existingBooking.artistAvatar
              ? { artistAvatar: existingBooking.artistAvatar }
              : {}),
            studioName: String(existingBooking.studioName || 'Studio'),
            flashTitleContext: flashTitle,
            participants: [clientId, artistId],
            depositConfirmed: true,
            status: 'active',
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
          };

          const existingCanonicalData = (
            canonicalThreadSnap.exists ? canonicalThreadSnap.data() : {}
          ) as Record<string, unknown>;
          const existingCanonicalMessages = Array.isArray(
            existingCanonicalData.messages
          )
            ? existingCanonicalData.messages
            : [];
          const receiptAlreadyInThread = existingCanonicalMessages.some(
            (m) =>
              m &&
              typeof m === 'object' &&
              String((m as Record<string, unknown>).id || '').trim() ===
                receiptMsgId
          );
          const confirmationAlreadyInThread =
            confirmationMessage !== null &&
            existingCanonicalMessages.some(
              (m) =>
                m &&
                typeof m === 'object' &&
                String((m as Record<string, unknown>).id || '').trim() ===
                  confirmationMsgId
            );

          const messagesToAppend: Record<string, unknown>[] = [];
          if (!receiptAlreadyInThread) {
            messagesToAppend.push(receiptMessage);
          }
          if (confirmationMessage && !confirmationAlreadyInThread) {
            messagesToAppend.push(confirmationMessage);
          }

          const latestAppendedMessage =
            messagesToAppend.length > 0
              ? messagesToAppend[messagesToAppend.length - 1]
              : null;
          const latestMessageText = latestAppendedMessage
            ? String(latestAppendedMessage.text || receiptText)
            : receiptText;
          const latestMessageTime = latestAppendedMessage
            ? String(latestAppendedMessage.timestamp || nowIso)
            : nowIso;
          const hasNewConfirmation =
            confirmationMessage !== null && !confirmationAlreadyInThread;

          if (!canonicalThreadSnap.exists) {
            tx.set(
              threadRef,
              {
                ...baseThreadPayload,
                bookingId,
                createdAt: nowIso,
                lastMessage: latestMessageText,
                lastMessageTime: latestMessageTime,
                unreadCount: hasNewConfirmation ? 1 : 0,
                clientUnreadCount: hasNewConfirmation ? 1 : 0,
                artistUnreadCount: 1,
                clientLastReadAt: nowIso,
                messages: messagesToAppend,
              },
              { merge: true }
            );
          } else if (messagesToAppend.length > 0) {
            tx.set(
              threadRef,
              {
                ...baseThreadPayload,
                lastMessage: latestMessageText,
                lastMessageTime: latestMessageTime,
                unreadCount: hasNewConfirmation
                  ? admin.firestore.FieldValue.increment(1)
                  : 0,
                clientUnreadCount: hasNewConfirmation
                  ? admin.firestore.FieldValue.increment(1)
                  : 0,
                clientLastReadAt: nowIso,
                artistUnreadCount: !receiptAlreadyInThread
                  ? admin.firestore.FieldValue.increment(1)
                  : existingCanonicalData.artistUnreadCount ?? 0,
                messages: admin.firestore.FieldValue.arrayUnion(...messagesToAppend),
              },
              { merge: true }
            );
          } else {
            tx.set(threadRef, baseThreadPayload, { merge: true });
          }

          if (!receiptAlreadyInThread) {
            tx.set(
              threadRef.collection('messages').doc(receiptMsgId),
              receiptMessage,
              { merge: true }
            );
          }
          if (confirmationMessage && !confirmationAlreadyInThread) {
            tx.set(
              threadRef.collection('messages').doc(confirmationMsgId),
              confirmationMessage,
              { merge: true }
            );
          }

          // Release ONLY this booking's checkout lock entries now that slot is permanently booked.
          applyLockReleaseWritesInTx({
            tx,
            nowMs,
            nowTs,
            bookingId,
            dayLockRef,
            dayLockSnap,
            legacySlotLockRef,
            legacySlotLockSnap,
            flashLockRef,
            flashLockSnap,
          });

          const artistNotifId = `notif_deposit_artist_${bookingId}`;
          tx.set(
            db.collection('notifications').doc(artistNotifId),
            {
              id: artistNotifId,
              senderId: clientId,
              recipientId: artistId,
              category: 'booking_confirmed',
              type: 'booking_confirmed',
              title: 'New Booking Deposit Secured',
              body: `${clientName} paid a $${depositDisplay} deposit for "${flashTitle}" (held in escrow until check-in).`,
              message: `${clientName} paid a $${depositDisplay} deposit for "${flashTitle}".`,
              appointmentId: `cal_${bookingId}`,
              threadId,
              createdAt: nowIso,
            },
            { merge: true }
          );

          const clientNotifId = `notif_deposit_client_${bookingId}`;
          tx.set(
            db.collection('notifications').doc(clientNotifId),
            {
              id: clientNotifId,
              senderId: artistId,
              recipientId: clientId,
              category: 'booking_confirmed',
              type: 'booking_confirmed',
              title: 'Booking Confirmed!',
              body: `Your $${depositDisplay} deposit for "${flashTitle}" is safely held in escrow. Direct chat with ${artistName} is now unlocked.`,
              message: `Your $${depositDisplay} deposit for "${flashTitle}" is confirmed.`,
              appointmentId: `cal_${bookingId}`,
              threadId,
              createdAt: nowIso,
            },
            { merge: true }
          );

          tx.set(eventRef, {
            eventId: event.id,
            type: event.type,
            bookingId,
            status: 'processed',
            outcome: 'confirmed',
            created: event.created,
            processedAt: nowTs,
          });

          return { outcome: 'confirmed' as const };
        });
        } catch (txErr: unknown) {
          console.error(
            '[stripeConnectWebhook] payment_intent.succeeded Transaction 1 failed',
            JSON.stringify({
              eventId: event.id,
              paymentIntentId: paymentIntent.id,
              bookingId,
              error: txErr instanceof Error ? txErr.message : String(txErr),
            })
          );
          throw txErr;
        }

        if (txResult.outcome === 'duplicate') {
          res.status(200).json({ received: true, duplicate: true });
          return;
        }

        if (txResult.outcome === 'overbooked_refund') {
          const stripe = getStripeClient();
          let overbookRefundId = '';
          try {
            const refund = await stripe.refunds.create(
              {
                payment_intent: paymentIntent.id,
                reason: 'duplicate',
              },
              { idempotencyKey: `overbook_refund_${bookingId}` }
            );
            overbookRefundId = refund.id;
          } catch (refundErr: unknown) {
            const errCode =
              refundErr && typeof refundErr === 'object' && 'code' in refundErr
                ? String((refundErr as { code?: unknown }).code || '')
                : '';
            if (errCode !== 'charge_already_refunded') {
              console.error(
                '[stripeConnectWebhook] Overbook refund creation failed',
                JSON.stringify({
                  eventId: event.id,
                  paymentIntentId: paymentIntent.id,
                  bookingId,
                  error:
                    refundErr instanceof Error
                      ? refundErr.message
                      : String(refundErr),
                })
              );
              throw refundErr;
            }
          }

          try {
            await db.runTransaction(async (tx) => {
              const nowTs = admin.firestore.FieldValue.serverTimestamp();
              const bSnap = await tx.get(bookingRef);
              const bData = (bSnap.exists ? bSnap.data() : {}) as Record<
                string,
                unknown
              >;
              const shouldRestore =
                (bData.promoReserved === true || txResult.promoReserved) &&
                bData.promoRestored !== true;
              const uSnap = shouldRestore ? await tx.get(userRef) : null;

              tx.set(
                bookingRef,
                {
                  status: 'refunded',
                  escrowStatus: 'refunded',
                  ...(overbookRefundId ? { stripeRefundId: overbookRefundId } : {}),
                  ...(shouldRestore ? { promoRestored: true } : {}),
                  updatedAt: nowTs,
                },
                { merge: true }
              );

              if (uSnap) {
                const uData = (uSnap.exists ? uSnap.data() : {}) as Record<
                  string,
                  unknown
                >;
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

              tx.set(
                eventRef,
                {
                  eventId: event.id,
                  type: event.type,
                  bookingId,
                  status: 'processed',
                  outcome: 'overbooked_refund',
                  ...(overbookRefundId ? { stripeRefundId: overbookRefundId } : {}),
                  created: event.created,
                  processedAt: nowTs,
                },
                { merge: true }
              );
            });
          } catch (tx2Err: unknown) {
            console.error(
              '[stripeConnectWebhook] SPLIT_BRAIN_OVERBOOK_FINALIZE_FAILED: Stripe refund succeeded but Firestore update failed',
              JSON.stringify({
                eventId: event.id,
                paymentIntentId: paymentIntent.id,
                bookingId,
                refundId: overbookRefundId,
                error: tx2Err instanceof Error ? tx2Err.message : String(tx2Err),
              })
            );
            throw tx2Err;
          }
        }
      } else {
        console.error(
          '[stripeConnectWebhook] SPLIT_BRAIN_MISSING_METADATA: Paid PaymentIntent missing booking_id/client_id/artist_id',
          JSON.stringify({
            eventId: event.id,
            paymentIntentId: paymentIntent.id,
            amount: paymentIntent.amount,
            amountReceived: paymentIntent.amount_received,
            metadata,
          })
        );
        try {
          await db
            .collection('payment_reconciliation_queue')
            .doc(paymentIntent.id || event.id)
            .set(
              {
                eventId: event.id,
                paymentIntentId: paymentIntent.id,
                amount: paymentIntent.amount,
                amountReceived: paymentIntent.amount_received,
                reason: 'missing_metadata',
                metadata,
                createdAt: admin.firestore.FieldValue.serverTimestamp(),
              },
              { merge: true }
            );
        } catch (_) {}
      }
    } else if (event.type === 'charge.refunded') {
      const charge = event.data.object as Stripe.Charge;
      const metadata = charge.metadata || {};
      const paymentIntentId =
        typeof charge.payment_intent === 'string'
          ? charge.payment_intent.trim()
          : (charge.payment_intent?.id || '').trim();
      let bookingId = String(metadata.booking_id || '').trim();

      if (!bookingId && paymentIntentId) {
        const bookingQuerySnap = await db
          .collection('bookings')
          .where('stripePaymentIntentId', '==', paymentIntentId)
          .get();
        if (!bookingQuerySnap.empty) {
          bookingId = bookingQuerySnap.docs[0].id;
        }
      }

      const isFullRefund =
        charge.refunded === true ||
        (typeof charge.amount === 'number' &&
          charge.amount > 0 &&
          typeof charge.amount_refunded === 'number' &&
          charge.amount_refunded >= charge.amount);

      const refundTxResult = await db.runTransaction(async (tx) => {
        const eventSnap = await tx.get(eventRef);
        if (eventSnap.exists && eventSnap.data()?.status === 'processed') {
          return { duplicate: true as const };
        }

        const nowMs = Date.now();
        const nowTs = admin.firestore.Timestamp.fromMillis(nowMs);
        const nowIso = new Date(nowMs).toISOString();

        if (bookingId && isFullRefund) {
          const bookingRef = db.collection('bookings').doc(bookingId);
          const appointmentRef = db
            .collection('appointments')
            .doc(`cal_${bookingId}`);
          const bookingSnap = await tx.get(bookingRef);
          const aptSnap = await tx.get(appointmentRef);

          const existingBooking = (
            bookingSnap.exists ? bookingSnap.data() : {}
          ) as Record<string, unknown>;
          const clientId = String(
            existingBooking.clientId || metadata.client_id || ''
          ).trim();
          const artistId = String(
            existingBooking.artistId || metadata.artist_id || ''
          ).trim();
          const dateKey =
            extractDateKey(existingBooking.selectedDateKey) ||
            extractDateKey(existingBooking.selectedDate) ||
            extractDateKey(metadata.selected_date);

          const rawDayOrSlotLockId = String(
            existingBooking.dayLockId ||
              existingBooking.slotLockId ||
              metadata.day_lock_id ||
              metadata.slot_lock_id ||
              ''
          ).trim();
          const dayLockId = rawDayOrSlotLockId.startsWith('day_')
            ? rawDayOrSlotLockId
            : dateKey && artistId
              ? buildDayLockId(artistId, dateKey)
              : '';
          const legacySlotLockId = rawDayOrSlotLockId.startsWith('slot_')
            ? rawDayOrSlotLockId
            : '';
          const flashLockId = String(
            existingBooking.flashLockId || metadata.flash_lock_id || ''
          ).trim();

          const dayLockRef = dayLockId
            ? db.collection(CHECKOUT_LOCKS_COLLECTION).doc(dayLockId)
            : null;
          const legacySlotLockRef = legacySlotLockId
            ? db.collection(CHECKOUT_LOCKS_COLLECTION).doc(legacySlotLockId)
            : null;
          const flashLockRef = flashLockId
            ? db.collection(CHECKOUT_LOCKS_COLLECTION).doc(flashLockId)
            : null;
          const scheduleRef = artistId
            ? db.collection('artist_schedules').doc(artistId)
            : null;
          const shouldRestorePromo =
            existingBooking.promoReserved === true &&
            existingBooking.promoRestored !== true &&
            clientId.length > 0;
          const userRef = shouldRestorePromo
            ? db.collection('users').doc(clientId)
            : null;

          const [
            dayLockSnap,
            legacySlotLockSnap,
            flashLockSnap,
            schedSnap,
            userSnap,
          ] = await Promise.all([
            dayLockRef ? tx.get(dayLockRef) : Promise.resolve(null),
            legacySlotLockRef ? tx.get(legacySlotLockRef) : Promise.resolve(null),
            flashLockRef ? tx.get(flashLockRef) : Promise.resolve(null),
            scheduleRef ? tx.get(scheduleRef) : Promise.resolve(null),
            userRef ? tx.get(userRef) : Promise.resolve(null),
          ]);

          tx.set(
            bookingRef,
            {
              id: bookingId,
              bookingId,
              ...(clientId ? { clientId } : {}),
              ...(artistId ? { artistId } : {}),
              status: 'refunded',
              escrowStatus: 'refunded',
              ...(paymentIntentId
                ? {
                    paymentIntentId,
                    stripePaymentIntentId: paymentIntentId,
                  }
                : {}),
              ...(charge.id ? { chargeId: charge.id } : {}),
              ...(shouldRestorePromo ? { promoRestored: true } : {}),
              updatedAt: nowTs,
            },
            { merge: true }
          );

          if (aptSnap.exists) {
            tx.set(
              appointmentRef,
              {
                status: 'cancelled',
                escrowStatus: 'refunded',
                updatedAt: nowIso,
              },
              { merge: true }
            );
          }

          if (schedSnap && schedSnap.exists && dateKey) {
            const schedData = (schedSnap.data() || {}) as Record<string, unknown>;
            const existingSlots = Array.isArray(schedData.bookedSlots)
              ? schedData.bookedSlots
              : [];
            const bookingStart =
              typeof existingBooking.startMinutes === 'number'
                ? Math.floor(existingBooking.startMinutes)
                : parseTimeLabelToMinutes(
                    existingBooking.selectedTimeSlot || metadata.selected_time_slot
                  );
            if (bookingStart !== null && existingSlots.length > 0) {
              const filteredSlots = existingSlots.filter((slot) => {
                if (!slot || typeof slot !== 'object') return true;
                const rec = slot as Record<string, unknown>;
                const recDate = extractDateKey(rec.date ?? rec.dateKey);
                const recStart =
                  typeof rec.startMinutes === 'number'
                    ? Math.floor(rec.startMinutes)
                    : parseTimeLabelToMinutes(rec.time ?? rec.timeSlot);
                return !(recDate === dateKey && recStart === bookingStart);
              });
              if (filteredSlots.length !== existingSlots.length && scheduleRef) {
                tx.set(
                  scheduleRef,
                  {
                    bookedSlots: filteredSlots,
                    updatedAt: nowIso,
                  },
                  { merge: true }
                );
              }
            }
          }

          applyLockReleaseWritesInTx({
            tx,
            nowMs,
            nowTs,
            bookingId,
            dayLockRef,
            dayLockSnap,
            legacySlotLockRef,
            legacySlotLockSnap,
            flashLockRef,
            flashLockSnap,
          });

          if (userRef && userSnap && shouldRestorePromo) {
            const uData = (userSnap.exists ? userSnap.data() : {}) as Record<
              string,
              unknown
            >;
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
        }

        tx.set(eventRef, {
          eventId: event.id,
          type: event.type,
          bookingId,
          status: 'processed',
          outcome: isFullRefund ? 'charge_refunded' : 'partial_refund_ignored',
          created: event.created,
          processedAt: nowTs,
        });

        return { duplicate: false as const };
      });

      if (refundTxResult.duplicate) {
        res.status(200).json({ received: true, duplicate: true });
        return;
      }
    } else if (
      event.type === 'payment_intent.payment_failed' ||
      event.type === 'payment_intent.canceled'
    ) {
      const paymentIntent = event.data.object as Stripe.PaymentIntent;
      const metadata = paymentIntent.metadata || {};
      const bookingId = (metadata.booking_id || '').trim();
      const artistId = (metadata.artist_id || '').trim();
      const metadataDateKey = extractDateKey(metadata.selected_date);
      const rawDayOrSlotLockId = (
        metadata.day_lock_id ||
        metadata.slot_lock_id ||
        ''
      ).trim();
      const dayLockId = rawDayOrSlotLockId.startsWith('day_')
        ? rawDayOrSlotLockId
        : metadataDateKey && artistId
          ? buildDayLockId(artistId, metadataDateKey)
          : '';
      const legacySlotLockId = rawDayOrSlotLockId.startsWith('slot_')
        ? rawDayOrSlotLockId
        : '';
      const flashLockId = (metadata.flash_lock_id || '').trim();
      const markStatus =
        event.type === 'payment_intent.canceled' ? 'canceled' : 'payment_failed';

      const claimOutcome = await db.runTransaction(async (tx) => {
        const existingEventSnap = await tx.get(eventRef);
        const existingStatus = String(
          existingEventSnap.data()?.status || ''
        ).trim();
        if (
          existingEventSnap.exists &&
          (existingStatus === 'processed' || existingStatus === 'processing')
        ) {
          return 'duplicate' as const;
        }
        tx.set(eventRef, {
          eventId: event.id,
          type: event.type,
          bookingId,
          status: 'processing',
          outcome: markStatus,
          created: event.created,
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        });
        return 'claimed' as const;
      });

      if (claimOutcome === 'duplicate') {
        res.status(200).json({ received: true, duplicate: true });
        return;
      }

      try {
        if (bookingId || dayLockId || legacySlotLockId || flashLockId) {
          await cleanupCheckoutLocks({
            dayLockId: dayLockId || undefined,
            slotLockId: legacySlotLockId || undefined,
            flashLockId: flashLockId || undefined,
            bookingId: bookingId || undefined,
            markStatus,
          });
        }

        await eventRef.set(
          {
            eventId: event.id,
            type: event.type,
            bookingId,
            status: 'processed',
            outcome: markStatus,
            created: event.created,
            processedAt: admin.firestore.FieldValue.serverTimestamp(),
          },
          { merge: true }
        );
      } catch (cleanupErr: unknown) {
        await eventRef
          .set(
            {
              status: 'failed',
              updatedAt: admin.firestore.FieldValue.serverTimestamp(),
            },
            { merge: true }
          )
          .catch(() => undefined);
        throw cleanupErr;
      }
    }

    res.status(200).json({ received: true });
  }
);

export interface AbandonedCheckoutCleanupSummary {
  scanned: number;
  expiredCount: number;
  skippedActive: number;
  skippedAlreadyPaid: number;
  errors: number;
}

/**
 * Sweeps unpaid `pending_payment` bookings whose 10-minute checkout lock + grace window
 * has elapsed (for example, when a user force-closed the app before finishing payment).
 *
 * Cancels the abandoned Stripe PaymentIntent (unless Stripe reports it already succeeded
 * or is actively processing), marks the booking `expired`, clears any lingering lock
 * entries, and atomically restores any reserved free-booking promo credit.
 */
export async function executeCleanupAbandonedCheckouts(options?: {
  nowMs?: number;
  graceMs?: number;
  stripeClient?: Stripe;
}): Promise<AbandonedCheckoutCleanupSummary> {
  const nowMs = options?.nowMs ?? Date.now();
  const graceMs = options?.graceMs ?? ABANDONED_CHECKOUT_GRACE_MS;

  const snap = await db
    .collection('bookings')
    .where('status', '==', 'pending_payment')
    .get();

  const summary: AbandonedCheckoutCleanupSummary = {
    scanned: snap.docs.length,
    expiredCount: 0,
    skippedActive: 0,
    skippedAlreadyPaid: 0,
    errors: 0,
  };

  if (snap.empty) {
    return summary;
  }

  let stripe: Stripe | null = options?.stripeClient ?? null;
  const resolveStripe = (): Stripe => {
    if (!stripe) {
      stripe = getStripeClient();
    }
    return stripe;
  };

  for (const doc of snap.docs) {
    const bookingId = doc.id;
    const data = (doc.data() || {}) as Record<string, unknown>;

    const explicitLockExpMs = readTimestampMillis(data.lockExpiresAt);
    const createdAtMs = readTimestampMillis(data.createdAt);
    const effectiveLockExpMs =
      explicitLockExpMs > 0
        ? explicitLockExpMs
        : createdAtMs > 0
          ? createdAtMs + CHECKOUT_LOCK_TTL_MS
          : 0;

    if (effectiveLockExpMs === 0 || effectiveLockExpMs + graceMs > nowMs) {
      summary.skippedActive += 1;
      continue;
    }

    const paymentIntentId = String(
      data.stripePaymentIntentId || data.paymentIntentId || ''
    ).trim();

    if (paymentIntentId.startsWith('pi_')) {
      try {
        await resolveStripe().paymentIntents.cancel(paymentIntentId, {
          cancellation_reason: 'abandoned',
        });
      } catch (cancelErr: unknown) {
        const errCode =
          cancelErr && typeof cancelErr === 'object' && 'code' in cancelErr
            ? String((cancelErr as { code?: unknown }).code || '')
            : '';

        if (errCode === 'resource_missing') {
          // Already absent on Stripe; safe to clean up locally.
        } else if (errCode === 'payment_intent_unexpected_state') {
          try {
            const existingPi =
              await resolveStripe().paymentIntents.retrieve(paymentIntentId);
            const piStatus = String(existingPi.status || '').trim().toLowerCase();
            if (piStatus === 'succeeded' || piStatus === 'processing') {
              summary.skippedAlreadyPaid += 1;
              continue;
            }
            if (piStatus !== 'canceled') {
              summary.errors += 1;
              continue;
            }
          } catch (retrieveErr: unknown) {
            console.error(
              '[cleanupAbandonedCheckouts] Failed to verify PaymentIntent state',
              JSON.stringify({
                bookingId,
                paymentIntentId,
                error:
                  retrieveErr instanceof Error
                    ? retrieveErr.message
                    : String(retrieveErr),
              })
            );
            summary.errors += 1;
            continue;
          }
        } else {
          console.error(
            '[cleanupAbandonedCheckouts] Failed to cancel abandoned PaymentIntent',
            JSON.stringify({
              bookingId,
              paymentIntentId,
              error:
                cancelErr instanceof Error
                  ? cancelErr.message
                  : String(cancelErr),
            })
          );
          summary.errors += 1;
          continue;
        }
      }
    }

    const rawDayOrSlotLockId = String(
      data.dayLockId || data.slotLockId || ''
    ).trim();
    const dayLockId = rawDayOrSlotLockId.startsWith('day_')
      ? rawDayOrSlotLockId
      : undefined;
    const slotLockId = rawDayOrSlotLockId.startsWith('slot_')
      ? rawDayOrSlotLockId
      : undefined;
    const flashLockId =
      typeof data.flashLockId === 'string' && data.flashLockId.trim().length > 0
        ? data.flashLockId.trim()
        : undefined;

    try {
      const expired = await cleanupCheckoutLocks({
        dayLockId,
        slotLockId,
        flashLockId,
        bookingId,
        markStatus: 'expired',
      });
      if (expired) {
        summary.expiredCount += 1;
      } else {
        summary.skippedAlreadyPaid += 1;
      }
    } catch (cleanupErr: unknown) {
      console.error(
        '[cleanupAbandonedCheckouts] Failed to clean up Firestore booking locks',
        JSON.stringify({
          bookingId,
          error:
            cleanupErr instanceof Error
              ? cleanupErr.message
              : String(cleanupErr),
        })
      );
      summary.errors += 1;
    }
  }

  return summary;
}

/**
 * Scheduled Cloud Function: Abandoned Unpaid Checkout Cleanup
 *
 * Runs every 15 minutes to cancel expired `pending_payment` Stripe PaymentIntents,
 * release stale checkout locks, and restore reserved free-booking promo credits.
 */
export const cleanupAbandonedCheckouts = onSchedule(
  {
    schedule: 'every 15 minutes',
    secrets: [stripeSecretKey],
  },
  async () => {
    const summary = await executeCleanupAbandonedCheckouts();
    if (summary.expiredCount > 0 || summary.errors > 0) {
      console.log('[cleanupAbandonedCheckouts]', JSON.stringify(summary));
    }
  }
);
