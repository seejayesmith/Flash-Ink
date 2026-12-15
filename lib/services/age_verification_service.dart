import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../config/dev_config.dart';
import '../core/utils/age_validator.dart';
import 'auth/dev_mock_user.dart';

/// Outcome returned by [AgeVerificationService.submitDateOfBirth].
enum AgeVerificationStatus {
  /// User is 18 or older and verified.
  verified,

  /// User is under 18 and has been denied access (account flagged as underage).
  deniedUnderage,

  /// Validation or backend error occurred before a decision could be made.
  error,
}

class AgeVerificationResult {
  final AgeVerificationStatus status;
  final String? isoDateOfBirth;
  final String? message;

  const AgeVerificationResult({
    required this.status,
    this.isoDateOfBirth,
    this.message,
  });
}

/// Snapshot of a user's 18+ age-gate status resolved across Firebase Auth
/// Custom Claims and `/users/{uid}` in Firestore.
class AgeGateEvaluation {
  final bool isVerified;
  final bool isBlocked;
  final Map<String, dynamic>? userData;
  final bool userDocFetchFailed;

  const AgeGateEvaluation({
    required this.isVerified,
    required this.isBlocked,
    this.userData,
    this.userDocFetchFailed = false,
  });
}

/// Handles server-authoritative 18+ age verification via the `verifyDateOfBirth`
/// Cloud Function, with a deterministic fallback for local dev bypass and
/// in-memory `FakeFirebaseFirestore` widget tests.
class AgeVerificationService {
  final FirebaseFirestore? firestore;
  final FirebaseFunctions? functions;
  final DateTime Function() _nowProvider;

  AgeVerificationService({
    this.firestore,
    this.functions,
    DateTime Function()? nowProvider,
  }) : _nowProvider = nowProvider ?? DateTime.now;

  /// Returns `true` only when [db] is an in-memory unit/widget test double
  /// (such as `FakeFirebaseFirestore` or `MockFirebaseFirestore`), and `false`
  /// for live `FirebaseFirestore.instance`.
  static bool isTestFirestoreDouble(FirebaseFirestore? db) {
    if (db == null) return false;
    final typeName = db.runtimeType.toString();
    return typeName.contains('Fake') || typeName.contains('Mock');
  }

  /// Safely reads server-minted Firebase Auth Custom Claims from [user].
  static Future<Map<String, dynamic>?> readTokenClaims(
    User? user, {
    bool forceRefresh = false,
  }) async {
    if (user == null || user is DevMockUser) return null;
    try {
      final tokenResult = await user.getIdTokenResult(forceRefresh);
      return tokenResult.claims;
    } catch (_) {
      return null;
    }
  }

  /// Returns `true` if either Firestore `/users/{uid}` or server-minted Auth
  /// Custom Claims mark the account as underage-restricted (`ageBlocked`).
  static bool isAccountAgeBlocked({
    Map<String, dynamic>? userData,
    Map<String, dynamic>? claims,
  }) {
    if (userData != null && userData['ageBlocked'] == true) {
      return true;
    }
    if (claims != null && claims['ageBlocked'] == true) {
      return true;
    }
    return false;
  }

  /// Returns `true` when an account has already completed 18+ age verification
  /// via Firebase Auth Custom Claims (`ageVerified: true`), Firestore
  /// `/users/{uid}.ageVerified == true`, or a persisted adult `dateOfBirth`.
  static bool isAccountAgeVerified({
    Map<String, dynamic>? userData,
    Map<String, dynamic>? claims,
    DateTime? now,
  }) {
    if (isAccountAgeBlocked(userData: userData, claims: claims)) {
      return false;
    }
    if (claims != null && claims['ageVerified'] == true) {
      return true;
    }
    if (userData == null) {
      return false;
    }
    if (userData['ageVerified'] == true) {
      return true;
    }
    if (userData['ageVerified'] == false) {
      return false;
    }

    final rawDob = userData['dateOfBirth'];
    if (rawDob is String && rawDob.trim().isNotEmpty) {
      final parsed = AgeValidator.parseIsoDate(rawDob);
      if (parsed != null &&
          AgeValidator.calculateAge(parsed, now: now) >=
              AgeValidator.minimumAgeYears) {
        return true;
      }
    } else if (rawDob is Timestamp) {
      final parsed = rawDob.toDate();
      if (AgeValidator.calculateAge(parsed, now: now) >=
          AgeValidator.minimumAgeYears) {
        return true;
      }
    }
    return false;
  }

  /// Evaluates a signed-in user's 18+ age verification state across refreshed
  /// Firebase Auth Custom Claims and `/users/{uid}` in Firestore.
  ///
  /// When running against live Firestore (`!isTestFirestoreDouble`), bypasses
  /// stale local offline cache via `Source.server` before concluding that an
  /// established account lacks age verification.
  static Future<AgeGateEvaluation> evaluateUserAgeGate({
    required User user,
    FirebaseFirestore? firestore,
    Map<String, dynamic>? preloadedClaims,
    bool forceRefreshToken = false,
    Duration timeout = const Duration(seconds: 6),
    DateTime? now,
  }) async {
    final claims = preloadedClaims ??
        await readTokenClaims(user, forceRefresh: forceRefreshToken);

    Map<String, dynamic>? data;
    bool fetchFailed = false;
    bool fromCache = false;

    if (firestore != null) {
      final userDocRef = firestore.collection('users').doc(user.uid);
      try {
        final doc = await userDocRef.get().timeout(timeout);
        data = doc.data();
        try {
          fromCache = doc.metadata.isFromCache;
        } catch (_) {}
      } catch (_) {
        fetchFailed = true;
      }

      final bool provisionallyVerified = isAccountAgeVerified(
        userData: data,
        claims: claims,
        now: now,
      );
      final bool provisionallyBlocked = isAccountAgeBlocked(
        userData: data,
        claims: claims,
      );

      // If local cache missed, returned a stale pre-verification snapshot, or
      // the initial read failed on live Firestore, query the server directly
      // before deciding to prompt an established user for DOB again.
      final bool isHeadlessWidgetTest =
          WidgetsBinding.instance.runtimeType.toString().contains('Test');
      if (!isTestFirestoreDouble(firestore) &&
          !isHeadlessWidgetTest &&
          !provisionallyBlocked &&
          (fetchFailed || fromCache || !provisionallyVerified)) {
        try {
          final serverDoc = await userDocRef
              .get(const GetOptions(source: Source.server))
              .timeout(timeout);
          data = serverDoc.data();
          fetchFailed = false;
        } catch (_) {
          // Retain cached `data` (if any) and `claims` when offline.
        }
      }
    }

    // If neither cached Firestore nor token claims yet show verification on a
    // live user and claims were not force-refreshed yet, refresh claims once
    // in case verification completed on another device/session.
    Map<String, dynamic>? effectiveClaims = claims;
    if (!forceRefreshToken &&
        !isAccountAgeBlocked(userData: data, claims: effectiveClaims) &&
        !isAccountAgeVerified(
          userData: data,
          claims: effectiveClaims,
          now: now,
        )) {
      final refreshedClaims =
          await readTokenClaims(user, forceRefresh: true);
      if (refreshedClaims != null) {
        effectiveClaims = refreshedClaims;
      }
    }

    final isBlocked = isAccountAgeBlocked(
      userData: data,
      claims: effectiveClaims,
    );
    final isVerified = isAccountAgeVerified(
      userData: data,
      claims: effectiveClaims,
      now: now,
    );

    return AgeGateEvaluation(
      isVerified: isVerified,
      isBlocked: isBlocked,
      userData: data,
      userDocFetchFailed: fetchFailed,
    );
  }

  /// Verifies [birthDate] for [user], persists the outcome, and returns whether
  /// the user is allowed to proceed or must be denied access.
  Future<AgeVerificationResult> submitDateOfBirth({
    required User? user,
    required DateTime birthDate,
  }) async {
    final now = _nowProvider();
    final isoDob = AgeValidator.formatIsoDate(birthDate);
    final localAge = AgeValidator.calculateAge(birthDate, now: now);
    final localIsAdult = localAge >= AgeValidator.minimumAgeYears;

    final bool isMockUser = user == null || user is DevMockUser;
    final bool isTestFirestore = isTestFirestoreDouble(firestore);
    final bool hasInjectedFunctions = functions != null;

    // 1. Prefer server-authoritative Cloud Function when explicitly injected or
    //    when running with a live Firebase Auth user against live Firestore
    //    (even when callers pass `FirebaseFirestore.instance` explicitly).
    if (hasInjectedFunctions ||
        (!isMockUser && !isTestFirestore && Firebase.apps.isNotEmpty)) {
      try {
        final resolvedFunctions = functions ?? FirebaseFunctions.instance;
        final callable = resolvedFunctions.httpsCallable('verifyDateOfBirth');
        final response = await callable
            .call<Map<String, dynamic>>({
              'dateOfBirth': isoDob,
              'timeZoneOffsetMinutes': now.timeZoneOffset.inMinutes,
            })
            .timeout(const Duration(seconds: 12));

        final data = response.data;
        final bool verified = data['ageVerified'] == true;
        final bool blocked = data['ageBlocked'] == true;

        if (blocked || !verified) {
          return AgeVerificationResult(
            status: AgeVerificationStatus.deniedUnderage,
            message: (data['message'] as String?) ??
                'You must be 18 or older to use Flash.Ink.',
          );
        }

        // Refresh ID token so custom claims (`ageVerified: true`) are immediately
        // available to Firestore Security Rules and subsequent sign-in checks.
        if (user != null) {
          try {
            await user.getIdToken(true);
          } catch (_) {}
        }

        return AgeVerificationResult(
          status: AgeVerificationStatus.verified,
          isoDateOfBirth: (data['dateOfBirth'] as String?) ?? isoDob,
        );
      } on FirebaseFunctionsException catch (e) {
        if (e.code == 'invalid-argument') {
          return AgeVerificationResult(
            status: AgeVerificationStatus.error,
            message: e.message ?? 'Please enter a valid date of birth.',
          );
        }
        if (e.code == 'permission-denied') {
          return AgeVerificationResult(
            status: AgeVerificationStatus.deniedUnderage,
            message: e.message ?? 'You must be 18 or older to use Flash.Ink.',
          );
        }
        if (hasInjectedFunctions || (!kEnableDevBypass && !kDebugMode)) {
          return const AgeVerificationResult(
            status: AgeVerificationStatus.error,
            message:
                'We could not verify your date of birth right now. Please try again.',
          );
        }
      } catch (_) {
        if (hasInjectedFunctions || (!kEnableDevBypass && !kDebugMode)) {
          return const AgeVerificationResult(
            status: AgeVerificationStatus.error,
            message:
                'We could not verify your date of birth right now. Please try again.',
          );
        }
      }
    }

    // 2. Fallback path for DevMockUser, in-memory FakeFirebaseFirestore tests,
    //    or local emulator environments without deployed Cloud Functions.
    final resolvedDb = _resolveFirestore();
    if (resolvedDb != null && user != null) {
      try {
        final payload = <String, dynamic>{
          'uid': user.uid,
          if (localIsAdult) 'dateOfBirth': isoDob,
          'ageVerified': localIsAdult,
          'ageBlocked': !localIsAdult,
          if (localIsAdult) 'ageVerifiedAt': Timestamp.fromDate(now),
          if (!localIsAdult) 'ageBlockedAt': Timestamp.fromDate(now),
          'updatedAt': Timestamp.fromDate(now),
        };
        await resolvedDb
            .collection('users')
            .doc(user.uid)
            .set(payload, SetOptions(merge: true))
            .timeout(const Duration(seconds: 6));
      } catch (_) {
        // Never report verified when a live Firestore fallback write is rejected
        // (e.g., by Firestore Security Rules in debug mode) — otherwise the user
        // enters the app without their age verification being persisted and gets
        // re-prompted on every subsequent login.
        if (!isMockUser && !isTestFirestore) {
          return const AgeVerificationResult(
            status: AgeVerificationStatus.error,
            message:
                'We could not verify your date of birth right now. Please try again.',
          );
        }
      }
    }

    return AgeVerificationResult(
      status: localIsAdult
          ? AgeVerificationStatus.verified
          : AgeVerificationStatus.deniedUnderage,
      isoDateOfBirth: localIsAdult ? isoDob : null,
      message: localIsAdult
          ? null
          : 'You must be 18 or older to use Flash.Ink.',
    );
  }

  FirebaseFirestore? _resolveFirestore() {
    if (firestore != null) return firestore;
    if (Firebase.apps.isNotEmpty) {
      try {
        return FirebaseFirestore.instance;
      } catch (_) {}
    }
    return null;
  }
}
