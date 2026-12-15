import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';
import '../../models/user.dart';
import '../age_verification_service.dart';
import '../notification_service.dart';
import 'auth_exceptions.dart';
import 'auth_formatters.dart';
import 'dev_mock_user.dart';
import 'email_link_storage.dart';

/// Encapsulates backup email verification, Firestore profile syncing, and full account deletion.
class AuthAccountLifecycle {
  const AuthAccountLifecycle._();

  static const Duration guestSessionTtl = Duration(days: 30);

  /// Extends an active anonymous guest's `expiresAt` sliding window by 30 days.
  ///
  /// Best-effort and non-blocking: skips permanent accounts, skips widget tests
  /// without an injected [firestoreOverride] (to avoid leaking timers), and
  /// swallows offline errors.
  static Future<void> refreshGuestSessionExpiry({
    required User? user,
    FirebaseFirestore? firestoreOverride,
    DateTime? nowOverride,
  }) async {
    if (user == null || user is DevMockUser) return;
    bool isAnonymous = false;
    try {
      isAnonymous = user.isAnonymous;
    } catch (_) {
      return;
    }
    if (!isAnonymous) return;

    final isWidgetTest =
        WidgetsBinding.instance.runtimeType.toString().contains('Test');
    if (isWidgetTest && firestoreOverride == null) {
      return;
    }

    try {
      final db = firestoreOverride ?? FirebaseFirestore.instance;
      final userRef = db.collection('users').doc(user.uid);
      final snap = await userRef.get().timeout(const Duration(seconds: 4));
      if (!snap.exists || snap.data()?['isAnonymous'] != true) {
        return;
      }
      final now = nowOverride ?? DateTime.now();
      await userRef.set({
        'isAnonymous': true,
        'updatedAt': Timestamp.fromDate(now),
        'expiresAt': Timestamp.fromDate(now.add(guestSessionTtl)),
      }, SetOptions(merge: true)).timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  /// Best-effort server cleanup for an anonymous guest session before sign-out
  /// or switching into an existing permanent account.
  ///
  /// Invokes the `deleteGuestSession` Cloud Function (or deletes directly when
  /// running against `FakeFirebaseFirestore` in unit tests). Failures are
  /// intentionally swallowed so offline sign-out never blocks the user; any
  /// uncleaned guest record is still swept by `cleanupStaleGuestSessions`.
  static Future<void> cleanupGuestSession({
    required FirebaseAuth auth,
    required FirebaseFirestore firestore,
    FirebaseFunctions? functions,
  }) async {
    User? user;
    try {
      user = auth.currentUser;
    } catch (_) {
      return;
    }
    if (user == null) return;

    bool isAnonymous = false;
    try {
      isAnonymous = user.isAnonymous;
    } catch (_) {
      return;
    }
    if (!isAnonymous) return;

    final uid = user.uid;
    final isFakeFirestore =
        firestore.runtimeType.toString().contains('Fake');
    final useServerCleanup = functions != null || !isFakeFirestore;

    if (useServerCleanup) {
      try {
        final callable =
            (functions ?? FirebaseFunctions.instance).httpsCallable(
          'deleteGuestSession',
        );
        await callable.call().timeout(const Duration(seconds: 6));
      } catch (_) {}
      return;
    }

    // Unit/widget test fallback using FakeFirebaseFirestore
    try {
      await firestore.collection('users').doc(uid).delete();
    } catch (_) {}
    try {
      await user.delete();
    } catch (_) {}
  }

  static Future<void> sendBackupEmailVerification({
    required String email,
    required User? currentUser,
    required FirebaseFirestore? firestoreOverride,
    required FirebaseFirestore? serviceFirestoreInstance,
    required FirebaseFirestore Function() resolveFirestore,
    required bool isArtist,
  }) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty ||
        !AuthFormatters.recoveryEmailPattern.hasMatch(cleanEmail)) {
      throw Exception('Please enter a valid email address.');
    }

    final user = currentUser;
    if (user == null) {
      throw Exception('No authenticated user found.');
    }

    if (user is! DevMockUser) {
      try {
        await user.verifyBeforeUpdateEmail(cleanEmail);
      } on FirebaseAuthException catch (e) {
        throw mapFirebaseAuthException(e, 'email');
      } on UnimplementedError {
        // Test Fake user without verifyBeforeUpdateEmail override
      } on NoSuchMethodError {
        // Test mock user without verifyBeforeUpdateEmail override
      }
    }

    final effectiveFirestore = firestoreOverride ?? serviceFirestoreInstance;
    final isWidgetTest =
        WidgetsBinding.instance.runtimeType.toString().contains('Test');
    if (effectiveFirestore != null || !isWidgetTest) {
      final db = effectiveFirestore ?? resolveFirestore();
      try {
        await db.collection('users').doc(user.uid).set({
          'uid': user.uid,
          'pendingBackupEmail': cleanEmail,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true)).timeout(const Duration(seconds: 6));

        if (isArtist) {
          await db
              .collection('artists')
              .doc(user.uid)
              .collection('private')
              .doc('settings')
              .set({
            'pendingBackupEmail': cleanEmail,
            'updatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true)).timeout(const Duration(seconds: 6));
        }
      } catch (_) {}
    }
  }

  static Future<bool> checkAndSyncBackupEmailVerified({
    required User? currentUser,
    required bool hasMockSession,
    required FirebaseAuth Function() resolveAuth,
    required FirebaseFirestore? firestoreOverride,
    required FirebaseFirestore? serviceFirestoreInstance,
    required FirebaseFirestore Function() resolveFirestore,
    required bool isArtist,
    String? expectedEmail,
  }) async {
    final user = currentUser;
    if (user == null) return false;

    if (user is DevMockUser) {
      return true;
    }

    try {
      await user.reload();
    } on UnimplementedError {
      // Test Fake user without reload override
    } on NoSuchMethodError {
      // Test mock user without reload override
    }

    User? refreshed = user;
    if (!hasMockSession) {
      try {
        refreshed = resolveAuth().currentUser ?? user;
      } catch (_) {
        refreshed = user;
      }
    }

    String? resolvedEmail;
    bool isVerified = false;
    try {
      resolvedEmail = refreshed.email?.trim();
      isVerified = refreshed.emailVerified;
    } catch (_) {}

    if (!isVerified || resolvedEmail == null || resolvedEmail.isEmpty) {
      return false;
    }

    final expectedTrimmed = expectedEmail?.trim().toLowerCase();
    if (expectedTrimmed != null &&
        expectedTrimmed.isNotEmpty &&
        resolvedEmail.toLowerCase() != expectedTrimmed) {
      return false;
    }

    final effectiveFirestore = firestoreOverride ?? serviceFirestoreInstance;
    final isWidgetTest =
        WidgetsBinding.instance.runtimeType.toString().contains('Test');
    if (effectiveFirestore != null || !isWidgetTest) {
      final db = effectiveFirestore ?? resolveFirestore();
      try {
        await db.collection('users').doc(refreshed.uid).set({
          'uid': refreshed.uid,
          'email': resolvedEmail,
          'emailVerified': true,
          'pendingBackupEmail': FieldValue.delete(),
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true)).timeout(const Duration(seconds: 6));

        if (isArtist) {
          await db
              .collection('artists')
              .doc(refreshed.uid)
              .collection('private')
              .doc('settings')
              .set({
            'email': resolvedEmail,
            'emailVerified': true,
            'pendingBackupEmail': FieldValue.delete(),
            'updatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true)).timeout(const Duration(seconds: 6));
        }
      } catch (_) {}
    }

    return true;
  }

  static Future<void> deleteAccount({
    required FirebaseAuth auth,
    required FirebaseFirestore firestore,
    required void Function() invalidateSessionState,
    required Future<void> Function() signOut,
    FirebaseFunctions? functions,
  }) async {
    try {
      final user = auth.currentUser;
      if (user == null) return;

      final uid = user.uid;

      // 1. Route live account, Firestore, and Storage deletion through the
      // `deleteUserAccount` Cloud Function (Firestore rules block direct client
      // deletes on `/users/{uid}` to prevent resetting `free_bookings_remaining`,
      // and running Storage cleanup server-side avoids wiping photos/flash art if
      // the deletion call fails). Fall back to direct deletes only when running in
      // unit/widget tests with an injected FakeFirebaseFirestore and no Functions
      // double.
      final isFakeFirestore =
          firestore.runtimeType.toString().contains('Fake');
      final useServerDeletion = functions != null || !isFakeFirestore;

      if (useServerDeletion) {
        final callable =
            (functions ?? FirebaseFunctions.instance).httpsCallable(
          'deleteUserAccount',
        );
        await callable.call();
        try {
          await EmailLinkStorage.clearPendingEmailLink();
        } catch (_) {}
        invalidateSessionState();
        try {
          await signOut();
        } catch (_) {}
        return;
      }

      // 2. Unit/widget test fallback using FakeFirebaseFirestore
      try {
        await firestore.collection('users').doc(uid).delete();
        await firestore
            .collection('artists')
            .doc(uid)
            .collection('private')
            .doc('settings')
            .delete();
        await firestore
            .collection('artists')
            .doc(uid)
            .collection('private')
            .doc('waitlist')
            .delete();
        await firestore.collection('artists').doc(uid).delete();
        await firestore.collection('artist_schedules').doc(uid).delete();
      } catch (_) {}

      try {
        await user.delete();
        try {
          await EmailLinkStorage.clearPendingEmailLink();
        } catch (_) {}
        invalidateSessionState();
      } on FirebaseAuthException catch (e) {
        if (e.code == 'user-not-found') {
          await signOut();
          return;
        }
        rethrow;
      }
    } on FirebaseFunctionsException catch (e) {
      if (e.code == 'unauthenticated') {
        bool isAnonymous = false;
        try {
          isAnonymous = auth.currentUser?.isAnonymous == true;
        } catch (_) {}
        if (isAnonymous) {
          throw Exception(
            e.message ??
                'Guest sessions do not have a permanent account to delete. Please sign out instead.',
          );
        }
        throw const RequiresRecentLoginException();
      }
      throw Exception(
        e.message ?? 'Failed to delete account (${e.code}).',
      );
    } on FirebaseAuthException catch (e) {
      throw mapFirebaseAuthException(e);
    } catch (e) {
      throw Exception('Failed to delete account: ${e.toString()}');
    }
  }

  static Future<void> syncUserToFirestore({
    required User authUser,
    required FirebaseFirestore firestore,
    required FirebaseFirestore? firestoreOverride,
    required bool hasMockSession,
    String? role,
  }) async {
    try {
      final userRef = firestore.collection('users').doc(authUser.uid);
      var docSnapshot = await userRef.get();
      final bool isHeadlessWidgetTest =
          WidgetsBinding.instance.runtimeType.toString().contains('Test');
      if (!docSnapshot.exists &&
          !AgeVerificationService.isTestFirestoreDouble(firestore) &&
          !isHeadlessWidgetTest) {
        bool fromCache = false;
        try {
          fromCache = docSnapshot.metadata.isFromCache;
        } catch (_) {}
        if (fromCache) {
          try {
            docSnapshot =
                await userRef.get(const GetOptions(source: Source.server));
          } catch (_) {}
        }
      }
      final safeClientRole = role == 'artist' ? null : (role ?? 'client');

      if (!docSnapshot.exists) {
        final now = DateTime.now();
        final newUser = UserProfile(
          uid: authUser.uid,
          email: authUser.email ?? '',
          displayName: authUser.displayName,
          createdAt: now,
          updatedAt: now,
          role: safeClientRole,
          isAnonymous: authUser.isAnonymous,
        );

        final payload = newUser.toJson()
          ..remove('phoneVerified')
          ..remove('roles')
          ..remove('isArtist')
          ..remove('claimsUpdatedAt')
          ..remove('free_bookings_remaining')
          ..remove('freeBookingsRemaining');

        if (authUser.isAnonymous) {
          payload['expiresAt'] = Timestamp.fromDate(now.add(guestSessionTtl));
        }

        await userRef.set(payload, SetOptions(merge: true));
      } else {
        final data = docSnapshot.data();
        final updates = <String, dynamic>{};
        if (safeClientRole != null && (data == null || data['role'] == null)) {
          updates['uid'] = authUser.uid;
          updates['role'] = safeClientRole;
        }
        if (authUser.isAnonymous && data?['isAnonymous'] == true) {
          final now = DateTime.now();
          updates['isAnonymous'] = true;
          updates['updatedAt'] = Timestamp.fromDate(now);
          updates['expiresAt'] = Timestamp.fromDate(now.add(guestSessionTtl));
        }
        if (updates.isNotEmpty) {
          await userRef.set(updates, SetOptions(merge: true));
        }
      }
      if (!authUser.isAnonymous && !hasMockSession) {
        try {
          await NotificationService.syncFcmTokenForUser(
            authUser.uid,
            firestore: firestoreOverride,
          );
        } catch (_) {}
      }
    } catch (_) {
      // Allow auth flow to proceed even if offline or Firestore rule is syncing
    }
  }
}
