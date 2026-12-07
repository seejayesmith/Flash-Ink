import { onCall, HttpsError } from 'firebase-functions/v2/https';
import { admin, db } from './firebase';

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

  const userRef = db.collection('users').doc(uid);
  const artistPublicRef = db.collection('artists').doc(uid);
  const [existingUserSnap, existingArtistSnap] = await Promise.all([
    userRef.get(),
    artistPublicRef.get(),
  ]);
  const existingUserData = existingUserSnap.data();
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

  // 4. Segregate private PII (email, phone) into `artists/{uid}/private/settings`
  const artistPrivateRef = artistPublicRef.collection('private').doc('settings');
  batch.set(
    artistPrivateRef,
    {
      email,
      phoneNumber,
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
    return {
      ageVerified: false,
      ageBlocked: true,
      message:
        'This account is restricted because it does not meet the 18+ age requirement.',
    };
  }

  // 2. Already verified as 18+: date of birth is immutable once verified.
  if (
    existingData?.ageVerified === true &&
    typeof existingData?.dateOfBirth === 'string' &&
    existingData.dateOfBirth.length > 0
  ) {
    return {
      ageVerified: true,
      ageBlocked: false,
      dateOfBirth: existingData.dateOfBirth,
    };
  }

  const rawDob = String(request.data?.dateOfBirth || '').trim();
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

  const now = new Date();
  const nowYear = now.getUTCFullYear();
  const nowMonth = now.getUTCMonth() + 1;
  const nowDay = now.getUTCDate();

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

  if (age > 120) {
    throw new HttpsError('invalid-argument', 'Enter a valid birth year.');
  }

  const isAdult = age >= 18;

  await userRef.set(
    {
      uid,
      dateOfBirth: rawDob,
      ageVerified: isAdult,
      ageBlocked: !isAdult,
      ...(isAdult
        ? { ageVerifiedAt: admin.firestore.FieldValue.serverTimestamp() }
        : { ageBlockedAt: admin.firestore.FieldValue.serverTimestamp() }),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    },
    { merge: true }
  );

  if (!isAdult) {
    return {
      ageVerified: false,
      ageBlocked: true,
      dateOfBirth: rawDob,
      message: 'You must be 18 or older to use Flash.Ink.',
    };
  }

  return {
    ageVerified: true,
    ageBlocked: false,
    dateOfBirth: rawDob,
  };
});
