import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:flash_ink/core/mock/mock_data_config.dart';
import 'package:flash_ink/core/widgets/flash_bottom_nav_bar.dart';
import 'package:flash_ink/features/artist/presentation/screens/artist_profile_screen.dart';
import 'package:flash_ink/providers/app_providers.dart';
import 'package:flash_ink/repositories/artist_dashboard_repository.dart';
import 'package:flash_ink/screens/artist_dashboard/artist_account_screen.dart';
import 'package:flash_ink/screens/artist_dashboard/artist_dashboard_screen.dart';
import 'package:flash_ink/screens/browse_artists_screen.dart';
import 'package:flash_ink/screens/client_account_screen.dart';
import 'package:flash_ink/screens/main_feed_screen.dart';
import 'package:flash_ink/services/auth_service.dart';
import 'package:flash_ink/services/booking_sync_service.dart';
import 'package:flash_ink/services/notification_service.dart';
import 'package:flash_ink/widgets/flash_switch.dart';
import 'package:flash_ink/widgets/notifications_sheet.dart';

class _TestUser extends Fake implements User {
  @override
  final String uid;
  @override
  final String? email = 'user@flash.ink';
  @override
  final String? displayName;
  @override
  final String? photoURL = null;
  @override
  final String? phoneNumber = null;
  @override
  final bool isAnonymous;

  _TestUser({
    required this.uid,
    this.displayName = 'Test User',
    this.isAnonymous = false,
  });
}

class _TestAuthService extends AuthService {
  final _TestUser _user;

  _TestAuthService(this._user);

  @override
  User? get currentUser => _user;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await Firebase.initializeApp();
  });

  setUp(() {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.views.first.physicalSize =
        const Size(1080, 2400);
    binding.platformDispatcher.views.first.devicePixelRatio = 1.0;
  });

  tearDown(() async {
    NotificationService.lastTappedPayload.value = null;
    NotificationService.debugBadgeSyncHandler = null;
    await NotificationService.resetInMemoryState(clearBadge: false);
    BookingSyncService.resetSyncState();
    MockDataConfig.resetDebugOverride();
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.views.first.resetPhysicalSize();
    binding.platformDispatcher.views.first.resetDevicePixelRatio();
  });

  group('NotificationService unit tests', () {
    test('syncFcmTokenForUser and removeFcmTokenForUser update fcmTokens',
        () async {
      final fakeDb = FakeFirebaseFirestore();

      final synced1 = await NotificationService.syncFcmTokenForUser(
        'user_123',
        firestore: fakeDb,
        tokenOverride: 'token_abc',
      );
      expect(synced1, 'token_abc');

      await NotificationService.syncFcmTokenForUser(
        'user_123',
        firestore: fakeDb,
        tokenOverride: 'token_xyz',
      );

      var snap = await fakeDb.collection('users').doc('user_123').get();
      expect(
        List<String>.from(snap.data()?['fcmTokens'] as List),
        containsAll(['token_abc', 'token_xyz']),
      );

      await NotificationService.removeFcmTokenForUser(
        'user_123',
        firestore: fakeDb,
        tokenOverride: 'token_abc',
      );

      snap = await fakeDb.collection('users').doc('user_123').get();
      expect(
        List<String>.from(snap.data()?['fcmTokens'] as List),
        ['token_xyz'],
      );
    });

    test(
        'syncFcmTokenForCurrentUser syncs for signed-in user and skips null/anonymous users',
        () async {
      final fakeDb = FakeFirebaseFirestore();

      final signedInToken = await NotificationService.syncFcmTokenForCurrentUser(
        user: _TestUser(uid: 'signed_in_uid'),
        firestore: fakeDb,
        tokenOverride: 'cold_start_token',
      );
      expect(signedInToken, 'cold_start_token');

      final signedInSnap =
          await fakeDb.collection('users').doc('signed_in_uid').get();
      expect(
        List<String>.from(signedInSnap.data()?['fcmTokens'] as List),
        ['cold_start_token'],
      );

      final anonToken = await NotificationService.syncFcmTokenForCurrentUser(
        user: _TestUser(uid: 'anon_uid', isAnonymous: true),
        firestore: fakeDb,
        tokenOverride: 'anon_token',
      );
      expect(anonToken, isNull);
      final anonSnap = await fakeDb.collection('users').doc('anon_uid').get();
      expect(anonSnap.exists, isFalse);

      final nullToken = await NotificationService.syncFcmTokenForCurrentUser(
        user: null,
        firestore: fakeDb,
        tokenOverride: 'null_token',
      );
      expect(nullToken, isNull);
    });

    test('updatePreference and loadPreferences persist and restore values',
        () async {
      final fakeDb = FakeFirebaseFirestore();

      final initial = await NotificationService.loadPreferences(
        'user_456',
        firestore: fakeDb,
      );
      expect(initial.flashDropAlerts, isTrue);
      expect(initial.booksOpenAlerts, isTrue);
      expect(initial.bookingAlerts, isTrue);

      await NotificationService.updatePreference(
        'user_456',
        key: 'flashDropAlerts',
        value: false,
        firestore: fakeDb,
      );
      await NotificationService.updatePreference(
        'user_456',
        key: 'booksOpenAlerts',
        value: false,
        firestore: fakeDb,
      );
      await NotificationService.updatePreference(
        'user_456',
        key: 'reminderAlerts',
        value: false,
        firestore: fakeDb,
      );

      final loaded = await NotificationService.loadPreferences(
        'user_456',
        firestore: fakeDb,
      );
      expect(loaded.flashDropAlerts, isFalse);
      expect(loaded.booksOpenAlerts, isFalse);
      expect(loaded.bookingReminders, isTrue);
      expect(loaded.artistMessages, isTrue);
      expect(loaded.bookingAlerts, isTrue);
      expect(loaded.reminderAlerts, isFalse);
      expect(loaded.clientMessages, isTrue);
    });

    test(
        'loadPreferences honors onboarding notificationsEnabled=false unless explicitly enabled',
        () async {
      final fakeDb = FakeFirebaseFirestore();
      await fakeDb.collection('users').doc('user_opt_out').set({
        'uid': 'user_opt_out',
        'notificationsEnabled': false,
      });

      final optOutPrefs = await NotificationService.loadPreferences(
        'user_opt_out',
        firestore: fakeDb,
      );
      expect(optOutPrefs.flashDropAlerts, isFalse);
      expect(optOutPrefs.booksOpenAlerts, isFalse);
      expect(optOutPrefs.bookingReminders, isFalse);
      expect(optOutPrefs.artistMessages, isFalse);

      await NotificationService.updatePreference(
        'user_opt_out',
        key: 'booksOpenAlerts',
        value: true,
        firestore: fakeDb,
      );

      final updatedPrefs = await NotificationService.loadPreferences(
        'user_opt_out',
        firestore: fakeDb,
      );
      expect(updatedPrefs.booksOpenAlerts, isTrue);
      expect(updatedPrefs.flashDropAlerts, isFalse);
      expect(updatedPrefs.artistMessages, isFalse);
    });

    test(
        'ArtistDashboardRepository clears earlyAccessEndsAt and propagates notifyWaitlistOnPublic',
        () {
      ArtistDashboardRepository.sendEarlyAccessToWaitlist(hours: 48);
      expect(ArtistDashboardRepository.booksSchedule.isBooksOpen, isTrue);
      expect(ArtistDashboardRepository.booksSchedule.isEarlyAccessOnly, isTrue);
      expect(
        ArtistDashboardRepository.booksSchedule.earlyAccessEndsAt,
        isNotNull,
      );

      ArtistDashboardRepository.openBooksPublicly(notifyWaitlist: false);
      expect(ArtistDashboardRepository.booksSchedule.isBooksOpen, isTrue);
      expect(ArtistDashboardRepository.booksSchedule.isEarlyAccessOnly, isFalse);
      expect(ArtistDashboardRepository.booksSchedule.earlyAccessEndsAt, isNull);
      expect(
        ArtistDashboardRepository.booksSchedule.notifyWaitlistOnPublic,
        isFalse,
      );

      ArtistDashboardRepository.closeBooks();
      expect(ArtistDashboardRepository.booksSchedule.isBooksOpen, isFalse);
      expect(ArtistDashboardRepository.booksSchedule.isEarlyAccessOnly, isFalse);
      expect(ArtistDashboardRepository.booksSchedule.earlyAccessEndsAt, isNull);
      expect(
        ArtistDashboardRepository.booksSchedule.notifyWaitlistOnPublic,
        isTrue,
      );
    });

    test('syncFollowedArtist adds and removes artist IDs in followedArtistIds',
        () async {
      final fakeDb = FakeFirebaseFirestore();

      await NotificationService.syncFollowedArtist(
        'user_follow_1',
        artistId: 'artist_1',
        isFollowed: true,
        firestore: fakeDb,
      );
      await NotificationService.syncFollowedArtist(
        'user_follow_1',
        artistId: 'artist_2',
        isFollowed: true,
        firestore: fakeDb,
      );

      var snap = await fakeDb.collection('users').doc('user_follow_1').get();
      expect(
        List<String>.from(snap.data()?['followedArtistIds'] as List),
        containsAll(['artist_1', 'artist_2']),
      );

      await NotificationService.syncFollowedArtist(
        'user_follow_1',
        artistId: 'artist_1',
        isFollowed: false,
        firestore: fakeDb,
      );

      snap = await fakeDb.collection('users').doc('user_follow_1').get();
      expect(
        List<String>.from(snap.data()?['followedArtistIds'] as List),
        ['artist_2'],
      );
    });
  });

  group('Account screen notification preference persistence', () {
    testWidgets(
      'ClientAccountScreen persists Flash Drop Alerts toggle and restores on reload',
      (WidgetTester tester) async {
        final fakeDb = FakeFirebaseFirestore();
        const uid = 'client_pref_uid';
        await fakeDb.collection('users').doc(uid).set({
          'uid': uid,
          'username': 'collector_one',
          'email': 'collector@flash.ink',
        });
        final fakeAuth = _TestAuthService(_TestUser(uid: uid));

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: ClientAccountScreen(
                authService: fakeAuth,
                firestore: fakeDb,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final flashDropTile = find.ancestor(
          of: find.text('Flash Drop Alerts'),
          matching: find.byType(ListTile),
        );
        final flashDropSwitchFinder = find.descendant(
          of: flashDropTile,
          matching: find.byType(FlashSwitch),
        );

        await tester.ensureVisible(flashDropSwitchFinder);
        await tester.pumpAndSettle();

        expect(
          tester.widget<FlashSwitch>(flashDropSwitchFinder).value,
          isTrue,
        );

        await tester.tap(flashDropSwitchFinder);
        await tester.pumpAndSettle();

        final docSnap = await fakeDb.collection('users').doc(uid).get();
        final prefs = Map<String, dynamic>.from(
          docSnap.data()?['notificationPreferences'] as Map,
        );
        expect(prefs['flashDropAlerts'], isFalse);

        // Unmount and reload the screen to verify restored state
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: ClientAccountScreen(
                authService: fakeAuth,
                firestore: fakeDb,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final reloadedSwitchFinder = find.descendant(
          of: find.ancestor(
            of: find.text('Flash Drop Alerts'),
            matching: find.byType(ListTile),
          ),
          matching: find.byType(FlashSwitch),
        );
        expect(
          tester.widget<FlashSwitch>(reloadedSwitchFinder).value,
          isFalse,
        );
      },
    );

    testWidgets(
      'ClientAccountScreen persists Books Open Alerts toggle and restores on reload',
      (WidgetTester tester) async {
        final fakeDb = FakeFirebaseFirestore();
        const uid = 'client_books_pref_uid';
        await fakeDb.collection('users').doc(uid).set({
          'uid': uid,
          'username': 'collector_books',
          'email': 'books@flash.ink',
        });
        final fakeAuth = _TestAuthService(_TestUser(uid: uid));

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: ClientAccountScreen(
                authService: fakeAuth,
                firestore: fakeDb,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final booksOpenTile = find.ancestor(
          of: find.text('Books Open Alerts'),
          matching: find.byType(ListTile),
        );
        final booksOpenSwitchFinder = find.descendant(
          of: booksOpenTile,
          matching: find.byType(FlashSwitch),
        );

        await tester.ensureVisible(booksOpenSwitchFinder);
        await tester.pumpAndSettle();

        expect(
          tester.widget<FlashSwitch>(booksOpenSwitchFinder).value,
          isTrue,
        );

        await tester.tap(booksOpenSwitchFinder);
        await tester.pumpAndSettle();

        final docSnap = await fakeDb.collection('users').doc(uid).get();
        final prefs = Map<String, dynamic>.from(
          docSnap.data()?['notificationPreferences'] as Map,
        );
        expect(prefs['booksOpenAlerts'], isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: ClientAccountScreen(
                authService: fakeAuth,
                firestore: fakeDb,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final reloadedSwitchFinder = find.descendant(
          of: find.ancestor(
            of: find.text('Books Open Alerts'),
            matching: find.byType(ListTile),
          ),
          matching: find.byType(FlashSwitch),
        );
        expect(
          tester.widget<FlashSwitch>(reloadedSwitchFinder).value,
          isFalse,
        );
      },
    );

    testWidgets(
      'ArtistAccountScreen persists New Booking Requests toggle and restores on reload',
      (WidgetTester tester) async {
        final fakeDb = FakeFirebaseFirestore();
        const uid = 'artist_pref_uid';
        await fakeDb.collection('users').doc(uid).set({
          'uid': uid,
          'email': 'artist@flash.ink',
          'role': 'artist',
        });
        await fakeDb.collection('artists').doc(uid).set({
          'id': uid,
          'name': 'OddMaree',
          'username': 'oddmaree',
          'bio': 'Illustrative blackwork',
          'location': 'Portland, OR',
        });
        final fakeAuth = _TestAuthService(
          _TestUser(uid: uid, displayName: 'OddMaree'),
        );

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: ArtistAccountScreen(
                authService: fakeAuth,
                firestore: fakeDb,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final bookingAlertsTile = find.ancestor(
          of: find.text('New Booking Requests'),
          matching: find.byType(ListTile),
        );
        final bookingAlertsSwitchFinder = find.descendant(
          of: bookingAlertsTile,
          matching: find.byType(FlashSwitch),
        );

        await tester.ensureVisible(bookingAlertsSwitchFinder);
        await tester.pumpAndSettle();

        expect(
          tester.widget<FlashSwitch>(bookingAlertsSwitchFinder).value,
          isTrue,
        );

        await tester.tap(bookingAlertsSwitchFinder);
        await tester.pumpAndSettle();

        final docSnap = await fakeDb.collection('users').doc(uid).get();
        final prefs = Map<String, dynamic>.from(
          docSnap.data()?['notificationPreferences'] as Map,
        );
        expect(prefs['bookingAlerts'], isFalse);

        // Unmount and reload the screen to verify restored state
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: ArtistAccountScreen(
                authService: fakeAuth,
                firestore: fakeDb,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final reloadedSwitchFinder = find.descendant(
          of: find.ancestor(
            of: find.text('New Booking Requests'),
            matching: find.byType(ListTile),
          ),
          matching: find.byType(FlashSwitch),
        );
        expect(
          tester.widget<FlashSwitch>(reloadedSwitchFinder).value,
          isFalse,
        );
      },
    );
  });

  group('Notification tap deep-linking', () {
    testWidgets(
      'MainFeedScreen switches tabs when NotificationService.lastTappedPayload changes and clears payload',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: MainFeedScreen(),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.widget<FlashBottomNavBar>(find.byType(FlashBottomNavBar)).currentIndex,
          0,
        );

        NotificationService.lastTappedPayload.value = const {
          'category': 'artist_message',
          'threadId': 'thread_123',
        };
        await tester.pumpAndSettle();
        expect(
          tester.widget<FlashBottomNavBar>(find.byType(FlashBottomNavBar)).currentIndex,
          4,
        );
        expect(NotificationService.lastTappedPayload.value, isNull);

        NotificationService.lastTappedPayload.value = const {
          'category': 'flash_drop',
          'artistId': 'artist_abc',
        };
        await tester.pumpAndSettle();
        expect(
          tester.widget<FlashBottomNavBar>(find.byType(FlashBottomNavBar)).currentIndex,
          1,
        );
        expect(NotificationService.lastTappedPayload.value, isNull);

        NotificationService.lastTappedPayload.value = const {
          'category': 'booking_confirmed',
          'appointmentId': 'apt_789',
        };
        await tester.pumpAndSettle();
        expect(
          tester.widget<FlashBottomNavBar>(find.byType(FlashBottomNavBar)).currentIndex,
          3,
        );
        expect(NotificationService.lastTappedPayload.value, isNull);
      },
    );

    testWidgets(
      'MainFeedScreen opens ArtistProfileScreen when tapping books_open or books_early_access notification',
      (WidgetTester tester) async {
        final fakeDb = FakeFirebaseFirestore();
        await fakeDb.collection('artists').doc('artist_books_1').set({
          'id': 'artist_books_1',
          'name': 'Maya Lin',
          'username': 'mayalin',
          'bio': 'Fine line floral & botanicals',
          'location': 'Los Angeles, CA',
          'styles': ['Fine Line'],
          'isBooksOpen': true,
          'profileCompleted': true,
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              firebaseFirestoreProvider.overrideWithValue(fakeDb),
            ],
            child: const MaterialApp(
              home: MainFeedScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        NotificationService.lastTappedPayload.value = const {
          'category': 'books_early_access',
          'artistId': 'artist_books_1',
        };
        await tester.pumpAndSettle();

        expect(NotificationService.lastTappedPayload.value, isNull);
        final profileFinder = find.byType(ArtistProfileScreen);
        expect(profileFinder, findsOneWidget);
        final profileWidget = tester.widget<ArtistProfileScreen>(profileFinder);
        expect(profileWidget.artist.id, 'artist_books_1');
        expect(profileWidget.isVipEarlyAccess, isTrue);
      },
    );

    testWidgets(
      'ArtistDashboardScreen opens followed ArtistProfileScreen for dual-role user tapping books_open notification',
      (WidgetTester tester) async {
        final fakeDb = FakeFirebaseFirestore();
        await fakeDb.collection('artists').doc('followed_artist_99').set({
          'id': 'followed_artist_99',
          'name': 'Kai Tanaka',
          'username': 'kaitanaka',
          'bio': 'Japanese traditional irezumi',
          'location': 'Seattle, WA',
          'styles': ['Japanese'],
          'isBooksOpen': true,
          'profileCompleted': true,
        });

        final fakeAuth = _TestAuthService(_TestUser(uid: 'dual_role_artist_1'));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              firebaseFirestoreProvider.overrideWithValue(fakeDb),
            ],
            child: MaterialApp(
              home: ArtistDashboardScreen(authService: fakeAuth),
            ),
          ),
        );
        await tester.pumpAndSettle();

        NotificationService.lastTappedPayload.value = const {
          'category': 'books_open',
          'artistId': 'followed_artist_99',
        };
        await tester.pumpAndSettle();

        expect(NotificationService.lastTappedPayload.value, isNull);
        final profileFinder = find.byType(ArtistProfileScreen);
        expect(profileFinder, findsOneWidget);
        final profileWidget = tester.widget<ArtistProfileScreen>(profileFinder);
        expect(profileWidget.artist.id, 'followed_artist_99');
        expect(profileWidget.isVipEarlyAccess, isFalse);
      },
    );
  });

  group('App icon badge sync & notification bell UI', () {
    test(
      'bindNotificationsForUser clears app badge to 0 when user has no active or only read notifications',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        final badgeCalls = <(int, bool)>[];
        NotificationService.debugBadgeSyncHandler =
            (count, {required clearDelivered}) async {
          badgeCalls.add((count, clearDelivered));
        };

        await NotificationService.bindNotificationsForUser(
          'user_no_notifs',
          firestore: fakeDb,
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(NotificationService.unreadCountNotifier.value, 0);
        expect(NotificationService.notificationsNotifier.value, isEmpty);
        expect(badgeCalls, isNotEmpty);
        expect(badgeCalls.last, (0, true));

        await fakeDb.collection('notifications').doc('read_only_1').set({
          'id': 'read_only_1',
          'recipientId': 'user_no_notifs',
          'senderId': 'artist_1',
          'title': 'Booking Confirmed',
          'body': 'See you Friday',
          'category': 'booking_confirmed',
          'isRead': true,
          'createdAt': DateTime.now().toIso8601String(),
        });
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(NotificationService.notificationsNotifier.value.length, 1);
        expect(NotificationService.unreadCountNotifier.value, 0);
        expect(badgeCalls.last, (0, true));
      },
    );

    test(
      'bindNotificationsForUser syncs unread count and markAsRead/markAllAsRead clear app badge to 0',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        final badgeCalls = <(int, bool)>[];
        NotificationService.debugBadgeSyncHandler =
            (count, {required clearDelivered}) async {
          badgeCalls.add((count, clearDelivered));
        };

        await fakeDb.collection('notifications').doc('n1').set({
          'id': 'n1',
          'recipientId': 'user_active_1',
          'senderId': 'artist_1',
          'title': 'New Flash Drop',
          'body': 'Rose flash is live',
          'category': 'flash_drop',
          'isRead': false,
          'createdAt': '2026-12-21T10:00:00.000Z',
        });
        await fakeDb.collection('notifications').doc('n2').set({
          'id': 'n2',
          'recipientId': 'user_active_1',
          'senderId': 'artist_2',
          'title': 'Books Open',
          'body': 'January slots open now',
          'category': 'books_open',
          'isRead': false,
          'createdAt': '2026-12-21T11:00:00.000Z',
        });
        await fakeDb.collection('notifications').doc('n3').set({
          'id': 'n3',
          'recipientId': 'user_active_1',
          'senderId': 'artist_3',
          'title': 'Earlier Alert',
          'body': 'Already read',
          'category': 'booking_confirmed',
          'isRead': true,
          'createdAt': '2026-12-21T09:00:00.000Z',
        });

        await NotificationService.bindNotificationsForUser(
          'user_active_1',
          firestore: fakeDb,
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(NotificationService.unreadCountNotifier.value, 2);
        expect(badgeCalls.last, (2, false));

        await NotificationService.markAsRead('n1', firestore: fakeDb);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(NotificationService.unreadCountNotifier.value, 1);
        expect(badgeCalls.last, (1, false));
        final n1Doc = await fakeDb.collection('notifications').doc('n1').get();
        expect(n1Doc.data()?['isRead'], isTrue);
        expect(n1Doc.data()?['readAt'], isNotNull);
        expect(n1Doc.data()?['updatedAt'], isNotNull);

        await NotificationService.markAllAsRead(firestore: fakeDb);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(NotificationService.unreadCountNotifier.value, 0);
        expect(badgeCalls.last, (0, true));
        final n2Doc = await fakeDb.collection('notifications').doc('n2').get();
        expect(n2Doc.data()?['isRead'], isTrue);
      },
    );

    test(
      'resetInMemoryState clears active notifications and resets app badge to 0',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        final badgeCalls = <(int, bool)>[];
        NotificationService.debugBadgeSyncHandler =
            (count, {required clearDelivered}) async {
          badgeCalls.add((count, clearDelivered));
        };

        await fakeDb.collection('notifications').doc('n_reset').set({
          'id': 'n_reset',
          'recipientId': 'user_reset_1',
          'senderId': 'artist_1',
          'title': 'Reminder',
          'body': 'Appointment tomorrow',
          'category': 'client_reminder',
          'isRead': false,
          'createdAt': DateTime.now().toIso8601String(),
        });

        await NotificationService.bindNotificationsForUser(
          'user_reset_1',
          firestore: fakeDb,
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(NotificationService.unreadCountNotifier.value, 1);

        await NotificationService.resetInMemoryState(clearBadge: true);
        expect(NotificationService.notificationsNotifier.value, isEmpty);
        expect(NotificationService.unreadCountNotifier.value, 0);
        expect(badgeCalls.last, (0, true));
      },
    );

    testWidgets(
      'BrowseArtistsScreen renders notification bell strictly left of user account avatar',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: BrowseArtistsScreen(
                authService: _TestAuthService(_TestUser(uid: 'client_feed_1')),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final bellFinder = find.byKey(const Key('feed_notifications_button'));
        final avatarFinder = find.byKey(const Key('client_avatar_button'));
        expect(bellFinder, findsOneWidget);
        expect(avatarFinder, findsOneWidget);

        final bellRect = tester.getRect(bellFinder);
        final avatarRect = tester.getRect(avatarFinder);
        expect(bellRect.right, lessThanOrEqualTo(avatarRect.left));
        expect(bellRect.center.dx, lessThan(avatarRect.center.dx));
      },
    );

    testWidgets(
      'ArtistDashboardScreen renders notification bell strictly left of artist account avatar',
      (WidgetTester tester) async {
        MockDataConfig.debugOverride = true;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: ArtistDashboardScreen(
                authService: _TestAuthService(_TestUser(uid: 'artist_dash_1')),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final bellFinder = find.byKey(
          const Key('dashboard_notifications_button'),
        );
        final avatarFinder = find.byKey(const Key('artist_avatar_button'));
        expect(bellFinder, findsOneWidget);
        expect(avatarFinder, findsOneWidget);

        final bellRect = tester.getRect(bellFinder);
        final avatarRect = tester.getRect(avatarFinder);
        expect(bellRect.right, lessThanOrEqualTo(avatarRect.left));
        expect(bellRect.center.dx, lessThan(avatarRect.center.dx));
      },
    );

    testWidgets(
      'Tapping notification bell opens NotificationsSheet and Mark all read clears bell and app badge',
      (WidgetTester tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final badgeCalls = <(int, bool)>[];
        NotificationService.debugBadgeSyncHandler =
            (count, {required clearDelivered}) async {
          badgeCalls.add((count, clearDelivered));
        };

        await fakeDb.collection('notifications').doc('sheet_n1').set({
          'id': 'sheet_n1',
          'recipientId': 'client_sheet_1',
          'senderId': 'artist_1',
          'title': 'Booking Confirmed',
          'body': 'Your session is confirmed for Friday.',
          'category': 'booking_confirmed',
          'isRead': false,
          'createdAt': DateTime.now().toIso8601String(),
        });
        await fakeDb.collection('notifications').doc('sheet_n2').set({
          'id': 'sheet_n2',
          'recipientId': 'client_sheet_1',
          'senderId': 'artist_2',
          'title': 'New Flash Drop',
          'body': 'Check out new botanical flash.',
          'category': 'flash_drop',
          'isRead': false,
          'createdAt': DateTime.now()
              .subtract(const Duration(minutes: 5))
              .toIso8601String(),
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              firebaseFirestoreProvider.overrideWithValue(fakeDb),
              activeUidProvider.overrideWithValue('client_sheet_1'),
            ],
            child: MaterialApp(
              home: MainFeedScreen(
                authService: _TestAuthService(_TestUser(uid: 'client_sheet_1')),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final bellFinder = find.byKey(const Key('feed_notifications_button'));
        expect(bellFinder, findsOneWidget);
        expect(
          find.descendant(of: bellFinder, matching: find.text('2')),
          findsOneWidget,
        );
        expect(badgeCalls.last, (2, false));

        await tester.tap(bellFinder);
        await tester.pumpAndSettle();

        expect(find.byType(NotificationsSheet), findsOneWidget);
        expect(find.text('Booking Confirmed'), findsOneWidget);
        expect(find.text('New Flash Drop'), findsOneWidget);

        await tester.tap(find.byKey(const Key('notifications_mark_all_read')));
        await tester.pumpAndSettle();

        expect(find.text('All caught up'), findsOneWidget);
        expect(NotificationService.unreadCountNotifier.value, 0);
        expect(badgeCalls.last, (0, true));
        expect(
          find.descendant(of: bellFinder, matching: find.text('2')),
          findsNothing,
        );

        // Drain the 3-second hydration timeouts started by MainFeedScreen/MessagesScreen.
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets(
      'NotificationsSheet displays empty state when user has zero notifications',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: BrowseArtistsScreen(
                authService: _TestAuthService(_TestUser(uid: 'empty_client_1')),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('feed_notifications_button')));
        await tester.pumpAndSettle();

        expect(find.byType(NotificationsSheet), findsOneWidget);
        expect(find.text('No notifications yet'), findsOneWidget);
        expect(find.byKey(const Key('notifications_mark_all_read')), findsNothing);
      },
    );
  });
}
