import * as crypto from 'crypto';
import { onCall, HttpsError } from 'firebase-functions/v2/https';
import { onSchedule } from 'firebase-functions/v2/scheduler';
import { admin, db } from './firebase';
import { assertAgeVerifiedUser } from './onboarding';

const RECOVERY_OTP_COLLECTION = 'auth_recovery_otps';
const RECOVERY_OTP_TTL_MS = 10 * 60 * 1000; // 10-minute TTL
const MAX_RECOVERY_OTP_ATTEMPTS = 5;
const EMAIL_PATTERN = /^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$/;

interface NormalizedRecoveryIdentifier {
  normalized: string;
  channel: 'email' | 'phone';
  identifierId: string;
}

const normalizeRecoveryIdentifier = (rawInput: unknown): NormalizedRecoveryIdentifier => {
  if (typeof rawInput !== 'string') {
    throw new HttpsError(
      'invalid-argument',
      'A valid recovery email or phone number is required.'
    );
  }

  const trimmed = rawInput.trim();
  if (trimmed.length === 0 || trimmed.length > 320) {
    throw new HttpsError(
      'invalid-argument',
      'A valid recovery email or phone number is required.'
    );
  }

  if (trimmed.includes('@')) {
    const email = trimmed.toLowerCase();
    if (!EMAIL_PATTERN.test(email)) {
      throw new HttpsError('invalid-argument', 'Please enter a valid email address.');
    }
    const identifierId = crypto.createHash('sha256').update(email).digest('hex');
    return { normalized: email, channel: 'email', identifierId };
  }

  const digitsOnly = trimmed.replace(/\D/g, '');
  if (digitsOnly.length < 10 || digitsOnly.length > 15) {
    throw new HttpsError('invalid-argument', 'Please enter a valid phone number.');
  }

  let e164Phone: string;
  if (trimmed.startsWith('+')) {
    e164Phone = `+${digitsOnly}`;
  } else if (digitsOnly.length === 11 && digitsOnly.startsWith('1')) {
    e164Phone = `+${digitsOnly}`;
  } else {
    e164Phone = `+1${digitsOnly}`;
  }

  const identifierId = crypto.createHash('sha256').update(e164Phone).digest('hex');
  return { normalized: e164Phone, channel: 'phone', identifierId };
};

const hashOtpCode = (code: string, salt: string): string => {
  return crypto.createHash('sha256').update(`${salt}:${code}`).digest('hex');
};

const verifyOtpCodeHash = (
  submittedCode: string,
  salt: string,
  expectedHashHex: string
): boolean => {
  if (!salt || !expectedHashHex) {
    return false;
  }
  const candidateHex = hashOtpCode(submittedCode, salt);
  const candidateBuf = Buffer.from(candidateHex, 'hex');
  const expectedBuf = Buffer.from(expectedHashHex, 'hex');
  if (candidateBuf.length === 0 || candidateBuf.length !== expectedBuf.length) {
    return false;
  }
  return crypto.timingSafeEqual(candidateBuf, expectedBuf);
};

/**
 * Admin Role Management Callable Function
 *
 * Allows a platform administrator (`request.auth.token.admin === true`) to manually
 * assign or revoke the `'artist'` or `'client'` role claim.
 */
export const setArtistRoleClaim = onCall(async (request) => {
  if (!request.auth || request.auth.token.admin !== true) {
    throw new HttpsError(
      'permission-denied',
      'Only platform administrators can assign or revoke role claims.'
    );
  }

  const { targetUid, role } = (request.data || {}) as {
    targetUid?: string;
    role?: 'artist' | 'client';
  };

  if (!targetUid || (role !== 'artist' && role !== 'client')) {
    throw new HttpsError(
      'invalid-argument',
      'A valid targetUid and role ("artist" | "client") are required.'
    );
  }

  if (role === 'artist') {
    await assertAgeVerifiedUser(targetUid, 'granting the artist role');
  }

  const targetRecord = await admin.auth().getUser(targetUid);
  const existingClaims = (targetRecord.customClaims || {}) as Record<
    string,
    unknown
  >;
  await admin.auth().setCustomUserClaims(targetUid, {
    ...existingClaims,
    role,
  });
  await db.collection('users').doc(targetUid).set(
    {
      role,
      claimsUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
    },
    { merge: true }
  );

  return { success: true, uid: targetUid, role };
});

/**
 * Callable Cloud Function: Request Account Recovery OTP
 *
 * Accepts a user's recovery identifier (email or phone), generates a
 * cryptographically secure 6-digit OTP, and stores only its salted SHA-256 hash
 * in `auth_recovery_otps/{identifierId}` (Admin SDK only) with a 10-minute TTL
 * and `attempts: 0`. Never returns the plaintext OTP in production responses.
 */
export const requestRecoveryOtp = onCall(async (request) => {
  const data = (request.data || {}) as {
    identifier?: unknown;
    email?: unknown;
    phoneNumber?: unknown;
  };

  const rawIdentifier = data.identifier ?? data.email ?? data.phoneNumber;
  const { normalized, channel, identifierId } = normalizeRecoveryIdentifier(rawIdentifier);

  const otpCode = crypto.randomInt(100000, 1000000).toString();
  const salt = crypto.randomBytes(16).toString('hex');
  const codeHash = hashOtpCode(otpCode, salt);

  const docRef = db.collection(RECOVERY_OTP_COLLECTION).doc(identifierId);

  const txOutcome = await db.runTransaction<{ rateLimited: boolean }>(async (transaction) => {
    const existingSnap = await transaction.get(docRef);
    const nowMs = Date.now();
    let activeWindowRequests = 0;

    if (existingSnap.exists) {
      const existingData = existingSnap.data() || {};
      const existingExpiresMs =
        existingData.expiresAt instanceof admin.firestore.Timestamp
          ? existingData.expiresAt.toMillis()
          : 0;
      const existingAttempts =
        typeof existingData.attempts === 'number' ? existingData.attempts : 0;

      if (nowMs < existingExpiresMs) {
        activeWindowRequests =
          typeof existingData.requestCount === 'number' ? existingData.requestCount : 0;
        if (
          existingAttempts >= MAX_RECOVERY_OTP_ATTEMPTS ||
          activeWindowRequests >= MAX_RECOVERY_OTP_ATTEMPTS
        ) {
          return { rateLimited: true };
        }
      }
    }

    const createdAt = admin.firestore.Timestamp.fromMillis(nowMs);
    const expiresAt = admin.firestore.Timestamp.fromMillis(nowMs + RECOVERY_OTP_TTL_MS);

    transaction.set(docRef, {
      identifier: normalized,
      channel,
      codeHash,
      salt,
      createdAt,
      expiresAt,
      attempts: 0,
      requestCount: activeWindowRequests + 1,
    });

    return { rateLimited: false };
  });

  if (txOutcome.rateLimited) {
    throw new HttpsError(
      'resource-exhausted',
      'Too many OTP requests or failed attempts. Please wait before trying again.'
    );
  }

  // Note: Plaintext `otpCode` is intentionally omitted from the callable response
  // so it can never leak to unverified clients in production mode.
  return {
    success: true,
    channel,
    expiresInSeconds: RECOVERY_OTP_TTL_MS / 1000,
  };
});

/**
 * Callable Cloud Function: Verify Account Recovery OTP
 *
 * Inside an Admin SDK Firestore transaction on `auth_recovery_otps/{identifierId}`,
 * verifies that the challenge exists, is unexpired (`now < expiresAt`), and has
 * `attempts < 5`. Increments `attempts` on mismatch (persisting before throwing
 * `HttpsError`), or deletes/consumes the document immediately on match to prevent replay.
 */
export const verifyRecoveryOtp = onCall(async (request) => {
  const data = (request.data || {}) as {
    identifier?: unknown;
    email?: unknown;
    phoneNumber?: unknown;
    code?: unknown;
  };

  const rawIdentifier = data.identifier ?? data.email ?? data.phoneNumber;
  const { identifierId } = normalizeRecoveryIdentifier(rawIdentifier);

  const submittedCode = typeof data.code === 'string' ? data.code.trim() : '';
  if (!/^\d{6}$/.test(submittedCode)) {
    throw new HttpsError(
      'invalid-argument',
      'The verification code entered is invalid.',
      { code: 'invalid-verification-code' }
    );
  }

  type VerifyOtpTxOutcome =
    | { status: 'verified' }
    | { status: 'not_found' }
    | { status: 'expired' }
    | { status: 'locked_out' }
    | { status: 'invalid_code'; attempts: number };

  const docRef = db.collection(RECOVERY_OTP_COLLECTION).doc(identifierId);

  const outcome = await db.runTransaction<VerifyOtpTxOutcome>(async (transaction) => {
    const snap = await transaction.get(docRef);
    if (!snap.exists) {
      return { status: 'not_found' };
    }

    const challengeData = snap.data() || {};
    const nowMs = Date.now();
    const expiresAtMs =
      challengeData.expiresAt instanceof admin.firestore.Timestamp
        ? challengeData.expiresAt.toMillis()
        : 0;
    const attempts =
      typeof challengeData.attempts === 'number' ? challengeData.attempts : 0;

    if (attempts >= MAX_RECOVERY_OTP_ATTEMPTS) {
      return { status: 'locked_out' };
    }

    if (!(nowMs < expiresAtMs)) {
      transaction.delete(docRef);
      return { status: 'expired' };
    }

    const storedHash =
      typeof challengeData.codeHash === 'string' ? challengeData.codeHash : '';
    const storedSalt =
      typeof challengeData.salt === 'string' ? challengeData.salt : '';

    if (!verifyOtpCodeHash(submittedCode, storedSalt, storedHash)) {
      const nextAttempts = attempts + 1;
      transaction.update(docRef, {
        attempts: nextAttempts,
        lastAttemptAt: admin.firestore.Timestamp.fromMillis(nowMs),
      });
      if (nextAttempts >= MAX_RECOVERY_OTP_ATTEMPTS) {
        return { status: 'locked_out' };
      }
      return { status: 'invalid_code', attempts: nextAttempts };
    }

    // Valid OTP: immediately consume/delete document so it cannot be replayed
    transaction.delete(docRef);
    return { status: 'verified' };
  });

  switch (outcome.status) {
    case 'verified':
      return { success: true, verified: true };
    case 'not_found':
      throw new HttpsError(
        'not-found',
        'No active verification code found. Please request a new code.',
        { code: 'session-expired' }
      );
    case 'expired':
      throw new HttpsError(
        'deadline-exceeded',
        'The verification code has expired. Please request a new code.',
        { code: 'session-expired' }
      );
    case 'locked_out':
      throw new HttpsError(
        'resource-exhausted',
        'Too many failed verification attempts. Please try again later.',
        { code: 'too-many-requests' }
      );
    case 'invalid_code':
      throw new HttpsError(
        'permission-denied',
        'The verification code entered is invalid.',
        { code: 'invalid-verification-code', attempts: outcome.attempts }
      );
  }
});

export const DELETE_ACCOUNT_MAX_AUTH_AGE_SECONDS = 5 * 60; // 5 minutes

export const buildUserStorageCleanupTargets = (uid: string) => ({
  filePaths: [
    `user_profiles/${uid}.jpg`,
    `user_profiles/${uid}.png`,
    `user_profiles/${uid}.jpeg`,
    `user_profiles/${uid}.webp`,
    `artist_profiles/${uid}.jpg`,
    `artist_profiles/${uid}.png`,
    `artist_profiles/${uid}.jpeg`,
    `artist_profiles/${uid}.webp`,
  ],
  prefixes: [
    `user_profiles/${uid}/`,
    `artist_profiles/${uid}/`,
    `artists/${uid}/flash/`,
    `artist_portfolios/${uid}/`,
  ],
});

interface StorageBucketLike {
  name?: string;
  file(path: string): {
    delete(options?: { ignoreNotFound?: boolean }): Promise<unknown>;
  };
  deleteFiles(options: { prefix: string; force?: boolean }): Promise<unknown>;
}

export const runStorageCleanupForBucket = async (
  uid: string,
  bucket: StorageBucketLike,
  logger: Pick<Console, 'warn'> = console
): Promise<{ failedTargets: string[] }> => {
  const { filePaths, prefixes } = buildUserStorageCleanupTargets(uid);
  const operations: Array<{ label: string; promise: Promise<unknown> }> = [
    ...filePaths.map((filePath) => ({
      label: `file:${filePath}`,
      promise: bucket.file(filePath).delete({ ignoreNotFound: true }),
    })),
    ...prefixes.map((prefix) => ({
      label: `prefix:${prefix}`,
      promise: bucket.deleteFiles({ prefix, force: true }),
    })),
  ];

  const results = await Promise.allSettled(
    operations.map((op) => op.promise)
  );
  const failedTargets: string[] = [];
  results.forEach((result, index) => {
    if (result.status === 'rejected') {
      const label = operations[index].label;
      failedTargets.push(label);
      logger.warn(
        `[deleteUserAccount] Storage cleanup failed for ${uid} (${label}):`,
        result.reason
      );
    }
  });
  return { failedTargets };
};

const cleanupUserStorageFiles = async (uid: string): Promise<void> => {
  try {
    const projectId =
      process.env.GCLOUD_PROJECT ||
      process.env.GCP_PROJECT ||
      'flash-ink-app';
    let bucket: StorageBucketLike;
    try {
      const defaultBucket = admin.storage().bucket();
      bucket = defaultBucket?.name
        ? defaultBucket
        : admin.storage().bucket(`${projectId}.firebasestorage.app`);
    } catch {
      bucket = admin.storage().bucket(`${projectId}.firebasestorage.app`);
    }

    await runStorageCleanupForBucket(uid, bucket);
  } catch (err) {
    console.warn(
      `[deleteUserAccount] Best-effort storage cleanup failed for ${uid}:`,
      err
    );
  }
};

export interface DeleteUserAccountAuthContext {
  uid: string;
  token?: {
    auth_time?: unknown;
    firebase?: {
      sign_in_provider?: unknown;
    };
  };
}

export interface DeleteUserAccountDeps {
  firestore: admin.firestore.Firestore;
  deleteAuthUser: (uid: string) => Promise<void>;
  cleanupStorage: (uid: string) => Promise<void>;
  nowSeconds?: () => number;
  maxAuthAgeSeconds?: number;
}

export const executeDeleteUserAccount = async (
  authContext: DeleteUserAccountAuthContext | undefined,
  deps: DeleteUserAccountDeps
): Promise<{ deleted: true; uid: string }> => {
  if (!authContext) {
    throw new HttpsError(
      'unauthenticated',
      'You must be signed in to delete your account.'
    );
  }

  const signInProvider = authContext.token?.firebase?.sign_in_provider;
  if (signInProvider === 'anonymous') {
    throw new HttpsError(
      'unauthenticated',
      'Guest sessions do not have a permanent account to delete.'
    );
  }

  const authTime = authContext.token?.auth_time;
  const maxAuthAgeSeconds =
    deps.maxAuthAgeSeconds ?? DELETE_ACCOUNT_MAX_AUTH_AGE_SECONDS;
  const nowSeconds = (deps.nowSeconds ?? (() => Math.floor(Date.now() / 1000)))();
  if (
    typeof authTime !== 'number' ||
    !Number.isFinite(authTime) ||
    nowSeconds - authTime > maxAuthAgeSeconds
  ) {
    throw new HttpsError(
      'unauthenticated',
      'This action requires recent authentication. Please verify your identity again before deleting your account.',
      { code: 'requires-recent-login' }
    );
  }

  const uid = authContext.uid;

  // Delete Firebase Auth record first so a transient Auth failure never wipes
  // Firestore documents (such as `free_bookings_remaining` or `ageBlocked`)
  // while leaving the user's login active.
  try {
    await deps.deleteAuthUser(uid);
  } catch (err: unknown) {
    const errorCode =
      err && typeof err === 'object' && 'code' in err
        ? String((err as { code?: unknown }).code || '')
        : '';
    if (errorCode !== 'auth/user-not-found') {
      throw err;
    }
  }

  const artistRef = deps.firestore.collection('artists').doc(uid);

  const [artistPrivateSnap, usernamesSnap, notificationsSnap] =
    await Promise.all([
      artistRef.collection('private').get(),
      deps.firestore.collection('usernames').where('uid', '==', uid).get(),
      deps.firestore
        .collection('notifications')
        .where('recipientId', '==', uid)
        .get(),
    ]);

  const refsToDelete = new Map<string, admin.firestore.DocumentReference>();
  const addRef = (ref: admin.firestore.DocumentReference) => {
    refsToDelete.set(ref.path, ref);
  };

  addRef(deps.firestore.collection('users').doc(uid));
  addRef(artistRef.collection('private').doc('settings'));
  addRef(artistRef.collection('private').doc('waitlist'));
  addRef(artistRef.collection('private').doc('financials'));
  for (const privateDoc of artistPrivateSnap.docs) {
    addRef(privateDoc.ref);
  }
  addRef(artistRef);
  addRef(deps.firestore.collection('artist_schedules').doc(uid));
  for (const usernameDoc of usernamesSnap.docs) {
    addRef(usernameDoc.ref);
  }
  for (const notificationDoc of notificationsSnap.docs) {
    addRef(notificationDoc.ref);
  }

  const allRefs = Array.from(refsToDelete.values());
  const chunkSize = 450;
  for (let i = 0; i < allRefs.length; i += chunkSize) {
    const batch = deps.firestore.batch();
    for (const ref of allRefs.slice(i, i + chunkSize)) {
      batch.delete(ref);
    }
    await batch.commit();
  }

  await deps.cleanupStorage(uid);

  return { deleted: true, uid };
};

/**
 * Callable Cloud Function: Delete User Account
 *
 * Server-authoritative account deletion that requires a recent login, deletes
 * the Firebase Auth user record first, removes user/artist/private/schedule/
 * username/notification documents in Firestore via Admin SDK, and then removes
 * the user's Storage files (profile photos & artist flash artwork).
 */
export const deleteUserAccount = onCall(async (request) => {
  return executeDeleteUserAccount(request.auth, {
    firestore: db,
    deleteAuthUser: (uid) => admin.auth().deleteUser(uid),
    cleanupStorage: cleanupUserStorageFiles,
  });
});

export const GUEST_SESSION_TTL_DAYS = 30;
export const GUEST_SESSION_TTL_MS =
  GUEST_SESSION_TTL_DAYS * 24 * 60 * 60 * 1000;
export const GUEST_CLEANUP_PAGE_SIZE = 200;
export const GUEST_CLEANUP_MAX_PAGES = 25;

export interface AuthUserMetadataLike {
  creationTime?: string | null;
  lastSignInTime?: string | null;
  lastRefreshTime?: string | null;
}

export interface AuthUserLookupResult {
  providerData?: Array<{ providerId?: string }>;
  metadata?: AuthUserMetadataLike;
}

export interface DeleteGuestSessionDeps {
  firestore: admin.firestore.Firestore;
  getAuthUser: (uid: string) => Promise<AuthUserLookupResult>;
  deleteAuthUser: (uid: string) => Promise<void>;
}

/**
 * Deletes an active anonymous guest session's Firebase Auth user and `/users/{uid}`
 * Firestore document.
 *
 * Defense-in-depth: verifies not only the caller's JWT `sign_in_provider` and
 * `/users/{uid}.isAnonymous`, but also queries Firebase Auth (`getAuthUser`) on
 * the server so a recently upgraded account whose client still holds a cached
 * `'anonymous'` ID token can never be deleted (and is healed instead).
 */
export const executeDeleteGuestSession = async (
  authContext: DeleteUserAccountAuthContext | undefined,
  deps: DeleteGuestSessionDeps
): Promise<{ deleted: true; uid: string }> => {
  if (!authContext) {
    throw new HttpsError(
      'unauthenticated',
      'You must be signed in to clean up a guest session.'
    );
  }

  const signInProvider = authContext.token?.firebase?.sign_in_provider;
  if (signInProvider !== 'anonymous') {
    throw new HttpsError(
      'permission-denied',
      'Only anonymous guest sessions can be cleaned up with this action.'
    );
  }

  const uid = authContext.uid;
  const userRef = deps.firestore.collection('users').doc(uid);
  const existingSnap = await userRef.get();
  if (existingSnap.exists && existingSnap.data()?.isAnonymous === false) {
    throw new HttpsError(
      'failed-precondition',
      'This account has already been upgraded to a permanent profile.'
    );
  }

  let authUserMissing = false;
  try {
    const authRecord = await deps.getAuthUser(uid);
    const providers = Array.isArray(authRecord?.providerData)
      ? authRecord.providerData
      : [];
    if (providers.length > 0) {
      if (existingSnap.exists) {
        try {
          await userRef.set(
            {
              isAnonymous: false,
              expiresAt: admin.firestore.FieldValue.delete(),
            },
            { merge: true }
          );
        } catch {
          // Best-effort doc heal before rejecting deletion.
        }
      }
      throw new HttpsError(
        'failed-precondition',
        'This account has already been upgraded to a permanent profile.'
      );
    }
  } catch (err: unknown) {
    if (err instanceof HttpsError) {
      throw err;
    }
    const errorCode =
      err && typeof err === 'object' && 'code' in err
        ? String((err as { code?: unknown }).code || '')
        : '';
    if (errorCode === 'auth/user-not-found') {
      authUserMissing = true;
    } else {
      throw err;
    }
  }

  if (!authUserMissing) {
    try {
      await deps.deleteAuthUser(uid);
    } catch (err: unknown) {
      const errorCode =
        err && typeof err === 'object' && 'code' in err
          ? String((err as { code?: unknown }).code || '')
          : '';
      if (errorCode !== 'auth/user-not-found') {
        throw err;
      }
    }
  }

  await userRef.delete();

  return { deleted: true, uid };
};

/**
 * Callable Cloud Function: Delete Guest Session
 *
 * Invoked when an anonymous guest signs out or switches into an existing
 * permanent account, erasing the temporary Auth user and `/users/{uid}` doc.
 */
export const deleteGuestSession = onCall(async (request) => {
  return executeDeleteGuestSession(request.auth, {
    firestore: db,
    getAuthUser: (uid) => admin.auth().getUser(uid),
    deleteAuthUser: (uid) => admin.auth().deleteUser(uid),
  });
});

const parseTimestampToMillis = (raw: unknown): number | null => {
  if (!raw) return null;
  if (
    typeof raw === 'object' &&
    raw !== null &&
    'toMillis' in raw &&
    typeof (raw as { toMillis?: unknown }).toMillis === 'function'
  ) {
    const ms = (raw as { toMillis: () => number }).toMillis();
    return Number.isFinite(ms) ? ms : null;
  }
  if (raw instanceof Date) {
    const ms = raw.getTime();
    return Number.isFinite(ms) ? ms : null;
  }
  if (typeof raw === 'string') {
    const ms = Date.parse(raw);
    return Number.isFinite(ms) ? ms : null;
  }
  return null;
};

const resolveAuthLastActivityMs = (
  metadata?: AuthUserMetadataLike
): number | null => {
  if (!metadata) return null;
  return (
    parseTimestampToMillis(metadata.lastRefreshTime) ??
    parseTimestampToMillis(metadata.lastSignInTime) ??
    parseTimestampToMillis(metadata.creationTime)
  );
};

export interface CleanupStaleGuestSessionsDeps {
  firestore: admin.firestore.Firestore;
  getAuthUser: (uid: string) => Promise<AuthUserLookupResult>;
  deleteAuthUser: (uid: string) => Promise<void>;
  nowMs?: () => number;
  ttlMs?: number;
  pageSize?: number;
  maxPages?: number;
  logger?: Pick<Console, 'warn'>;
}

export interface CleanupStaleGuestSessionsSummary {
  scanned: number;
  deleted: number;
  healedPermanent: number;
  skippedActive: number;
  pagesProcessed: number;
  errors: number;
}

/**
 * Scans `/users` documents marked `isAnonymous == true` in bounded pages and
 * erases sessions that have been inactive for 30+ days (or past `expiresAt`
 * with no recent Firebase Auth token refresh).
 *
 * Safety & edge cases:
 * - Verifies Firebase Auth before deleting. If `providerData` is non-empty
 *   (upgraded to email/Google/Apple/phone), heals the doc instead of deleting.
 * - Respects sliding inactivity: if Firebase Auth `metadata` shows token/sign-in
 *   activity within the last 30 days, preserves the guest session.
 * - Handles legacy guest docs that lack `expiresAt`, `updatedAt`, and `createdAt`
 *   by falling back to Firebase Auth metadata (or deleting if orphaned).
 */
export const executeCleanupStaleGuestSessions = async (
  deps: CleanupStaleGuestSessionsDeps
): Promise<CleanupStaleGuestSessionsSummary> => {
  const nowMs = (deps.nowMs ?? (() => Date.now()))();
  const ttlMs = deps.ttlMs ?? GUEST_SESSION_TTL_MS;
  const cutoffMs = nowMs - ttlMs;
  const pageSize = Math.max(1, deps.pageSize ?? GUEST_CLEANUP_PAGE_SIZE);
  const maxPages = Math.max(1, deps.maxPages ?? GUEST_CLEANUP_MAX_PAGES);
  const logger = deps.logger ?? console;

  const summary: CleanupStaleGuestSessionsSummary = {
    scanned: 0,
    deleted: 0,
    healedPermanent: 0,
    skippedActive: 0,
    pagesProcessed: 0,
    errors: 0,
  };

  const refsToDelete: admin.firestore.DocumentReference[] = [];
  let cursorDoc: admin.firestore.QueryDocumentSnapshot | null = null;

  for (let page = 0; page < maxPages; page++) {
    let query: admin.firestore.Query = deps.firestore
      .collection('users')
      .where('isAnonymous', '==', true)
      .orderBy(admin.firestore.FieldPath.documentId())
      .limit(pageSize);

    if (cursorDoc !== null) {
      query = query.startAfter(cursorDoc);
    }

    const snap = await query.get();
    if (snap.docs.length === 0) {
      break;
    }

    summary.pagesProcessed += 1;
    summary.scanned += snap.docs.length;
    cursorDoc = snap.docs[snap.docs.length - 1];

    for (const doc of snap.docs) {
      const data = (doc.data() || {}) as Record<string, unknown>;
      const expiresAtMs = parseTimestampToMillis(data.expiresAt);
      const docActivityMs =
        parseTimestampToMillis(data.updatedAt) ??
        parseTimestampToMillis(data.createdAt);

      const hasDocTimestamps = expiresAtMs !== null || docActivityMs !== null;
      const isDocExpired =
        expiresAtMs !== null
          ? expiresAtMs <= nowMs
          : docActivityMs !== null && docActivityMs <= cutoffMs;

      if (hasDocTimestamps && !isDocExpired) {
        summary.skippedActive += 1;
        continue;
      }

      const uid = doc.id;
      let authUserMissing = false;
      let isUpgradedPermanent = false;
      let authActivityMs: number | null = null;

      try {
        const authRecord = await deps.getAuthUser(uid);
        const providers = Array.isArray(authRecord?.providerData)
          ? authRecord.providerData
          : [];
        if (providers.length > 0) {
          isUpgradedPermanent = true;
        }
        authActivityMs = resolveAuthLastActivityMs(authRecord?.metadata);
      } catch (err: unknown) {
        const errorCode =
          err && typeof err === 'object' && 'code' in err
            ? String((err as { code?: unknown }).code || '')
            : '';
        if (errorCode === 'auth/user-not-found') {
          authUserMissing = true;
        } else {
          summary.errors += 1;
          logger.warn(
            `[cleanupStaleGuestSessions] Auth lookup failed for ${uid}:`,
            err
          );
          continue;
        }
      }

      if (isUpgradedPermanent) {
        try {
          await doc.ref.set(
            {
              isAnonymous: false,
              expiresAt: admin.firestore.FieldValue.delete(),
            },
            { merge: true }
          );
          summary.healedPermanent += 1;
        } catch (err) {
          summary.errors += 1;
          logger.warn(
            `[cleanupStaleGuestSessions] Failed to heal upgraded user ${uid}:`,
            err
          );
        }
        continue;
      }

      // Sliding inactivity check: if Auth shows sign-in or token refresh within
      // the 30-day window, keep the active guest session alive (also covers
      // legacy guest docs that had no Firestore timestamps).
      if (!authUserMissing && authActivityMs !== null && authActivityMs > cutoffMs) {
        summary.skippedActive += 1;
        continue;
      }

      if (!authUserMissing) {
        try {
          await deps.deleteAuthUser(uid);
        } catch (err: unknown) {
          const errorCode =
            err && typeof err === 'object' && 'code' in err
              ? String((err as { code?: unknown }).code || '')
              : '';
          if (errorCode !== 'auth/user-not-found') {
            summary.errors += 1;
            logger.warn(
              `[cleanupStaleGuestSessions] Failed to delete Auth user ${uid}:`,
              err
            );
            continue;
          }
        }
      }

      refsToDelete.push(doc.ref);
    }

    if (snap.docs.length < pageSize) {
      break;
    }
  }

  const chunkSize = 450;
  for (let i = 0; i < refsToDelete.length; i += chunkSize) {
    const batch = deps.firestore.batch();
    for (const ref of refsToDelete.slice(i, i + chunkSize)) {
      batch.delete(ref);
    }
    await batch.commit();
  }

  summary.deleted = refsToDelete.length;
  return summary;
};

/**
 * Scheduled Cloud Function: Daily Stale Guest Session Cleanup
 *
 * Runs every 24 hours to sweep abandoned anonymous guest profiles inactive for
 * 30+ days from Firebase Auth and Firestore.
 */
export const cleanupStaleGuestSessions = onSchedule(
  'every 24 hours',
  async () => {
    await executeCleanupStaleGuestSessions({
      firestore: db,
      getAuthUser: (uid) => admin.auth().getUser(uid),
      deleteAuthUser: (uid) => admin.auth().deleteUser(uid),
    });
  }
);
