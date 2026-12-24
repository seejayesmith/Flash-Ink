import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';

import 'package:flash_ink/screens/artist_dashboard/artist_account_settings_screen.dart';
import 'package:flash_ink/screens/artist_onboarding/artist_info_screen.dart';
import 'package:flash_ink/screens/splash_screen.dart';
import 'package:flash_ink/services/auth_service.dart';
import 'package:flash_ink/widgets/flash_switch.dart';

class MockSettingsUser extends Fake implements User {
  @override
  final String uid;
  @override
  final String? email;
  bool wasDeleted = false;

  MockSettingsUser({
    this.uid = 'artist_test_uid',
    this.email = 'artist@flash.ink',
  });

  @override
  Future<void> delete() async {
    wasDeleted = true;
  }
}

class FakeSettingsAuthService extends AuthService {
  final MockSettingsUser user;
  int deleteCallCount = 0;
  Exception? errorToThrowOnDelete;

  FakeSettingsAuthService({MockSettingsUser? testUser})
      : user = testUser ?? MockSettingsUser();

  @override
  User? get currentUser => user;

  @override
  Future<void> deleteAccount() async {
    if (errorToThrowOnDelete != null) {
      throw errorToThrowOnDelete!;
    }
    deleteCallCount++;
    await user.delete();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  Widget buildTestWidget({
    String email = 'artist@flash.ink',
    AuthService? authService,
    FakeFirebaseFirestore? firestore,
    Future<void> Function()? onDeleteAccount,
  }) {
    return MaterialApp(
      home: ArtistAccountSettingsScreen(
        email: email,
        authService: authService ?? FakeSettingsAuthService(),
        firestore: firestore,
        onDeleteAccount: onDeleteAccount,
      ),
    );
  }

  group('ArtistAccountSettingsScreen Tests', () {
    testWidgets('Renders AppBar, Email, Verification, and Danger Zone Delete Account', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('account_settings_modal_title')), findsOneWidget);
      expect(find.text('Primary Account Email'), findsOneWidget);
      expect(find.text('artist@flash.ink'), findsOneWidget);
      expect(find.text('Artist Verification Status'), findsOneWidget);
      expect(find.text('Verified Resident Tattooer'), findsOneWidget);
      expect(find.text('DANGER ZONE'), findsOneWidget);
      expect(find.byKey(const Key('delete_account_button')), findsOneWidget);
    });

    testWidgets('Tapping Delete Account shows confirmation dialog and Cancel retains screen', (tester) async {
      final fakeAuth = FakeSettingsAuthService();
      await tester.pumpWidget(buildTestWidget(authService: fakeAuth));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('delete_account_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('delete_account_dialog')), findsOneWidget);
      expect(find.byKey(const Key('delete_account_cancel_button')), findsOneWidget);

      await tester.tap(find.byKey(const Key('delete_account_cancel_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('delete_account_dialog')), findsNothing);
      expect(find.byKey(const Key('account_settings_modal_title')), findsOneWidget);
      expect(fakeAuth.deleteCallCount, 0);
    });

    testWidgets('Confirming Delete Account shows loading dialog, deletes account and navigates to SplashScreen', (tester) async {
      final fakeAuth = FakeSettingsAuthService();
      await tester.pumpWidget(buildTestWidget(authService: fakeAuth));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('delete_account_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('delete_account_confirm_button')), findsOneWidget);
      final confirmBefore = tester.widget<ElevatedButton>(
        find.byKey(const Key('delete_account_confirm_button')),
      );
      expect(confirmBefore.onPressed, isNull);

      await tester.tap(find.byKey(const Key('delete_account_acknowledge_checkbox')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('delete_account_confirm_button')));
      await tester.pump();
      await tester.pump();

      expect(fakeAuth.deleteCallCount, 1);
      expect(fakeAuth.user.wasDeleted, isTrue);
      expect(find.byType(SplashScreen), findsOneWidget);
    });

    testWidgets('Error during delete dismisses loading dialog and shows FlashSnackBar', (tester) async {
      final fakeAuth = FakeSettingsAuthService();
      fakeAuth.errorToThrowOnDelete = Exception('Network error');

      await tester.pumpWidget(buildTestWidget(authService: fakeAuth));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('delete_account_button')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('delete_account_acknowledge_checkbox')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('delete_account_confirm_button')));
      await tester.pump();
      await tester.pump();

      expect(find.text('Network error'), findsOneWidget);
      expect(find.byKey(const Key('account_settings_modal_title')), findsOneWidget);
    });

    testWidgets('Tapping Location Permissions tile toggles inline location permission switch', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      final locationTile = find.byKey(const Key('artist_settings_location_permissions_tile'));
      expect(locationTile, findsOneWidget);
      expect(find.text('Location Permissions'), findsOneWidget);

      final switchFinder = find.descendant(
        of: locationTile,
        matching: find.byType(FlashSwitch),
      );
      expect(switchFinder, findsOneWidget);

      final initialValue = tester.widget<FlashSwitch>(switchFinder).value;

      await tester.tap(locationTile);
      await tester.pumpAndSettle();

      expect(
        tester.widget<FlashSwitch>(switchFinder).value,
        !initialValue,
      );

      await tester.tap(locationTile);
      await tester.pumpAndSettle();

      expect(
        tester.widget<FlashSwitch>(switchFinder).value,
        initialValue,
      );
    });

    testWidgets('Displays and updates private Real Name without writing to public /artists doc', (tester) async {
      final fakeDb = FakeFirebaseFirestore();
      await fakeDb
          .collection('artists')
          .doc('artist_test_uid')
          .collection('private')
          .doc('settings')
          .set({
        'firstName': 'Elena',
        'lastName': 'Vance',
      });
      await fakeDb.collection('artists').doc('artist_test_uid').set({
        'id': 'artist_test_uid',
        'name': '@inkmaster',
        'username': 'inkmaster',
      });

      await tester.pumpWidget(buildTestWidget(firestore: fakeDb));
      await tester.pumpAndSettle();

      expect(find.text('Real Name'), findsOneWidget);
      expect(find.text('Elena Vance'), findsOneWidget);
      expect(find.text('Private — not shown to clients'), findsOneWidget);

      await tester.tap(find.byKey(const Key('artist_settings_edit_name_button')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('artist_settings_first_name_input')),
        'Maya',
      );
      await tester.enterText(
        find.byKey(const Key('artist_settings_last_name_input')),
        'Lin',
      );
      await tester.tap(find.byKey(const Key('artist_settings_save_name_button')));
      await tester.pumpAndSettle();

      expect(find.text('Maya Lin'), findsOneWidget);

      final userDoc =
          await fakeDb.collection('users').doc('artist_test_uid').get();
      expect(userDoc.data()?['firstName'], equals('Maya'));
      expect(userDoc.data()?['lastName'], equals('Lin'));

      final privateDoc = await fakeDb
          .collection('artists')
          .doc('artist_test_uid')
          .collection('private')
          .doc('settings')
          .get();
      expect(privateDoc.data()?['firstName'], equals('Maya'));
      expect(privateDoc.data()?['lastName'], equals('Lin'));

      // Public artist profile must NEVER contain firstName or lastName
      final publicArtistDoc =
          await fakeDb.collection('artists').doc('artist_test_uid').get();
      expect(publicArtistDoc.data()?.containsKey('firstName'), isFalse);
      expect(publicArtistDoc.data()?.containsKey('lastName'), isFalse);
    });

    testWidgets('ArtistInfoScreen requires First & Last Name and stores them privately', (tester) async {
      final fakeDb = FakeFirebaseFirestore();
      final fakeAuth = FakeSettingsAuthService();

      await tester.pumpWidget(
        MaterialApp(
          home: ArtistInfoScreen(
            authService: fakeAuth,
            firestore: fakeDb,
            signInMethod: ArtistSignInMethod.oauth,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('artist_first_name_field')), findsOneWidget);
      expect(find.byKey(const Key('artist_last_name_field')), findsOneWidget);
      expect(find.byKey(const Key('artist_name_privacy_note')), findsOneWidget);

      // Submit without first/last name -> shows validation errors
      await tester.enterText(
        find.byKey(const Key('artist_name_handle_field')),
        '@privatetattooer',
      );
      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      await tester.tap(find.byKey(const Key('continue_artist_info_button')));
      await tester.pumpAndSettle();

      expect(find.text('Please enter your first name'), findsOneWidget);
      expect(find.text('Please enter your last name'), findsOneWidget);

      // Fill private first and last name -> persists privately, never on public /artists doc
      await tester.enterText(
        find.byKey(const Key('artist_first_name_field')),
        'Elena',
      );
      await tester.enterText(
        find.byKey(const Key('artist_last_name_field')),
        'Vance',
      );
      await tester.tap(find.byKey(const Key('continue_artist_info_button')));
      await tester.pumpAndSettle();

      final userDoc =
          await fakeDb.collection('users').doc('artist_test_uid').get();
      expect(userDoc.data()?['firstName'], equals('Elena'));
      expect(userDoc.data()?['lastName'], equals('Vance'));

      final privateDoc = await fakeDb
          .collection('artists')
          .doc('artist_test_uid')
          .collection('private')
          .doc('settings')
          .get();
      expect(privateDoc.data()?['firstName'], equals('Elena'));
      expect(privateDoc.data()?['lastName'], equals('Vance'));

      final publicArtistDoc =
          await fakeDb.collection('artists').doc('artist_test_uid').get();
      expect(publicArtistDoc.data()?.containsKey('firstName'), isFalse);
      expect(publicArtistDoc.data()?.containsKey('lastName'), isFalse);
      expect(publicArtistDoc.data()?['username'], equals('privatetattooer'));
    });
  });
}
