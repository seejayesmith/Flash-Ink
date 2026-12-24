import { onCall, HttpsError } from 'firebase-functions/v2/https';
import { admin, db } from './firebase';

/** Minimum legal age required to use Flash.Ink. */
export const MINIMUM_AGE_YEARS = 18;

/** Maximum plausible age accepted to reject obvious birth-year typos. */
export const MAXIMUM_AGE_YEARS = 120;

const MIN_TZ_OFFSET_MINUTES = -720; // UTC-12:00
const MAX_TZ_OFFSET_MINUTES = 840; // UTC+14:00

export interface DobEvaluationResult {
  isoDate: string;
  ageYears: number;
  isAdult: boolean;
}

/**
 * Pure server-side date-of-birth parser and 18+ eligibility evaluator.
 *
 * Accepts an optional `timeZoneOffsetMinutes` (clamped strictly to real-world
 * IANA timezone offsets [-720, +840]) so users turning 18 on their local
 * birthday morning are never falsely permanently blocked by UTC lag, while
 * remaining anchored to the server's real clock.
 */
export const evaluateDateOfBirth = (
  rawDobInput: unknown,
  referenceDate: Date = new Date(),
  timeZoneOffsetMinutes?: unknown
): DobEvaluationResult => {
  const rawDob = String(rawDobInput || '').trim();
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(rawDob);
  if (!match) {
    throw new HttpsError(
      'invalid-argument',
      'Date of birth must be formatted as YYYY-MM-DD.'
    );
  }

  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);

  // Verify real calendar date without JS Date rollover (e.g. Feb 30 -> Mar 2).
  const candidateUtc = new Date(Date.UTC(year, month - 1, day));
  if (
    candidateUtc.getUTCFullYear() !== year ||
    candidateUtc.getUTCMonth() !== month - 1 ||
    candidateUtc.getUTCDate() !== day
  ) {
    throw new HttpsError(
      'invalid-argument',
      'That calendar date does not exist.'
    );
  }

  let clampedOffsetMinutes = 0;
  if (
    typeof timeZoneOffsetMinutes === 'number' &&
    Number.isFinite(timeZoneOffsetMinutes)
  ) {
    clampedOffsetMinutes = Math.max(
      MIN_TZ_OFFSET_MINUTES,
      Math.min(MAX_TZ_OFFSET_MINUTES, Math.trunc(timeZoneOffsetMinutes))
    );
  }

  const adjustedNow = new Date(
    referenceDate.getTime() + clampedOffsetMinutes * 60_000
  );
  const nowYear = adjustedNow.getUTCFullYear();
  const nowMonth = adjustedNow.getUTCMonth() + 1;
  const nowDay = adjustedNow.getUTCDate();

  if (
    year > nowYear ||
    (year === nowYear && month > nowMonth) ||
    (year === nowYear && month === nowMonth && day > nowDay)
  ) {
    throw new HttpsError(
      'invalid-argument',
      'Date of birth cannot be in the future.'
    );
  }

  let age = nowYear - year;
  const hasHadBirthdayThisYear =
    nowMonth > month || (nowMonth === month && nowDay >= day);
  if (!hasHadBirthdayThisYear) {
    age -= 1;
  }

  if (age > MAXIMUM_AGE_YEARS) {
    throw new HttpsError('invalid-argument', 'Enter a valid birth year.');
  }

  return {
    isoDate: rawDob,
    ageYears: age,
    isAdult: age >= MINIMUM_AGE_YEARS,
  };
};

/**
 * Pure guard enforcing that a user record has passed 18+ verification and is
 * not flagged as underage.
 */
export const assertAgeVerifiedUserData = (
  userData: Record<string, unknown> | undefined | null,
  actionDescription: string
): void => {
  if (userData?.ageBlocked === true) {
    throw new HttpsError(
      'permission-denied',
      'This account is restricted because it does not meet the 18+ age requirement.'
    );
  }
  if (userData?.ageVerified !== true) {
    throw new HttpsError(
      'failed-precondition',
      `You must verify that you are ${MINIMUM_AGE_YEARS} or older before ${actionDescription}.`
    );
  }
};

/**
 * Server-authoritative age verification gate for Cloud Functions.
 * Fetches `users/{uid}` when [preloadedUserData] is not supplied.
 */
export const assertAgeVerifiedUser = async (
  uid: string,
  actionDescription: string,
  preloadedUserData?: Record<string, unknown> | undefined | null
): Promise<void> => {
  const userData =
    preloadedUserData !== undefined
      ? preloadedUserData
      : (await db.collection('users').doc(uid).get()).data();
  assertAgeVerifiedUserData(userData, actionDescription);
};

const syncAgeVerificationClaims = async (
  uid: string,
  isAdult: boolean
): Promise<void> => {
  const userRecord = await admin.auth().getUser(uid);
  const existingClaims = (userRecord.customClaims || {}) as Record<
    string,
    unknown
  >;
  if (
    existingClaims.ageVerified === isAdult &&
    existingClaims.ageBlocked === !isAdult
  ) {
    return;
  }
  await admin.auth().setCustomUserClaims(uid, {
    ...existingClaims,
    ageVerified: isAdult,
    ageBlocked: !isAdult,
  });
};

/**
 * Callable Cloud Function: Complete Artist Onboarding & Issue Official Badge
 *
 * Called when an authenticated user finishes the artist onboarding steps.
 * Stamps the tamper-proof `{ role: 'artist' }` custom claim onto their Firebase Auth
 * token and segregates public discovery data from private PII (email, phone).
 */
export const completeArtistOnboarding = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError(
      'unauthenticated',
      'You must be signed in to complete artist onboarding.'
    );
  }

  const uid = request.auth.uid;
  const userRef = db.collection('users').doc(uid);
  const artistPublicRef = db.collection('artists').doc(uid);
  const artistPrivateRef = artistPublicRef.collection('private').doc('settings');
  const [existingUserSnap, existingArtistSnap, existingPrivateSnap] =
    await Promise.all([
      userRef.get(),
      artistPublicRef.get(),
      artistPrivateRef.get(),
    ]);
  const existingUserData = existingUserSnap.data();
  await assertAgeVerifiedUser(
    uid,
    'completing artist onboarding',
    existingUserData
  );

  const data = (request.data || {}) as {
    name?: string;
    username?: string;
    instagramHandle?: string;
    bio?: string;
    city?: string;
    studioType?: string;
    minDeposit?: number;
    tags?: string[];
    phoneNumber?: string;
    avatarUrl?: string;
    photoUrl?: string;
    isBooksOpen?: boolean;
  };

  const artistName = (data.name || request.auth.token.name || 'Artist').trim();
  const rawHandleInput = (
    data.username ||
    data.instagramHandle ||
    data.name ||
    ''
  ).trim();
  const cleanHandle = rawHandleInput.replace(/@/g, '').trim();
  const normalizedHandle = cleanHandle.toLowerCase();
  const isValidHandleFormat =
    normalizedHandle.length >= 3 &&
    normalizedHandle.length <= 30 &&
    /^[a-z0-9_]([a-z0-9._]{1,28}[a-z0-9_])?$/.test(normalizedHandle) &&
    !normalizedHandle.includes('..');

  if (isValidHandleFormat) {
    const handleRef = db.collection('usernames').doc(normalizedHandle);
    await db.runTransaction(async (tx) => {
      const handleSnap = await tx.get(handleRef);
      if (handleSnap.exists) {
        const ownerUid = String(handleSnap.data()?.uid || '').trim();
        if (ownerUid.length > 0 && ownerUid !== uid) {
          throw new HttpsError(
            'already-exists',
            'That username is already taken'
          );
        }
      }
      tx.set(
        handleRef,
        {
          uid,
          username: cleanHandle,
          normalizedUsername: normalizedHandle,
          ...(handleSnap.exists
            ? {}
            : { createdAt: admin.firestore.FieldValue.serverTimestamp() }),
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );
    });
  }

  const email = request.auth.token.email || '';
  const phoneNumber = (data.phoneNumber || request.auth.token.phone_number || '').trim();
  const minDeposit =
    typeof data.minDeposit === 'number' && data.minDeposit >= 20
      ? data.minDeposit
      : 50;

  // 1. Stamp the tamper-proof Custom Claim onto the user's Firebase Auth JWT (merging existing claims)
  const existingUserRecord = await admin.auth().getUser(uid);
  const existingClaims = (existingUserRecord.customClaims || {}) as Record<
    string,
    unknown
  >;
  await admin.auth().setCustomUserClaims(uid, {
    ...existingClaims,
    role: 'artist',
    isArtist: true,
    isClient: true,
    verifiedArtist: true,
  });

  const existingArtistData = existingArtistSnap.data();
  const stripePayoutsReady = existingArtistData?.stripePayoutsReady === true;
  const resolvedBooksOpen =
    stripePayoutsReady && (data.isBooksOpen !== false);
  const hasExistingClientName =
    existingUserData &&
    typeof existingUserData.displayName === 'string' &&
    existingUserData.displayName.trim().length > 0;

  const resolvedPhotoUrl = (
    data.avatarUrl ||
    data.photoUrl ||
    (typeof existingUserData?.photoUrl === 'string' ? existingUserData.photoUrl : '') ||
    (typeof existingUserData?.photoURL === 'string' ? existingUserData.photoURL : '') ||
    request.auth.token.picture ||
    ''
  ).trim();

  const batch = db.batch();

  // 2. Update the user's own account record (server-authoritative dual-role support)
  batch.set(
    userRef,
    {
      uid,
      ...(!hasExistingClientName ? { displayName: artistName } : {}),
      ...(resolvedPhotoUrl.length > 0
        ? { photoUrl: resolvedPhotoUrl, photoURL: resolvedPhotoUrl }
        : {}),
      role: existingUserData?.role || 'client',
      isArtist: true,
      activeMode: 'artist',
      roles: admin.firestore.FieldValue.arrayUnion('client', 'artist'),
      profileCompleted: true,
      claimsUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    },
    { merge: true }
  );

  // 3. Save ONLY public discovery fields to `artists/{uid}`
  batch.set(
    artistPublicRef,
    {
      id: uid,
      name: artistName,
      instagramHandle: data.instagramHandle || '',
      bio: data.bio || '',
      location: data.city || 'Portland, OR',
      studioType: data.studioType || 'Private Studio',
      minDeposit,
      tags: Array.isArray(data.tags) ? data.tags.slice(0, 20) : [],
      ...(resolvedPhotoUrl.length > 0
        ? { avatarUrl: resolvedPhotoUrl, photoUrl: resolvedPhotoUrl }
        : {}),
      profileCompleted: true,
      stripePayoutsReady,
      isBooksOpen: resolvedBooksOpen,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    },
    { merge: true }
  );

  // 4. Segregate private PII (email, phone) and seed required confirmation message into `artists/{uid}/private/settings`
  const DEFAULT_FLASH_CONFIRMATION_MESSAGE =
    'Thanks for booking! Please arrive 10 minutes early, eat beforehand, and bring a valid photo ID. Feel free to message me here if you have any questions before your session.';
  const existingPrivateData = (
    existingPrivateSnap.exists ? existingPrivateSnap.data() : {}
  ) as Record<string, unknown>;
  const existingCustomMsg =
    typeof existingPrivateData.flashBookingConfirmationMessage === 'string'
      ? existingPrivateData.flashBookingConfirmationMessage.trim()
      : '';
  const resolvedConfirmationMessage =
    existingCustomMsg || DEFAULT_FLASH_CONFIRMATION_MESSAGE;

  batch.set(
    artistPrivateRef,
    {
      email,
      phoneNumber,
      flashBookingConfirmationEnabled: true,
      flashBookingConfirmationMessage: resolvedConfirmationMessage,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    },
    { merge: true }
  );

  await batch.commit();

  return {
    success: true,
    uid,
    role: 'artist',
  };
});

/**
 * Callable Cloud Function: Server-Authoritative 18+ Date of Birth Verification
 *
 * Validates an ISO `YYYY-MM-DD` date of birth against server UTC time, persists
 * immutable age verification status (`ageVerified` / `ageBlocked`) onto
 * `users/{uid}`, and prevents already-blocked accounts from bypassing the gate.
 */
export const verifyDateOfBirth = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError(
      'unauthenticated',
      'You must be signed in to verify your date of birth.'
    );
  }

  const provider = request.auth.token?.firebase?.sign_in_provider;
  if (provider === 'anonymous') {
    throw new HttpsError(
      'permission-denied',
      'Guest sessions do not require account age verification.'
    );
  }

  const uid = request.auth.uid;
  const userRef = db.collection('users').doc(uid);
  const existingSnap = await userRef.get();
  const existingData = existingSnap.data();

  // 1. Already flagged as underage: permanently deny without overwriting.
  if (existingData?.ageBlocked === true) {
    await syncAgeVerificationClaims(uid, false);
    return {
      ageVerified: false,
      ageBlocked: true,
      message:
        'This account is restricted because it does not meet the 18+ age requirement.',
    };
  }

  // 2. Already verified as 18+: date of birth is immutable once verified.
  if (
    existingData?.ageVerified === true ||
    request.auth.token?.ageVerified === true
  ) {
    const existingDob =
      typeof existingData?.dateOfBirth === 'string' &&
      existingData.dateOfBirth.trim().length > 0
        ? existingData.dateOfBirth.trim()
        : undefined;

    let backfilledDob: string | undefined;
    if (!existingDob && request.data?.dateOfBirth != null) {
      const backfillEval = evaluateDateOfBirth(
        request.data.dateOfBirth,
        new Date(),
        request.data?.timeZoneOffsetMinutes
      );
      if (backfillEval.isAdult) {
        backfilledDob = backfillEval.isoDate;
      }
    }

    if (existingData?.ageVerified !== true || backfilledDob) {
      await userRef.set(
        {
          uid,
          ageVerified: true,
          ageBlocked: false,
          ...(backfilledDob ? { dateOfBirth: backfilledDob } : {}),
          ...(existingData?.ageVerifiedAt
            ? {}
            : { ageVerifiedAt: admin.firestore.FieldValue.serverTimestamp() }),
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );
    }

    await syncAgeVerificationClaims(uid, true);
    return {
      ageVerified: true,
      ageBlocked: false,
      ...(existingDob || backfilledDob
        ? { dateOfBirth: existingDob || backfilledDob }
        : {}),
    };
  }

  const evaluation = evaluateDateOfBirth(
    request.data?.dateOfBirth,
    new Date(),
    request.data?.timeZoneOffsetMinutes
  );
  const { isoDate: rawDob, isAdult } = evaluation;

  // Data minimization: only persist dateOfBirth for verified adults.
  // For underage accounts, persist only the irreversible block status/timestamp.
  await userRef.set(
    {
      uid,
      ...(isAdult ? { dateOfBirth: rawDob } : {}),
      ageVerified: isAdult,
      ageBlocked: !isAdult,
      ...(isAdult
        ? { ageVerifiedAt: admin.firestore.FieldValue.serverTimestamp() }
        : { ageBlockedAt: admin.firestore.FieldValue.serverTimestamp() }),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    },
    { merge: true }
  );

  await syncAgeVerificationClaims(uid, isAdult);

  if (!isAdult) {
    return {
      ageVerified: false,
      ageBlocked: true,
      message: `You must be ${MINIMUM_AGE_YEARS} or older to use Flash.Ink.`,
    };
  }

  return {
    ageVerified: true,
    ageBlocked: false,
    dateOfBirth: rawDob,
  };
});
