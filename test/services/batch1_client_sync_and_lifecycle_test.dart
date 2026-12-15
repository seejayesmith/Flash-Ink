import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flash_ink/core/mock/mock_data_config.dart';
import 'package:flash_ink/models/artist_dashboard/booking_request.dart';
import 'package:flash_ink/models/waitlist_entry.dart';
import 'package:flash_ink/repositories/artist_dashboard_repository.dart';
import 'package:flash_ink/repositories/user_repository.dart';
import 'package:flash_ink/services/auth/auth_account_lifecycle.dart';
import 'package:flash_ink/services/auth/auth_exceptions.dart';
import 'package:flash_ink/services/auth_service.dart';
import 'package:flash_ink/services/booking_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_recovery_functions.dart';

class _FakeDeleteAuthUser extends Fake implements User {
  @override
  final String uid;
  @override
  final String? email;
  @override
  final String? displayName;
  @override
  final bool isAnonymous;
  bool deleteCalled = false;
  FirebaseAuthException? linkExceptionToThrow;

  _FakeDeleteAuthUser({
    this.uid = 'user_delete_test_1',
    this.email = 'user@example.com',
    this.displayName = 'Test User',
    this.isAnonymous = false,
    this.linkExceptionToThrow,
  });

  @override
  Future<void> delete() async {
    deleteCalled = true;
  }

  @override
  Future<UserCredential> linkWithCredential(AuthCredential credential) async {
    if (linkExceptionToThrow != null) {
      throw linkExceptionToThrow!;
    }
    return _FakeUserCredential(this);
  }
}

class _FakeUserCredential extends Fake implements UserCredential {
  @override
  final User? user;

  _FakeUserCredential(this.user);
}

class _FakeDeleteFirebaseAuth extends Fake implements FirebaseAuth {
  @override
  User? currentUser;
  bool signOutCalled = false;
  User? signInWithEmailLinkUser;

  _FakeDeleteFirebaseAuth(this.currentUser, {this.signInWithEmailLinkUser});

  @override
  Future<void> signOut() async {
    signOutCalled = true;
    currentUser = null;
  }

  @override
  bool isSignInWithEmailLink(String emailLink) =>
      emailLink.contains('oobCode=');

  @override
  Future<UserCredential> signInWithEmailLink({
    required String email,
    required String emailLink,
  }) async {
    currentUser = signInWithEmailLinkUser;
    return _FakeUserCredential(signInWithEmailLinkUser);
  }
}

class _FakeDeleteAccountFunctions extends Fake implements FirebaseFunctions {
  final List<String> calledNames = [];
  FirebaseFunctionsException? exceptionToThrow;

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) {
    return _FakeDeleteCallable(name, this);
  }
}

class _FakeDeleteCallable extends Fake implements HttpsCallable {
  final String name;
  final _FakeDeleteAccountFunctions parent;

  _FakeDeleteCallable(this.name, this.parent);

  @override
  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async {
    parent.calledNames.add(name);
    if (parent.exceptionToThrow != null) {
      throw parent.exceptionToThrow!;
    }
    return _FakeDeleteResult<T>({'deleted': true} as T);
  }
}

class _FakeDeleteResult<T> extends Fake implements HttpsCallableResult<T> {
  @override
  final T data;

  _FakeDeleteResult(this.data);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    MockDataConfig.debugOverride = false;
    BookingSyncService.enableCloudWrites = false;
    BookingSyncService.resetSyncState();
    ArtistDashboardRepository.liveWaitlistEntries = [];
  });

  tearDown(() {
    MockDataConfig.resetDebugOverride();
    BookingSyncService.resetSyncState();
    BookingSyncService.enableCloudWrites = true;
  });

  group('[C-04] Private Waitlist Sync & Hydration', () {
    test(
      'syncWaitlistToCloud writes ONLY to artists/{artistId}/private/waitlist and never to public artist_schedules or artists docs',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        const artistId = 'artist_private_wl_1';

        final entries = [
          WaitlistEntry(
            id: 'wl_1',
            clientName: 'Secret VIP Client',
            clientEmail: 'vip@example.com',
            clientPhone: '+15551234567',
            conceptDescription: 'Fine line botanical sleeve',
            status: WaitlistStatus.waiting,
            createdAt: DateTime(2026, 11, 1),
          ),
        ];

        await BookingSyncService.syncWaitlistToCloud(
          entries,
          artistId: artistId,
          firestore: fakeDb,
        );

        final privateDoc = await fakeDb
            .collection('artists')
            .doc(artistId)
            .collection('private')
            .doc('waitlist')
            .get();
        expect(privateDoc.exists, isTrue);
        expect(privateDoc.data()?['artistId'], artistId);
        final storedEntries = privateDoc.data()?['waitlistEntries'] as List?;
        expect(storedEntries, hasLength(1));
        expect(
          (storedEntries!.first as Map)['clientEmail'],
          'vip@example.com',
        );

        // Public docs must remain completely untouched
        final publicSchedule =
            await fakeDb.collection('artist_schedules').doc(artistId).get();
        expect(publicSchedule.exists, isFalse);

        final publicArtist =
            await fakeDb.collection('artists').doc(artistId).get();
        expect(publicArtist.exists, isFalse);

        expect(
          BookingSyncService.syncedPayloads.last['collection'],
          'artists/$artistId/private/waitlist',
        );
      },
    );

    test(
      'hydrateArtistDataFromCloud prefers artists/{artistId}/private/waitlist over legacy artist_schedules waitlistEntries',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        const artistId = 'artist_wl_priority';

        await fakeDb.collection('artist_schedules').doc(artistId).set({
          'artistId': artistId,
          'waitlistEntries': [
            {
              'id': 'wl_legacy',
              'clientName': 'Stale Legacy Client',
              'status': 'waiting',
              'createdAt': DateTime(2026, 1, 1).toIso8601String(),
            },
          ],
        });

        await fakeDb
            .collection('artists')
            .doc(artistId)
            .collection('private')
            .doc('waitlist')
            .set({
          'artistId': artistId,
          'waitlistEntries': [
            {
              'id': 'wl_private',
              'clientName': 'Authoritative Private Client',
              'clientEmail': 'private@example.com',
              'status': 'waiting',
              'createdAt': DateTime(2026, 11, 2).toIso8601String(),
            },
          ],
        });

        await BookingSyncService.hydrateArtistDataFromCloud(
          artistId,
          firestore: fakeDb,
        );

        expect(ArtistDashboardRepository.liveWaitlistEntries, hasLength(1));
        expect(
          ArtistDashboardRepository.liveWaitlistEntries.first.id,
          'wl_private',
        );
        expect(
          ArtistDashboardRepository.liveWaitlistEntries.first.clientName,
          'Authoritative Private Client',
        );
      },
    );

    test(
      'hydrateArtistDataFromCloud falls back to legacy artist_schedules waitlistEntries only when private/waitlist does not exist',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        const artistId = 'artist_wl_legacy_fallback';

        await fakeDb.collection('artist_schedules').doc(artistId).set({
          'artistId': artistId,
          'waitlistEntries': [
            {
              'id': 'wl_legacy_only',
              'clientName': 'Legacy Fallback Client',
              'status': 'waiting',
              'createdAt': DateTime(2026, 5, 1).toIso8601String(),
            },
          ],
        });

        await BookingSyncService.hydrateArtistDataFromCloud(
          artistId,
          firestore: fakeDb,
        );

        expect(ArtistDashboardRepository.liveWaitlistEntries, hasLength(1));
        expect(
          ArtistDashboardRepository.liveWaitlistEntries.first.id,
          'wl_legacy_only',
        );
      },
    );
  });

  group('[C-06] Custom Request Client Pricing Hygiene', () {
    const sampleRequest = BookingRequest(
      id: 'req_pricing_1',
      clientId: 'client_1',
      artistId: 'artist_1',
      clientName: 'Maya Lin',
      timeAgo: 'Just now',
      conceptDescription: 'Fineline crane on forearm',
      placement: 'Forearm',
      category: 'Fine Line',
      sketchImageUrl: '',
      estimatedPrice: 450,
      deposit: 110,
      artistName: 'Nova Ink',
    );

    test(
      'pending client submission omits authoritative deposit/estimatedPrice/durationMinutes and stores client hint fields',
      () async {
        final fakeDb = FakeFirebaseFirestore();

        await BookingSyncService.syncCustomRequestToCloud(
          sampleRequest,
          clientId: 'client_1',
          artistId: 'artist_1',
          status: 'pending',
          firestore: fakeDb,
        );

        final doc =
            await fakeDb.collection('custom_requests').doc('req_pricing_1').get();
        expect(doc.exists, isTrue);
        final data = doc.data()!;

        expect(data.containsKey('estimatedPrice'), isFalse);
        expect(data.containsKey('deposit'), isFalse);
        expect(data.containsKey('durationMinutes'), isFalse);
        expect(data.containsKey('artistQuotedAt'), isFalse);
        expect(data['clientEstimatedPrice'], 450);
        expect(data['clientSuggestedDeposit'], 110);
        expect(data['status'], 'pending');

        // BookingRequest.fromMap reads client hints cleanly when authoritative fields are absent
        final hydrated = BookingRequest.fromMap(data, doc.id);
        expect(hydrated.estimatedPrice, 450);
        expect(hydrated.deposit, 110);
      },
    );

    test(
      'artist quote/accept writes authoritative estimatedPrice, deposit, and artistQuotedAt',
      () async {
        final fakeDb = FakeFirebaseFirestore();

        await BookingSyncService.syncCustomRequestToCloud(
          sampleRequest.copyWith(estimatedPrice: 600, deposit: 150),
          clientId: 'client_1',
          artistId: 'artist_1',
          status: 'quoted',
          firestore: fakeDb,
        );

        final doc =
            await fakeDb.collection('custom_requests').doc('req_pricing_1').get();
        final data = doc.data()!;

        expect(data['estimatedPrice'], 600);
        expect(data['deposit'], 150);
        expect(data['artistQuotedAt'], isA<String>());
        expect((data['artistQuotedAt'] as String).isNotEmpty, isTrue);
        expect(data.containsKey('clientEstimatedPrice'), isFalse);
        expect(data.containsKey('clientSuggestedDeposit'), isFalse);

        // Authoritative fields take precedence over any legacy client hints
        final hydrated = BookingRequest.fromMap({
          ...data,
          'clientEstimatedPrice': 10,
          'clientSuggestedDeposit': 1,
        }, doc.id);
        expect(hydrated.estimatedPrice, 600);
        expect(hydrated.deposit, 150);
      },
    );

    test(
      'artist decline writes status declined without setting artistQuotedAt',
      () async {
        final fakeDb = FakeFirebaseFirestore();

        await BookingSyncService.syncCustomRequestToCloud(
          sampleRequest,
          clientId: 'client_1',
          artistId: 'artist_1',
          status: 'declined',
          firestore: fakeDb,
        );

        final doc =
            await fakeDb.collection('custom_requests').doc('req_pricing_1').get();
        final data = doc.data()!;
        expect(data['status'], 'declined');
        expect(data.containsKey('artistQuotedAt'), isFalse);
      },
    );
  });

  group('[H-06] Notifications Client Write Removal', () {
    test(
      'sendBookingNotification records in-memory notification and syncedPayloads without writing to Firestore',
      () {
        BookingSyncService.enableCloudWrites = true;

        final notif = BookingSyncService.sendBookingNotification(
          senderId: 'client_1',
          recipientId: 'artist_1',
          recipientName: 'Nova Ink',
          title: 'New Custom Request',
          body: 'Fine Line • Forearm',
          category: 'custom_request',
          appointmentId: 'req_1',
        );

        expect(BookingSyncService.sentNotifications, hasLength(1));
        expect(BookingSyncService.sentNotifications.first.id, notif.id);
        expect(
          BookingSyncService.syncedPayloads
              .where((p) => p['collection'] == 'notifications'),
          hasLength(1),
        );
      },
    );
  });

  group('[C-08] Account Deletion via deleteUserAccount Cloud Function', () {
    test(
      'live mode invokes deleteUserAccount callable, invalidates session, and signs out without direct client Firestore delete',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        const uid = 'uid_live_delete';
        await fakeDb.collection('users').doc(uid).set({
          'uid': uid,
          'free_bookings_remaining': 0,
        });

        final fakeUser = _FakeDeleteAuthUser(uid: uid);
        final fakeAuth = _FakeDeleteFirebaseAuth(fakeUser);
        final fakeFunctions = _FakeDeleteAccountFunctions();

        var invalidated = false;
        var signedOut = false;

        await AuthAccountLifecycle.deleteAccount(
          auth: fakeAuth,
          firestore: fakeDb,
          functions: fakeFunctions,
          invalidateSessionState: () => invalidated = true,
          signOut: () async => signedOut = true,
        );

        expect(fakeFunctions.calledNames, ['deleteUserAccount']);
        expect(invalidated, isTrue);
        expect(signedOut, isTrue);
        // Client must NOT directly delete users/{uid} or call user.delete()
        // when server-side deletion handles both atomically.
        expect(fakeUser.deleteCalled, isFalse);
        expect(
          (await fakeDb.collection('users').doc(uid).get()).exists,
          isTrue,
        );
      },
    );

    test(
      'AuthService.deleteAccount forwards injected FirebaseFunctions to deleteUserAccount and invalidates session once',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        const uid = 'uid_service_injected_fn';
        final fakeUser = _FakeDeleteAuthUser(uid: uid);
        final fakeAuth = _FakeDeleteFirebaseAuth(fakeUser);
        final fakeFunctions = _FakeDeleteAccountFunctions();

        final authService = AuthService(
          auth: fakeAuth,
          firestore: fakeDb,
          functions: fakeFunctions,
        );

        final epochBefore = AuthService.sessionEpoch;
        await authService.deleteAccount();

        expect(fakeFunctions.calledNames, ['deleteUserAccount']);
        expect(fakeUser.deleteCalled, isFalse);
        expect(AuthService.sessionEpoch, epochBefore + 1);
      },
    );

    test(
      'unauthenticated error from deleteUserAccount maps to RequiresRecentLoginException',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        final fakeUser = _FakeDeleteAuthUser(uid: 'uid_stale');
        final fakeAuth = _FakeDeleteFirebaseAuth(fakeUser);
        final fakeFunctions = _FakeDeleteAccountFunctions()
          ..exceptionToThrow = TestFunctionsException(
            code: 'unauthenticated',
            message: 'Must be signed in.',
          );

        await expectLater(
          AuthAccountLifecycle.deleteAccount(
            auth: fakeAuth,
            firestore: fakeDb,
            functions: fakeFunctions,
            invalidateSessionState: () {},
            signOut: () async {},
          ),
          throwsA(isA<RequiresRecentLoginException>()),
        );
      },
    );

    test(
      'unauthenticated error for anonymous guest does not map to RequiresRecentLoginException',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        final fakeUser = _FakeDeleteAuthUser(
          uid: 'uid_guest',
          isAnonymous: true,
        );
        final fakeAuth = _FakeDeleteFirebaseAuth(fakeUser);
        final fakeFunctions = _FakeDeleteAccountFunctions()
          ..exceptionToThrow = TestFunctionsException(
            code: 'unauthenticated',
            message: 'Guest sessions do not have a permanent account to delete.',
          );

        await expectLater(
          AuthAccountLifecycle.deleteAccount(
            auth: fakeAuth,
            firestore: fakeDb,
            functions: fakeFunctions,
            invalidateSessionState: () {},
            signOut: () async {},
          ),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              allOf(
                contains('Guest sessions'),
                isNot(contains('RequiresRecentLoginException')),
              ),
            ),
          ),
        );
      },
    );

    test(
      'FakeFirebaseFirestore test fallback deletes Firestore docs and calls user.delete() when functions is null',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        const uid = 'uid_test_fallback';
        await fakeDb.collection('users').doc(uid).set({'uid': uid});
        await fakeDb
            .collection('artists')
            .doc(uid)
            .collection('private')
            .doc('waitlist')
            .set({'waitlistEntries': []});
        await fakeDb.collection('artists').doc(uid).set({'id': uid});
        await fakeDb.collection('artist_schedules').doc(uid).set({'artistId': uid});

        final fakeUser = _FakeDeleteAuthUser(uid: uid);
        final fakeAuth = _FakeDeleteFirebaseAuth(fakeUser);
        var invalidated = false;

        await AuthAccountLifecycle.deleteAccount(
          auth: fakeAuth,
          firestore: fakeDb,
          invalidateSessionState: () => invalidated = true,
          signOut: () async {},
        );

        expect(fakeUser.deleteCalled, isTrue);
        expect(invalidated, isTrue);
        expect((await fakeDb.collection('users').doc(uid).get()).exists, isFalse);
        expect(
          (await fakeDb
                  .collection('artists')
                  .doc(uid)
                  .collection('private')
                  .doc('waitlist')
                  .get())
              .exists,
          isFalse,
        );
        expect((await fakeDb.collection('artists').doc(uid).get()).exists, isFalse);
        expect(
          (await fakeDb.collection('artist_schedules').doc(uid).get()).exists,
          isFalse,
        );
      },
    );
  });

  group('[C-08] Protected /users/{uid} Keys Hygiene', () {
    test(
      'syncUserToFirestore creates /users/{uid} without writing server-protected keys such as phoneVerified',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        final fakeUser = _FakeDeleteAuthUser(
          uid: 'uid_new_signup_1',
          email: 'newclient@example.com',
          displayName: 'New Client',
          isAnonymous: false,
        );

        await AuthAccountLifecycle.syncUserToFirestore(
          authUser: fakeUser,
          firestore: fakeDb,
          firestoreOverride: fakeDb,
          hasMockSession: true,
          role: 'client',
        );

        final doc =
            await fakeDb.collection('users').doc('uid_new_signup_1').get();
        expect(doc.exists, isTrue);
        final data = doc.data()!;
        expect(data['uid'], 'uid_new_signup_1');
        expect(data['email'], 'newclient@example.com');
        expect(data['role'], 'client');
        for (final forbidden in const [
          'phoneVerified',
          'roles',
          'isArtist',
          'claimsUpdatedAt',
          'free_bookings_remaining',
          'freeBookingsRemaining',
        ]) {
          expect(
            data.containsKey(forbidden),
            isFalse,
            reason: 'Client signup write must not include $forbidden',
          );
        }
      },
    );

    test(
      'UserRepository.upsertUserFields strips all server-protected keys before writing /users/{uid}',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        final repo = UserRepository(firestore: fakeDb);

        await repo.upsertUserFields(
          'uid_upsert_1',
          {
            'displayName': 'Updated Name',
            'phoneVerified': true,
            'roles': ['admin'],
            'isArtist': true,
            'claimsUpdatedAt': '2026-01-01',
            'free_bookings_remaining': 99,
            'freeBookingsRemaining': 99,
          },
          setClientRoleOnCreate: true,
        );

        final doc = await fakeDb.collection('users').doc('uid_upsert_1').get();
        expect(doc.exists, isTrue);
        final data = doc.data()!;
        expect(data['displayName'], 'Updated Name');
        expect(data['role'], 'client');
        for (final forbidden in const [
          'phoneVerified',
          'roles',
          'isArtist',
          'claimsUpdatedAt',
          'free_bookings_remaining',
          'freeBookingsRemaining',
        ]) {
          expect(
            data.containsKey(forbidden),
            isFalse,
            reason: 'upsertUserFields must strip $forbidden',
          );
        }
      },
    );
  });

  group('[Guest Lifecycle] Anonymous Guest Cleanup & TTL', () {
    test(
      'syncUserToFirestore writes a 30-day expiresAt timestamp for anonymous guests but not permanent users',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        final guestUser = _FakeDeleteAuthUser(
          uid: 'guest_ttl_1',
          email: '',
          displayName: null,
          isAnonymous: true,
        );
        final permUser = _FakeDeleteAuthUser(
          uid: 'perm_no_ttl_1',
          email: 'perm@example.com',
          displayName: 'Permanent User',
          isAnonymous: false,
        );

        await AuthAccountLifecycle.syncUserToFirestore(
          authUser: guestUser,
          firestore: fakeDb,
          firestoreOverride: fakeDb,
          hasMockSession: true,
        );
        await AuthAccountLifecycle.syncUserToFirestore(
          authUser: permUser,
          firestore: fakeDb,
          firestoreOverride: fakeDb,
          hasMockSession: true,
        );

        final guestDoc =
            await fakeDb.collection('users').doc('guest_ttl_1').get();
        expect(guestDoc.exists, isTrue);
        expect(guestDoc.data()?['isAnonymous'], isTrue);
        expect(guestDoc.data()?['expiresAt'], isNotNull);

        final permDoc =
            await fakeDb.collection('users').doc('perm_no_ttl_1').get();
        expect(permDoc.exists, isTrue);
        expect(permDoc.data()?['isAnonymous'], isFalse);
        expect(permDoc.data()?.containsKey('expiresAt'), isFalse);
      },
    );

    test(
      'cleanupGuestSession calls deleteGuestSession callable for anonymous users and skips permanent users',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        final fakeFunctions = _FakeDeleteAccountFunctions();

        final guestAuth = _FakeDeleteFirebaseAuth(
          _FakeDeleteAuthUser(
            uid: 'guest_signout_1',
            email: null,
            isAnonymous: true,
          ),
        );
        await AuthAccountLifecycle.cleanupGuestSession(
          auth: guestAuth,
          firestore: fakeDb,
          functions: fakeFunctions,
        );
        expect(fakeFunctions.calledNames, ['deleteGuestSession']);

        final permAuth = _FakeDeleteFirebaseAuth(
          _FakeDeleteAuthUser(
            uid: 'perm_signout_1',
            email: 'perm@example.com',
            isAnonymous: false,
          ),
        );
        await AuthAccountLifecycle.cleanupGuestSession(
          auth: permAuth,
          firestore: fakeDb,
          functions: fakeFunctions,
        );
        expect(fakeFunctions.calledNames, ['deleteGuestSession']);
      },
    );

    test(
      'cleanupGuestSession falls back to local FakeFirebaseFirestore and user.delete when no Functions double is provided',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        final guestUser = _FakeDeleteAuthUser(
          uid: 'guest_local_cleanup_1',
          email: null,
          isAnonymous: true,
        );
        await fakeDb.collection('users').doc(guestUser.uid).set({
          'uid': guestUser.uid,
          'isAnonymous': true,
        });

        await AuthAccountLifecycle.cleanupGuestSession(
          auth: _FakeDeleteFirebaseAuth(guestUser),
          firestore: fakeDb,
        );

        final doc =
            await fakeDb.collection('users').doc(guestUser.uid).get();
        expect(doc.exists, isFalse);
        expect(guestUser.deleteCalled, isTrue);
      },
    );

    test(
      'refreshGuestSessionExpiry slides expiresAt forward by 30 days for active guests and ignores permanent users',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        final initialExpiry = DateTime.utc(2026, 12, 15);
        final refreshedNow = DateTime.utc(2026, 12, 10);

        await fakeDb.collection('users').doc('guest_slide_1').set({
          'uid': 'guest_slide_1',
          'isAnonymous': true,
          'expiresAt': Timestamp.fromDate(initialExpiry),
        });
        await fakeDb.collection('users').doc('perm_slide_1').set({
          'uid': 'perm_slide_1',
          'isAnonymous': false,
        });

        await AuthAccountLifecycle.refreshGuestSessionExpiry(
          user: _FakeDeleteAuthUser(
            uid: 'guest_slide_1',
            email: null,
            isAnonymous: true,
          ),
          firestoreOverride: fakeDb,
          nowOverride: refreshedNow,
        );
        await AuthAccountLifecycle.refreshGuestSessionExpiry(
          user: _FakeDeleteAuthUser(
            uid: 'perm_slide_1',
            email: 'perm@example.com',
            isAnonymous: false,
          ),
          firestoreOverride: fakeDb,
          nowOverride: refreshedNow,
        );

        final guestSnap =
            await fakeDb.collection('users').doc('guest_slide_1').get();
        final updatedExpiry =
            (guestSnap.data()?['expiresAt'] as Timestamp).toDate().toUtc();
        expect(
          updatedExpiry,
          refreshedNow.add(AuthAccountLifecycle.guestSessionTtl),
        );

        final permSnap =
            await fakeDb.collection('users').doc('perm_slide_1').get();
        expect(permSnap.data()?.containsKey('expiresAt'), isFalse);
      },
    );

    test(
      'AuthService.signOut invokes deleteGuestSession for anonymous sessions but not permanent sessions',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        final guestFunctions = _FakeDeleteAccountFunctions();
        final guestAuth = _FakeDeleteFirebaseAuth(
          _FakeDeleteAuthUser(
            uid: 'guest_so_1',
            email: null,
            isAnonymous: true,
          ),
        );
        final guestService = AuthService(
          auth: guestAuth,
          firestore: fakeDb,
          functions: guestFunctions,
        );

        await guestService.signOut();
        expect(guestFunctions.calledNames, ['deleteGuestSession']);
        expect(guestAuth.signOutCalled, isTrue);

        final permFunctions = _FakeDeleteAccountFunctions();
        final permAuth = _FakeDeleteFirebaseAuth(
          _FakeDeleteAuthUser(
            uid: 'perm_so_1',
            email: 'perm@example.com',
            isAnonymous: false,
          ),
        );
        final permService = AuthService(
          auth: permAuth,
          firestore: fakeDb,
          functions: permFunctions,
        );

        await permService.signOut();
        expect(permFunctions.calledNames, isEmpty);
        expect(permAuth.signOutCalled, isTrue);
      },
    );

    test(
      'AuthService.completeSignInWithEmailLink cleans up abandoned guest session on email-already-in-use collision',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        final fakeFunctions = _FakeDeleteAccountFunctions();
        final collidingGuest = _FakeDeleteAuthUser(
          uid: 'guest_collision_1',
          email: null,
          isAnonymous: true,
          linkExceptionToThrow: FirebaseAuthException(
            code: 'email-already-in-use',
            message: 'Email already belongs to another account.',
          ),
        );
        final existingPermUser = _FakeDeleteAuthUser(
          uid: 'existing_perm_1',
          email: 'existing@example.com',
          isAnonymous: false,
        );
        final fakeAuth = _FakeDeleteFirebaseAuth(
          collidingGuest,
          signInWithEmailLinkUser: existingPermUser,
        );
        final authService = AuthService(
          auth: fakeAuth,
          firestore: fakeDb,
          functions: fakeFunctions,
        );

        final cred = await authService.completeSignInWithEmailLink(
          email: 'existing@example.com',
          emailLink:
              'https://flash-ink-app.firebaseapp.com/finishSignIn?mode=signIn&oobCode=test123',
        );

        expect(fakeFunctions.calledNames, ['deleteGuestSession']);
        expect(cred.user?.uid, 'existing_perm_1');
      },
    );
  });
}
