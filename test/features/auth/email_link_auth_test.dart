import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flash_ink/screens/email_auth_screen.dart';
import 'package:flash_ink/services/auth/email_link_auth_config.dart';
import 'package:flash_ink/services/auth/email_link_coordinator.dart';
import 'package:flash_ink/services/auth/email_link_storage.dart';
import 'package:flash_ink/services/auth_service.dart';

class _FakeEmailLinkUser extends Fake implements User {
  @override
  final String uid = 'email_link_user_1';
  @override
  final String? email = 'inklover@flash.ink';
  @override
  final bool isAnonymous = false;
}

class _FakeUserCredential extends Fake implements UserCredential {
  @override
  final User? user;

  _FakeUserCredential(this.user);
}

class _FakeEmailLinkAuthService extends AuthService {
  final List<({String email, String? role, String intent})> sentRequests = [];
  final List<({String email, String emailLink, String? role})> completedLinks =
      [];
  final List<({String email, String emailLink})> reauthenticatedLinks = [];

  final _FakeEmailLinkUser fakeUser = _FakeEmailLinkUser();
  User? mockCurrentUser;

  @override
  User? get currentUser => mockCurrentUser;

  @override
  Future<void> sendSignInLinkToEmail(
    String email, {
    String? role,
    String intent = 'signIn',
    ActionCodeSettings? actionCodeSettings,
  }) async {
    sentRequests.add((email: email, role: role, intent: intent));
    await EmailLinkStorage.savePendingEmailLink(
      email: email,
      role: role,
      intent: intent,
    );
  }

  @override
  bool isSignInWithEmailLink(String emailLink) {
    return emailLink.contains('mode=signIn') || emailLink.contains('oobCode=');
  }

  @override
  Future<UserCredential> completeSignInWithEmailLink({
    required String email,
    required String emailLink,
    String? role,
  }) async {
    completedLinks.add((email: email, emailLink: emailLink, role: role));
    await EmailLinkStorage.clearPendingEmailLink();
    return _FakeUserCredential(fakeUser);
  }

  @override
  Future<UserCredential?> reauthenticateWithEmailLink({
    required String email,
    required String emailLink,
  }) async {
    reauthenticatedLinks.add((email: email, emailLink: emailLink));
    await EmailLinkStorage.clearPendingEmailLink();
    return _FakeUserCredential(fakeUser);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await Firebase.initializeApp();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await EmailLinkCoordinator.instance.resetForTest();
  });

  tearDown(() async {
    await EmailLinkCoordinator.instance.resetForTest();
  });

  group('EmailLinkAuthConfig', () {
    test('buildActionCodeSettings sets required fields and omits linkDomain by default', () {
      final settings = EmailLinkAuthConfig.buildActionCodeSettings(role: 'artist');

      expect(
        settings.url,
        'https://flash-ink-app.firebaseapp.com/finishSignIn?role=artist',
      );
      expect(settings.handleCodeInApp, isTrue);
      expect(settings.iOSBundleId, 'com.seejaye.flashInk');
      expect(settings.androidPackageName, 'com.seejaye.flash_ink');
      expect(settings.androidInstallApp, isTrue);
      expect(settings.linkDomain, isNull);
    });
  });

  group('EmailLinkStorage', () {
    test('saves, reads, and clears pending email link state', () async {
      expect(await EmailLinkStorage.readPendingEmailLink(), isNull);

      await EmailLinkStorage.savePendingEmailLink(
        email: 'artist@flash.ink',
        role: 'artist',
        intent: 'signIn',
      );

      final saved = await EmailLinkStorage.readPendingEmailLink();
      expect(saved, isNotNull);
      expect(saved!.email, 'artist@flash.ink');
      expect(saved.role, 'artist');
      expect(saved.intent, 'signIn');

      await EmailLinkStorage.clearPendingEmailLink();
      expect(await EmailLinkStorage.readPendingEmailLink(), isNull);
    });
  });

  group('EmailAuthScreen Passwordless Email Link Flow', () {
    testWidgets(
      'Sends sign-in link with zero password fields, shows Check Your Inbox, supports changing email and resending',
      (WidgetTester tester) async {
        final fakeAuth = _FakeEmailLinkAuthService();

        await tester.pumpWidget(
          MaterialApp(
            home: EmailAuthScreen(
              role: 'client',
              authService: fakeAuth,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Only email input field exists — zero password fields
        expect(find.byType(TextFormField), findsOneWidget);
        expect(find.byKey(const Key('email_link_input_field')), findsOneWidget);
        expect(find.text('Send Sign-In Link'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('email_link_input_field')),
          'client@flash.ink',
        );
        await tester.tap(find.byKey(const Key('email_link_send_cta')));
        await tester.pumpAndSettle();

        expect(fakeAuth.sentRequests.length, 1);
        expect(fakeAuth.sentRequests.first.email, 'client@flash.ink');
        expect(fakeAuth.sentRequests.first.role, 'client');
        expect(find.text('Check Your Inbox'), findsOneWidget);
        expect(find.textContaining('client@flash.ink'), findsOneWidget);
        expect(find.text('Resend in 60s'), findsOneWidget);

        // Elapse 60-second cooldown and verify resend works
        for (int i = 0; i < 60; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        await tester.pump();
        expect(find.text('Resend Sign-In Link'), findsOneWidget);

        await tester.tap(find.byKey(const Key('email_link_resend_cta')));
        await tester.pumpAndSettle();
        expect(fakeAuth.sentRequests.length, 2);

        // Switch back to edit email address
        await tester.tap(find.byKey(const Key('email_link_change_email_button')));
        await tester.pumpAndSettle();
        expect(find.text('Sign in with Email'), findsOneWidget);
        expect(find.byKey(const Key('email_link_input_field')), findsOneWidget);
      },
    );

    testWidgets(
      'Rejects incomplete email formats like alex@ before sending link',
      (WidgetTester tester) async {
        final fakeAuth = _FakeEmailLinkAuthService();

        await tester.pumpWidget(
          MaterialApp(
            home: EmailAuthScreen(
              role: 'client',
              authService: fakeAuth,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('email_link_input_field')),
          'alex@',
        );
        await tester.tap(find.byKey(const Key('email_link_send_cta')));
        await tester.pumpAndSettle();

        expect(fakeAuth.sentRequests, isEmpty);
        expect(find.text('Enter a valid email address'), findsOneWidget);
        expect(find.text('Check Your Inbox'), findsNothing);
      },
    );
  });

  group('EmailLinkCoordinator', () {
    test('ignores non-auth URIs', () async {
      final fakeAuth = _FakeEmailLinkAuthService();
      final coordinator = EmailLinkCoordinator(authService: fakeAuth);

      final handled = await coordinator.handleIncomingUri(
        Uri.parse('flashapp://stripe-connect?status=return'),
      );

      expect(handled, isFalse);
      expect(fakeAuth.completedLinks, isEmpty);
    });

    test('completes sign-in link using stored email and clears pending state', () async {
      final fakeAuth = _FakeEmailLinkAuthService();
      final coordinator = EmailLinkCoordinator(authService: fakeAuth);

      await EmailLinkStorage.savePendingEmailLink(
        email: 'inklover@flash.ink',
        role: 'artist',
        intent: 'signIn',
      );

      final handled = await coordinator.handleIncomingUri(
        Uri.parse(
          'https://flash-ink-app.firebaseapp.com/__/auth/action?mode=signIn&oobCode=abc123&continueUrl=https%3A%2F%2Fflash-ink-app.firebaseapp.com%2FfinishSignIn%3Frole%3Dartist',
        ),
      );

      expect(handled, isTrue);
      expect(fakeAuth.completedLinks.length, 1);
      expect(fakeAuth.completedLinks.first.email, 'inklover@flash.ink');
      expect(fakeAuth.completedLinks.first.role, 'artist');
      expect(await EmailLinkStorage.readPendingEmailLink(), isNull);
    });

    test('routes reauth-intent link to onReauthLinkReceived stream', () async {
      final fakeAuth = _FakeEmailLinkAuthService();
      final coordinator = EmailLinkCoordinator(authService: fakeAuth);

      await EmailLinkStorage.savePendingEmailLink(
        email: 'inklover@flash.ink',
        intent: 'reauth',
      );

      final received = <String>[];
      final sub = coordinator.onReauthLinkReceived.listen(received.add);

      final linkUri = Uri.parse(
        'https://flash-ink-app.firebaseapp.com/__/auth/action?mode=signIn&oobCode=reauth123',
      );
      final handled = await coordinator.handleIncomingUri(linkUri);
      await pumpEventQueue();

      await sub.cancel();

      expect(handled, isTrue);
      expect(received, [linkUri.toString()]);
      expect(fakeAuth.completedLinks, isEmpty);
    });

    test('unwraps flashapp://auth-link browser handoff and extracts nested role', () async {
      final fakeAuth = _FakeEmailLinkAuthService();
      final coordinator = EmailLinkCoordinator(authService: fakeAuth);

      await EmailLinkStorage.savePendingEmailLink(
        email: 'client@flash.ink',
        intent: 'signIn',
      );

      const innerHttpsLink =
          'https://flash-ink-app.firebaseapp.com/finishSignIn?role=client&mode=signIn&oobCode=xyz789';
      final handoffUri = Uri.parse(
        'flashapp://auth-link?link=${Uri.encodeComponent(innerHttpsLink)}',
      );

      final handled = await coordinator.handleIncomingUri(handoffUri);

      expect(handled, isTrue);
      expect(fakeAuth.completedLinks.length, 1);
      expect(fakeAuth.completedLinks.first.email, 'client@flash.ink');
      expect(fakeAuth.completedLinks.first.emailLink, innerHttpsLink);
      expect(fakeAuth.completedLinks.first.role, 'client');
      expect(await EmailLinkStorage.readPendingEmailLink(), isNull);
    });

    test('rejects untrusted host inside flashapp://auth-link wrapper', () async {
      final fakeAuth = _FakeEmailLinkAuthService();
      final coordinator = EmailLinkCoordinator(authService: fakeAuth);

      await EmailLinkStorage.savePendingEmailLink(
        email: 'client@flash.ink',
        intent: 'signIn',
      );

      final untrustedUri = Uri.parse(
        'flashapp://auth-link?link=${Uri.encodeComponent('https://evil.example/finishSignIn?mode=signIn&oobCode=123')}',
      );

      final handled = await coordinator.handleIncomingUri(untrustedUri);

      expect(handled, isFalse);
      expect(fakeAuth.completedLinks, isEmpty);
    });

    test('sanitizes invalid role values like admin to null while keeping valid roles', () async {
      final fakeAuth = _FakeEmailLinkAuthService();
      final coordinator = EmailLinkCoordinator(authService: fakeAuth);

      await EmailLinkStorage.savePendingEmailLink(
        email: 'client@flash.ink',
        intent: 'signIn',
      );

      final invalidRoleUri = Uri.parse(
        'https://flash-ink-app.firebaseapp.com/finishSignIn?role=admin&mode=signIn&oobCode=role999',
      );

      final handled = await coordinator.handleIncomingUri(invalidRoleUri);

      expect(handled, isTrue);
      expect(fakeAuth.completedLinks.length, 1);
      expect(fakeAuth.completedLinks.first.role, isNull);
    });

    test('completes reauth directly and clears pending storage when no reauth sheet is open', () async {
      final fakeAuth = _FakeEmailLinkAuthService();
      fakeAuth.mockCurrentUser = fakeAuth.fakeUser;
      final coordinator = EmailLinkCoordinator(authService: fakeAuth);

      await EmailLinkStorage.savePendingEmailLink(
        email: 'inklover@flash.ink',
        intent: 'reauth',
      );

      final reauthUri = Uri.parse(
        'https://flash-ink-app.firebaseapp.com/__/auth/action?mode=signIn&oobCode=reauth_bg_1',
      );

      final handled = await coordinator.handleIncomingUri(reauthUri);

      expect(handled, isTrue);
      expect(fakeAuth.reauthenticatedLinks.length, 1);
      expect(fakeAuth.reauthenticatedLinks.first.email, 'inklover@flash.ink');
      expect(fakeAuth.completedLinks, isEmpty);
      expect(await EmailLinkStorage.readPendingEmailLink(), isNull);
    });
  });
}
