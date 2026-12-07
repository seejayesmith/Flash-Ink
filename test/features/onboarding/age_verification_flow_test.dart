import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:flash_ink/features/onboarding/shared/age_denied_screen.dart';
import 'package:flash_ink/features/onboarding/shared/age_verification_screen.dart';
import 'package:flash_ink/screens/artist_onboarding/artist_info_screen.dart';
import 'package:flash_ink/screens/auth_routing.dart';
import 'package:flash_ink/screens/main_feed_screen.dart';
import 'package:flash_ink/screens/profile_setup_screen.dart';
import 'package:flash_ink/services/auth_service.dart';

class _AgeGateFakeUser extends Fake implements User {
  @override
  final String uid;
  @override
  final String? email;
  @override
  final bool emailVerified = true;
  @override
  final bool isAnonymous;
  @override
  final String? displayName = 'Flash Collector';
  @override
  final String? phoneNumber = null;
  @override
  final List<UserInfo> providerData = const [];

  _AgeGateFakeUser({
    required this.uid,
    this.email = 'user@flash.ink',
    this.isAnonymous = false,
  });
}

class _AgeGateFakeAuthService extends AuthService {
  User? _user;
  int signOutCallCount = 0;

  _AgeGateFakeAuthService({User? user}) {
    _user = user;
  }

  @override
  User? get currentUser => _user;

  @override
  Future<String> getVerifiedRole({
    User? user,
    bool forceRefresh = false,
  }) async =>
      'client';

  @override
  Future<void> signOut() async {
    signOutCallCount += 1;
    _user = null;
  }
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

  tearDown(() {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.views.first.resetPhysicalSize();
    binding.platformDispatcher.views.first.resetDevicePixelRatio();
  });

  group('18+ DOB Age Gate & Access Denial Flow', () {
    testWidgets(
      'New client without DOB is routed to AgeVerificationScreen, and 18+ DOB proceeds to ProfileSetupScreen',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final mockUser = _AgeGateFakeUser(uid: 'new_client_adult');
        final fakeAuth = _AgeGateFakeAuthService(user: mockUser);

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  AuthRouting.routeUserAfterAuth(
                    context,
                    mockUser,
                    defaultRole: 'client',
                    authService: fakeAuth,
                    firestore: fakeDb,
                  );
                },
                child: const Text('Start'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Start'));
        await tester.pumpAndSettle();

        expect(find.byType(AgeVerificationScreen), findsOneWidget);
        expect(find.text('Verify your age'), findsOneWidget);

        // Enter an invalid calendar date first -> inline error, stays on screen
        await tester.enterText(find.byKey(const Key('dob_month_field')), '02');
        await tester.enterText(find.byKey(const Key('dob_day_field')), '30');
        await tester.enterText(find.byKey(const Key('dob_year_field')), '1998');
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('dob_error_text')), findsOneWidget);
        expect(find.byType(AgeVerificationScreen), findsOneWidget);

        // Enter a valid 18+ DOB
        await tester.enterText(find.byKey(const Key('dob_month_field')), '04');
        await tester.enterText(find.byKey(const Key('dob_day_field')), '19');
        await tester.enterText(find.byKey(const Key('dob_year_field')), '1998');
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        // Proceeds to client ProfileSetupScreen & persists verified DOB
        expect(find.byType(ProfileSetupScreen), findsOneWidget);
        final doc = await fakeDb.collection('users').doc(mockUser.uid).get();
        expect(doc.data()?['ageVerified'], isTrue);
        expect(doc.data()?['ageBlocked'], isFalse);
        expect(doc.data()?['dateOfBirth'], '1998-04-19');
      },
    );

    testWidgets(
      'New artist enters 18+ DOB and proceeds to ArtistInfoScreen',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final mockUser = _AgeGateFakeUser(uid: 'new_artist_adult');
        final fakeAuth = _AgeGateFakeAuthService(user: mockUser);

        await tester.pumpWidget(
          MaterialApp(
            home: AgeVerificationScreen(
              user: mockUser,
              defaultRole: 'artist',
              authService: fakeAuth,
              firestore: fakeDb,
              nowProvider: () => DateTime(2026, 12, 5),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(const Key('dob_month_field')), '08');
        await tester.enterText(find.byKey(const Key('dob_day_field')), '12');
        await tester.enterText(find.byKey(const Key('dob_year_field')), '1995');
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        expect(find.byType(ArtistInfoScreen), findsOneWidget);
      },
    );

    testWidgets(
      'Under-18 DOB prompts confirmation first; tapping Edit date lets user correct typo without blocking',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final mockUser = _AgeGateFakeUser(uid: 'adult_typo_user');
        final fakeAuth = _AgeGateFakeAuthService(user: mockUser);

        await tester.pumpWidget(
          MaterialApp(
            home: AgeVerificationScreen(
              user: mockUser,
              defaultRole: 'client',
              authService: fakeAuth,
              firestore: fakeDb,
              nowProvider: () => DateTime(2026, 12, 5),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Accidentally enters 2016 instead of 1996
        await tester.enterText(find.byKey(const Key('dob_month_field')), '04');
        await tester.enterText(find.byKey(const Key('dob_day_field')), '19');
        await tester.enterText(find.byKey(const Key('dob_year_field')), '2016');
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        // Confirmation dialog appears with readable date
        expect(find.byKey(const Key('dob_underage_confirm_dialog')), findsOneWidget);
        expect(find.textContaining('April 19, 2016'), findsOneWidget);

        // Tap Edit date -> stays on AgeVerificationScreen, not blocked or signed out
        await tester.tap(find.byKey(const Key('dob_confirm_edit_button')));
        await tester.pumpAndSettle();

        expect(find.byType(AgeVerificationScreen), findsOneWidget);
        expect(find.byType(AgeDeniedScreen), findsNothing);
        expect(fakeAuth.signOutCallCount, 0);
        final docBeforeFix =
            await fakeDb.collection('users').doc(mockUser.uid).get();
        expect(docBeforeFix.exists, isFalse);

        // Fix year to 1996 -> proceeds cleanly to ProfileSetupScreen
        await tester.enterText(find.byKey(const Key('dob_year_field')), '1996');
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        expect(find.byType(ProfileSetupScreen), findsOneWidget);
        final docAfterFix =
            await fakeDb.collection('users').doc(mockUser.uid).get();
        expect(docAfterFix.data()?['ageVerified'], isTrue);
        expect(docAfterFix.data()?['dateOfBirth'], '1996-04-19');
      },
    );

    testWidgets(
      'Under-18 DOB confirmed in dialog flags account as ageBlocked, signs user out, and shows AgeDeniedScreen',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final mockUser = _AgeGateFakeUser(uid: 'underage_user_1');
        final fakeAuth = _AgeGateFakeAuthService(user: mockUser);

        await tester.pumpWidget(
          MaterialApp(
            home: AgeVerificationScreen(
              user: mockUser,
              defaultRole: 'client',
              authService: fakeAuth,
              firestore: fakeDb,
              nowProvider: () => DateTime(2026, 12, 5),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Born Dec 6, 2008 -> 17 years old on Dec 5, 2026
        await tester.enterText(find.byKey(const Key('dob_month_field')), '12');
        await tester.enterText(find.byKey(const Key('dob_day_field')), '06');
        await tester.enterText(find.byKey(const Key('dob_year_field')), '2008');
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        // Confirmation dialog appears; user taps Confirm
        expect(find.byKey(const Key('dob_underage_confirm_dialog')), findsOneWidget);
        expect(find.textContaining('December 6, 2008'), findsOneWidget);
        await tester.tap(find.byKey(const Key('dob_confirm_submit_button')));
        await tester.pumpAndSettle();

        expect(find.byType(AgeDeniedScreen), findsOneWidget);
        expect(find.byKey(const Key('age_denied_title')), findsOneWidget);
        expect(fakeAuth.signOutCallCount, 1);

        final doc = await fakeDb.collection('users').doc(mockUser.uid).get();
        expect(doc.data()?['ageBlocked'], isTrue);
        expect(doc.data()?['ageVerified'], isFalse);
      },
    );

    testWidgets(
      'Previously ageBlocked account is immediately signed out and routed to AgeDeniedScreen on re-sign-in',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final mockUser = _AgeGateFakeUser(uid: 'previously_blocked_user');
        final fakeAuth = _AgeGateFakeAuthService(user: mockUser);

        await fakeDb.collection('users').doc(mockUser.uid).set({
          'uid': mockUser.uid,
          'role': 'client',
          'ageBlocked': true,
          'ageVerified': false,
          'dateOfBirth': '2010-05-01',
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  AuthRouting.routeUserAfterAuth(
                    context,
                    mockUser,
                    defaultRole: 'client',
                    authService: fakeAuth,
                    firestore: fakeDb,
                  );
                },
                child: const Text('Re-Sign-In'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Re-Sign-In'));
        await tester.pumpAndSettle();

        expect(find.byType(AgeDeniedScreen), findsOneWidget);
        expect(fakeAuth.signOutCallCount, 1);
      },
    );

    testWidgets(
      'Existing completed user without DOB is prompted once, then routed straight to MainFeedScreen',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final mockUser = _AgeGateFakeUser(uid: 'legacy_client_no_dob');
        final fakeAuth = _AgeGateFakeAuthService(user: mockUser);

        await fakeDb.collection('users').doc(mockUser.uid).set({
          'uid': mockUser.uid,
          'role': 'client',
          'profileCompleted': true,
          'aesthetics': ['traditional'],
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  AuthRouting.routeUserAfterAuth(
                    context,
                    mockUser,
                    defaultRole: 'client',
                    authService: fakeAuth,
                    firestore: fakeDb,
                  );
                },
                child: const Text('Legacy Sign-In'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Legacy Sign-In'));
        await tester.pumpAndSettle();

        expect(find.byType(AgeVerificationScreen), findsOneWidget);

        await tester.enterText(find.byKey(const Key('dob_month_field')), '07');
        await tester.enterText(find.byKey(const Key('dob_day_field')), '04');
        await tester.enterText(find.byKey(const Key('dob_year_field')), '1990');
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        expect(find.byType(MainFeedScreen), findsOneWidget);
      },
    );

    testWidgets(
      'Guest (anonymous) user bypasses AgeVerificationScreen and goes to MainFeedScreen',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final guestUser = _AgeGateFakeUser(
          uid: 'guest_anon_1',
          email: null,
          isAnonymous: true,
        );
        final fakeAuth = _AgeGateFakeAuthService(user: guestUser);

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  AuthRouting.routeUserAfterAuth(
                    context,
                    guestUser,
                    authService: fakeAuth,
                    firestore: fakeDb,
                  );
                },
                child: const Text('Guest'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Guest'));
        await tester.pumpAndSettle();

        expect(find.byType(MainFeedScreen), findsOneWidget);
        expect(find.byType(AgeVerificationScreen), findsNothing);
      },
    );
  });
}
