import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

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

/// Handles server-authoritative 18+ age verification via the `verifyDateOfBirth`
/// Cloud Function, with a deterministic fallback for local dev bypass and
/// injected-Firestore widget tests.
class AgeVerificationService {
  final FirebaseFirestore? firestore;
  final FirebaseFunctions? functions;
  final DateTime Function() _nowProvider;

  AgeVerificationService({
    this.firestore,
    this.functions,
    DateTime Function()? nowProvider,
  }) : _nowProvider = nowProvider ?? DateTime.now;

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
    final bool hasInjectedFirestore = firestore != null;
    final bool hasInjectedFunctions = functions != null;

    // 1. Prefer server-authoritative Cloud Function when explicitly injected or
    //    when running with a live Firebase Auth user and no injected test Firestore.
    if (hasInjectedFunctions ||
        (!isMockUser && !hasInjectedFirestore && Firebase.apps.isNotEmpty)) {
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
        // available to Firestore Security Rules on subsequent writes.
        if (user != null) {
          try {
            await user.getIdToken(true);
          } catch (_) {}
        }

        return AgeVerificationResult(
          status: AgeVerificationStatus.verified,
          isoDateOfBirth: isoDob,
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

    // 2. Fallback path for DevMockUser, injected FakeFirebaseFirestore tests,
    //    or debug environments without deployed Cloud Functions.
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
        // (e.g., by Firestore Security Rules in debug mode).
        if (!isMockUser && !hasInjectedFirestore) {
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
