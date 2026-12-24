import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:flash_ink/features/onboarding/shared/age_verification_screen.dart';
import 'package:flash_ink/screens/account_creation_screen.dart';
import 'package:flash_ink/screens/aesthetics_selection_screen.dart';
import 'package:flash_ink/screens/email_verification_screen.dart';
import 'package:flash_ink/screens/phone_verification_screen.dart';
import 'package:flash_ink/screens/role_selection_screen.dart';
import 'package:flash_ink/services/auth_service.dart';
import 'package:flash_ink/widgets/reverse_slide_route.dart';
import 'package:flash_ink/theme/app_icons.dart';

class _FakeUser extends Fake implements User {
  @override
  final String uid = 'user_123';
  @override
  final String? email = 'user@flash.ink';
  @override
  final bool emailVerified = false;
  @override
  final bool isAnonymous = false;
  @override
  final String? displayName = 'Flash User';
  @override
  final String? phoneNumber = null;
  @override
  final List<UserInfo> providerData = const [];
}

class _FakeUserCredential extends Fake implements UserCredential {
  @override
  final User? user;

  _FakeUserCredential(this.user);
}

class _FakeBackAuthService extends AuthService {
  User? user;
  int signOutCallCount = 0;

  _FakeBackAuthService({this.user});

  @override
  User? get currentUser => user;

  @override
  Future<UserCredential> signInAnonymously() async {
    return _FakeUserCredential(null);
  }

  @override
  Future<void> signOut() async {
    signOutCallCount += 1;
    user = null;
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

  group('Reverse Back Navigation Animations', () {
    testWidgets(
      'ReverseSlidePageRoute slides incoming screen in from the left (never from the right)',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () {
                    Navigator.pushReplacement(
                      context,
                      ReverseSlidePageRoute(
                        builder: (_) => const Scaffold(
                          key: Key('previous_screen'),
                          body: Text('Previous'),
                        ),
                      ),
                    );
                  },
                  child: const Text('Go Back'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Go Back'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        final topLeft = tester.getTopLeft(
          find.byKey(const Key('previous_screen')),
        );
        expect(topLeft.dx, lessThan(0.0));

        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.byKey(const Key('previous_screen'))).dx,
          equals(0.0),
        );
      },
    );

    testWidgets(
      'Guest AestheticsSelectionScreen back button uses reverse slide when root route',
      (WidgetTester tester) async {
        final fakeAuth = _FakeBackAuthService();

        await tester.pumpWidget(
          MaterialApp(
            home: AestheticsSelectionScreen(
              isGuest: true,
              authService: fakeAuth,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('aesthetics_back_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(AccountCreationScreen), findsOneWidget);
        final incomingDx = tester
            .getTopLeft(find.byType(AccountCreationScreen))
            .dx;
        expect(
          incomingDx,
          lessThan(0.0),
          reason:
              'Returning to AccountCreationScreen must slide in from the left, not from the right',
        );

        await tester.pumpAndSettle();
        expect(find.byType(AccountCreationScreen), findsOneWidget);
        expect(find.byType(AestheticsSelectionScreen), findsNothing);
      },
    );

    testWidgets(
      'Guest flow from AccountCreationScreen keeps back stack so back pops natively to AccountCreationScreen and RoleSelectionScreen',
      (WidgetTester tester) async {
        final fakeAuth = _FakeBackAuthService();

        await tester.pumpWidget(
          MaterialApp(
            home: RoleSelectionScreen(authService: fakeAuth),
          ),
        );
        await tester.pumpAndSettle();

        // RoleSelection -> AccountCreation
        await tester.tap(find.text('I get tattoos'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();
        expect(find.byType(AccountCreationScreen), findsOneWidget);

        // AccountCreation -> Continue as Guest -> AestheticsSelectionScreen
        await tester.ensureVisible(find.text('Continue as Guest'));
        await tester.tap(find.text('Continue as Guest'));
        await tester.pumpAndSettle();
        expect(find.byType(AestheticsSelectionScreen), findsOneWidget);

        // Back on AestheticsSelectionScreen pops back to AccountCreationScreen
        await tester.tap(find.byKey(const Key('aesthetics_back_button')));
        await tester.pumpAndSettle();
        expect(find.byType(AccountCreationScreen), findsOneWidget);

        // Back on AccountCreationScreen pops back to RoleSelectionScreen
        await tester.tap(find.byIcon(AppIcons.arrowBack));
        await tester.pumpAndSettle();
        expect(find.byType(RoleSelectionScreen), findsOneWidget);
      },
    );

    testWidgets(
      'PhoneVerificationScreen back button signs out and slides RoleSelectionScreen in from the left',
      (WidgetTester tester) async {
        final fakeAuth = _FakeBackAuthService(user: _FakeUser());

        await tester.pumpWidget(
          MaterialApp(
            home: PhoneVerificationScreen(
              phoneNumber: '+15550192834',
              verificationId: 'vid_123',
              authService: fakeAuth,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(AppIcons.arrowBack));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(RoleSelectionScreen), findsOneWidget);
        expect(
          tester.getTopLeft(find.byType(RoleSelectionScreen)).dx,
          lessThan(0.0),
          reason:
              'Returning to RoleSelectionScreen must slide in from the left, not from the right',
        );

        await tester.pumpAndSettle();
        expect(fakeAuth.signOutCallCount, equals(1));
        expect(find.byType(RoleSelectionScreen), findsOneWidget);
      },
    );

    testWidgets(
      'AgeVerificationScreen back button signs out and slides RoleSelectionScreen in from the left',
      (WidgetTester tester) async {
        final fakeUser = _FakeUser();
        final fakeAuth = _FakeBackAuthService(user: fakeUser);

        await tester.pumpWidget(
          MaterialApp(
            home: AgeVerificationScreen(
              user: fakeUser,
              authService: fakeAuth,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(AppIcons.arrowBack));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(RoleSelectionScreen), findsOneWidget);
        expect(
          tester.getTopLeft(find.byType(RoleSelectionScreen)).dx,
          lessThan(0.0),
        );

        await tester.pumpAndSettle();
        expect(fakeAuth.signOutCallCount, equals(1));
        expect(find.byType(RoleSelectionScreen), findsOneWidget);
      },
    );

    testWidgets(
      'EmailVerificationScreen back button signs out and slides RoleSelectionScreen in from the left when root route',
      (WidgetTester tester) async {
        final fakeAuth = _FakeBackAuthService(user: _FakeUser());

        await tester.pumpWidget(
          MaterialApp(
            home: EmailVerificationScreen(
              authService: fakeAuth,
              role: 'client',
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(AppIcons.arrowBack));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(RoleSelectionScreen), findsOneWidget);
        expect(
          tester.getTopLeft(find.byType(RoleSelectionScreen)).dx,
          lessThan(0.0),
        );

        await tester.pumpAndSettle();
        expect(fakeAuth.signOutCallCount, equals(1));
        expect(find.byType(RoleSelectionScreen), findsOneWidget);
      },
    );
  });
}
