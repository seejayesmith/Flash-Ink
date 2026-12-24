import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flash_ink/core/mock/mock_data_config.dart';
import 'package:flash_ink/screens/account_creation_screen.dart';
import 'package:flash_ink/screens/aesthetics_selection_screen.dart';
import 'package:flash_ink/screens/main_feed_screen.dart';
import 'package:flash_ink/screens/role_selection_screen.dart';
import 'package:flash_ink/services/auth_service.dart';

class _FakeGuestUser extends Fake implements User {
  @override
  final String uid = 'guest_client_uid_1';
  @override
  final bool isAnonymous = true;
}

class _FakeUserCredential extends Fake implements UserCredential {
  @override
  final User? user;

  _FakeUserCredential(this.user);
}

class _FakeLandingAuthService extends AuthService {
  int anonymousSignInCount = 0;
  User? _currentUser;

  @override
  User? get currentUser => _currentUser;

  @override
  Future<UserCredential> signInAnonymously() async {
    anonymousSignInCount++;
    final user = _FakeGuestUser();
    _currentUser = user;
    return _FakeUserCredential(user);
  }
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() {
    MockDataConfig.debugOverride = true;
  });

  tearDown(() {
    MockDataConfig.resetDebugOverride();
  });

  group('RoleSelectionScreen Client Bypass & Neutral Sign-In Tests', () {
    testWidgets(
      'Selecting I get tattoos and tapping Continue starts silent guest session and routes straight to MainFeedScreen',
      (tester) async {
        tester.view.physicalSize = const Size(400, 850);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final fakeAuth = _FakeLandingAuthService();
        final fakeFirestore = FakeFirebaseFirestore();

        await tester.pumpWidget(
          MaterialApp(
            home: RoleSelectionScreen(
              authService: fakeAuth,
              firestore: fakeFirestore,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('I get tattoos'));
        await tester.tap(find.text('I get tattoos'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('role_selection_continue_button')));
        await tester.pumpAndSettle();

        expect(fakeAuth.anonymousSignInCount, 1);
        expect(find.byType(MainFeedScreen), findsOneWidget);
        expect(find.byType(AccountCreationScreen), findsNothing);
        expect(find.byType(AestheticsSelectionScreen), findsNothing);

        final guestDoc = await fakeFirestore
            .collection('users')
            .doc('guest_client_uid_1')
            .get();
        expect(guestDoc.exists, isTrue);
        expect(guestDoc.data()?['role'], 'client');
        expect(guestDoc.data()?['isAnonymous'], isTrue);
      },
    );

    testWidgets(
      'Tapping Already have an account? Sign in opens AccountCreationScreen in role-neutral sign-in mode',
      (tester) async {
        tester.view.physicalSize = const Size(400, 850);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final fakeAuth = _FakeLandingAuthService();

        await tester.pumpWidget(
          MaterialApp(
            home: RoleSelectionScreen(authService: fakeAuth),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('role_selection_sign_in_button')));
        await tester.pumpAndSettle();

        final accountScreen = tester.widget<AccountCreationScreen>(
          find.byType(AccountCreationScreen),
        );
        expect(accountScreen.role, isNull);
        expect(accountScreen.isSignInOnly, isTrue);
        expect(find.text('Continue as Guest'), findsNothing);
      },
    );

    testWidgets(
      'Selecting I make tattoos and tapping Continue keeps routing to AccountCreationScreen(role: artist)',
      (tester) async {
        tester.view.physicalSize = const Size(400, 850);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final fakeAuth = _FakeLandingAuthService();

        await tester.pumpWidget(
          MaterialApp(
            home: RoleSelectionScreen(authService: fakeAuth),
          ),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('I make tattoos'));
        await tester.tap(find.text('I make tattoos'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('role_selection_continue_button')));
        await tester.pumpAndSettle();

        final accountScreen = tester.widget<AccountCreationScreen>(
          find.byType(AccountCreationScreen),
        );
        expect(accountScreen.role, 'artist');
        expect(accountScreen.isSignInOnly, isFalse);
      },
    );
  });
}
