import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';

import 'package:flash_ink/models/artist.dart';
import 'package:flash_ink/screens/artist_dashboard/artist_account_screen.dart';
import 'package:flash_ink/features/artist/presentation/screens/artist_profile_screen.dart';
import 'package:flash_ink/screens/splash_screen.dart';
import 'package:flash_ink/services/auth_service.dart';

class MockArtistUser extends Fake implements User {
  @override
  final String uid;
  @override
  final String? email;
  @override
  final String? displayName;
  @override
  final String? photoURL;
  bool wasDeleted = false;

  MockArtistUser({
    this.uid = 'artist_oddmaree_uid',
    this.email = 'oddmaree@flash.ink',
    this.displayName = 'OddMaree',
    this.photoURL = 'https://example.com/artist.jpg',
  });

  @override
  Future<void> delete() async {
    wasDeleted = true;
  }
}

class FakeArtistAuthService extends AuthService {
  final MockArtistUser user;
  int signOutCallCount = 0;
  int deleteCallCount = 0;

  FakeArtistAuthService({MockArtistUser? testUser})
      : user = testUser ?? MockArtistUser();

  @override
  User? get currentUser => user;

  @override
  Future<void> signOut() async {
    signOutCallCount++;
  }

  @override
  Future<void> deleteAccount() async {
    deleteCallCount++;
    await user.delete();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  setUp(() {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.views.first.physicalSize = const Size(1080, 2400);
    binding.platformDispatcher.views.first.devicePixelRatio = 1.0;
  });

  tearDown(() {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.views.first.resetPhysicalSize();
    binding.platformDispatcher.views.first.resetDevicePixelRatio();
  });

  Widget buildTestWidget({
    Artist? artist,
    AuthService? authService,
  }) {
    return MaterialApp(
      home: ArtistAccountScreen(
        artist: artist,
        authService: authService ?? FakeArtistAuthService(),
      ),
    );
  }

  group('ArtistAccountScreen Tests', () {
    testWidgets('Renders AppBar with title and action buttons', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      expect(find.text('Account'), findsOneWidget);
      expect(find.byKey(const Key('artist_account_back_button')), findsOneWidget);
      expect(find.byKey(const Key('artist_account_view_public_profile_button')), findsOneWidget);
      expect(find.byKey(const Key('artist_account_edit_button')), findsNothing);
    });

    testWidgets('Renders Profile Hero card with avatar, name, handle, and location', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      expect(find.text('OddMaree'), findsWidgets);
      expect(find.text('@oddmaree'), findsWidgets);
      expect(find.byKey(const Key('artist_account_avatar_edit')), findsOneWidget);
    });

    testWidgets('Renders About & Studio section with Artist Bio and Studio & Location', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      expect(find.text('ABOUT & STUDIO'), findsOneWidget);
      expect(find.text('Artist Bio'), findsOneWidget);
      expect(find.text('Studio & Location'), findsOneWidget);
    });

    testWidgets('Renders Personal Information section with details', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      expect(find.text('PERSONAL INFORMATION'), findsOneWidget);
      expect(find.text('Display Name'), findsNothing);
      expect(find.text('Username'), findsOneWidget);
      expect(find.text('Email Address'), findsOneWidget);
      expect(find.text('Phone Number'), findsOneWidget);
      expect(find.text('VERIFIED'), findsOneWidget);
    });

    testWidgets('Renders Notifications & Alerts section and toggles switch', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      expect(find.text('NOTIFICATIONS & ALERTS'), findsOneWidget);
      expect(find.text('New Booking Requests'), findsOneWidget);
      expect(find.text('Appointment Reminders'), findsOneWidget);
      expect(find.text('Client Messages'), findsOneWidget);
    });

    testWidgets('Renders Studio & Safety Policies and shows info modal on tap', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      expect(find.text('STUDIO & SAFETY POLICIES'), findsOneWidget);
      expect(find.text('Health & Safety Standards'), findsOneWidget);

      await tester.tap(find.text('Health & Safety Standards'));
      await tester.pumpAndSettle();

      expect(find.text('Health & Safety Protocol'), findsOneWidget);
      expect(find.text('Got It'), findsOneWidget);

      await tester.tap(find.text('Got It'));
      await tester.pumpAndSettle();
      expect(find.text('Health & Safety Protocol'), findsNothing);
    });

    testWidgets('Tapping Studio Guidelines & Cancellation opens policy manager to edit and add policies', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('artist_manage_policies_tile')),
        200,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('artist_manage_policies_tile')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('manage_policies_app_bar_title')), findsOneWidget);
      expect(find.text('Deposits & Cancellations'), findsOneWidget);

      // Edit the first policy (Deposits & Cancellations)
      await tester.tap(find.byKey(const Key('edit_policy_btn_0')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('edit_policy_desc_field')),
        'Deposits are non-refundable. 72 hours notice required for rescheduling.',
      );
      await tester.tap(find.byKey(const Key('save_policy_button')));
      await tester.pumpAndSettle();

      expect(
        find.text('Deposits are non-refundable. 72 hours notice required for rescheduling.'),
        findsOneWidget,
      );

      // Add a custom Refund Policy
      await tester.tap(find.byKey(const Key('add_custom_policy_button')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('policy_icon_chip_refund')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('custom_policy_title_field')),
        'Refund Policy',
      );
      await tester.enterText(
        find.byKey(const Key('custom_policy_desc_field')),
        'Full refund only if artist cancels the session.',
      );
      await tester.tap(find.byKey(const Key('add_custom_policy_submit_button')));
      await tester.pumpAndSettle();

      expect(find.text('Refund Policy'), findsOneWidget);

      // Save all policies and return to Account screen
      await tester.tap(find.byKey(const Key('save_policies_button')));
      await tester.pumpAndSettle();

      expect(find.text('Studio policies updated successfully'), findsOneWidget);
    });

    testWidgets('Tapping Username opens edit profile screen and updates fields', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Username'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('edit_profile_username_field')), findsOneWidget);
      expect(find.byKey(const Key('edit_profile_bio_field')), findsOneWidget);
      expect(find.byKey(const Key('save_profile_button')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('edit_profile_username_field')), 'oddmaree_studio');
      await tester.tap(find.byKey(const Key('save_profile_button')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 700));

      expect(find.text('oddmaree_studio'), findsWidgets);
      expect(find.text('@oddmaree_studio'), findsWidgets);
    });

    testWidgets('Edit profile shows error and prevents saving when username is empty', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Username'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('edit_profile_username_field')), '');
      await tester.tap(find.byKey(const Key('save_profile_button')));
      await tester.pumpAndSettle();

      expect(find.text('Username cannot be empty'), findsOneWidget);
      expect(find.byKey(const Key('edit_profile_sheet_title')), findsOneWidget);
    });

    testWidgets('Renders Support & Legal section and footer', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('SUPPORT & LEGAL'),
        200,
      );
      await tester.pumpAndSettle();

      expect(find.text('SUPPORT & LEGAL'), findsOneWidget);
      expect(find.text('Help Center & FAQ'), findsOneWidget);
      expect(find.text('Terms of Service'), findsOneWidget);
      expect(find.text('Privacy Policy'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Flash.Ink v1.0.0 (Build 42) • Premium Flash Collective'),
        200,
      );
      await tester.pumpAndSettle();
      expect(find.text('Flash.Ink v1.0.0 (Build 42) • Premium Flash Collective'), findsOneWidget);
    });

    testWidgets('Tapping view public profile eye icon navigates to ArtistProfileScreen', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('artist_account_view_public_profile_button')));
      await tester.pumpAndSettle();

      expect(find.byType(ArtistProfileScreen), findsOneWidget);
    });

    testWidgets('Tapping Account Settings opens modal with Delete Account action', (tester) async {
      final fakeAuth = FakeArtistAuthService();
      await tester.pumpWidget(buildTestWidget(authService: fakeAuth));
      await tester.pumpAndSettle();

      // Scroll down if needed to reach Account Settings
      await tester.scrollUntilVisible(
        find.byKey(const Key('artist_account_settings_tile')),
        200,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('artist_account_settings_tile')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('account_settings_modal_title')), findsOneWidget);
      expect(find.byKey(const Key('delete_account_button')), findsOneWidget);

      // Tap Delete Account inside modal
      await tester.tap(find.byKey(const Key('delete_account_button')));
      await tester.pumpAndSettle();

      // Confirmation dialog should be displayed with checkbox gating Delete Account
      expect(find.byKey(const Key('delete_account_dialog')), findsOneWidget);
      expect(find.byKey(const Key('delete_account_confirm_button')), findsOneWidget);

      await tester.tap(find.byKey(const Key('delete_account_acknowledge_checkbox')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('delete_account_confirm_button')));
      await tester.pump();
      await tester.pump();

      expect(fakeAuth.deleteCallCount, 1);
      expect(find.byType(SplashScreen), findsOneWidget);
    });

    testWidgets('Tapping Sign Out button prompts confirmation and signs out', (tester) async {
      final fakeAuth = FakeArtistAuthService();
      await tester.pumpWidget(buildTestWidget(authService: fakeAuth));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('artist_account_sign_out_button')),
        200,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('artist_account_sign_out_button')));
      await tester.pumpAndSettle();

      expect(find.text('Are you sure you want to sign out of Flash.Ink?'), findsOneWidget);
      expect(find.text('Sign Out'), findsWidgets);

      // Confirm sign out in the AlertDialog
      await tester.tap(find.widgetWithText(ElevatedButton, 'Sign Out'));
      await tester.pump();
      await tester.pump();

      expect(fakeAuth.signOutCallCount, 1);
      expect(find.byType(SplashScreen), findsOneWidget);
    });
  });
}
