import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/widgets.dart';
import '../../models/user.dart';
import '../notification_service.dart';
import 'auth_exceptions.dart';
import 'auth_formatters.dart';
import 'dev_mock_user.dart';

/// Encapsulates backup email verification, Firestore profile syncing, and full account deletion.
class AuthAccountLifecycle {
  const AuthAccountLifecycle._();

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

      // 1. Delete user Storage files first (best-effort, ignoring missing files)
      // while the user's Auth session is still active for owner-scoped Storage rules.
      for (final path in [
        'user_profiles/$uid.jpg',
        'user_profiles/$uid.png',
        'artist_profiles/$uid.jpg',
        'artist_profiles/$uid.png',
      ]) {
        try {
          await FirebaseStorage.instance.ref().child(path).delete();
        } catch (_) {}
      }
      try {
        await _deleteStorageFolderRecursively(
          FirebaseStorage.instance.ref().child('artists/$uid/flash'),
        );
      } catch (_) {}

      // 2. Route live account & Firestore deletion through the `deleteUserAccount`
      // Cloud Function (Firestore rules block direct client deletes on `/users/{uid}`
      // to prevent resetting `free_bookings_remaining`). Fall back to direct deletes
      // only when running in unit/widget tests with an injected FakeFirebaseFirestore
      // and no Functions double.
      final isFakeFirestore =
          firestore.runtimeType.toString().contains('Fake');
      final useServerDeletion = functions != null || !isFakeFirestore;

      if (useServerDeletion) {
        final callable =
            (functions ?? FirebaseFunctions.instance).httpsCallable(
          'deleteUserAccount',
        );
        await callable.call();
        invalidateSessionState();
        try {
          await signOut();
        } catch (_) {}
        return;
      }

      // 3. Unit/widget test fallback using FakeFirebaseFirestore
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

  static Future<void> _deleteStorageFolderRecursively(Reference folderRef) async {
    final listResult = await folderRef.listAll();
    for (final item in listResult.items) {
      try {
        await item.delete();
      } catch (_) {}
    }
    for (final prefix in listResult.prefixes) {
      try {
        await _deleteStorageFolderRecursively(prefix);
      } catch (_) {}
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
      final docSnapshot = await userRef.get();
      final safeClientRole = role == 'artist' ? null : (role ?? 'client');

      if (!docSnapshot.exists) {
        final newUser = UserProfile(
          uid: authUser.uid,
          email: authUser.email ?? '',
          displayName: authUser.displayName,
          createdAt: DateTime.now(),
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

        await userRef.set(payload);
      } else if (safeClientRole != null) {
        final data = docSnapshot.data();
        if (data == null || data['role'] == null) {
          await userRef.set({
            'uid': authUser.uid,
            'role': safeClientRole,
          }, SetOptions(merge: true));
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
