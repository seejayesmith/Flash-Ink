import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flash_ink/repositories/artist_repository.dart';
import 'package:flash_ink/screens/artist_dashboard/artist_booking_confirmation_message_screen.dart';
import 'package:flash_ink/widgets/flash_switch.dart';

void main() {
  setUp(() {
    ArtistRepository.clearFlashConfirmationCache();
  });

  testWidgets(
    'Loads saved confirmation message, updates preview, and persists edits to private/settings',
    (WidgetTester tester) async {
      final fakeFirestore = FakeFirebaseFirestore();
      const artistUid = 'artist_confirm_1';

      await fakeFirestore
          .collection('artists')
          .doc(artistUid)
          .collection('private')
          .doc('settings')
          .set({
            'flashBookingConfirmationEnabled': true,
            'flashBookingConfirmationMessage':
                'Park in the rear lot and ring #204.',
          });

      await tester.pumpWidget(
        MaterialApp(
          home: ArtistBookingConfirmationMessageScreen(
            currentUid: artistUid,
            firestore: fakeFirestore,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verifies loaded custom message appears in field and chat preview
      expect(
        find.text('Park in the rear lot and ring #204.'),
        findsNWidgets(2),
      );

      // Edit the confirmation message
      const updatedMsg =
          'Excited to tattoo you! Street parking is free on Elm Ave. Door code is 4412.';
      await tester.enterText(
        find.byKey(const Key('booking_confirmation_message_field')),
        updatedMsg,
      );
      await tester.pumpAndSettle();

      // Preview bubble reflects updated text
      expect(
        find.descendant(
          of: find.byKey(const Key('booking_confirmation_preview_bubble')),
          matching: find.text(updatedMsg),
        ),
        findsOneWidget,
      );

      // Save
      await tester.ensureVisible(
        find.byKey(const Key('save_booking_confirmation_button')),
      );
      await tester.tap(
        find.byKey(const Key('save_booking_confirmation_button')),
      );
      await tester.pumpAndSettle();

      // Verify Firestore private/settings updated
      final savedDoc = await fakeFirestore
          .collection('artists')
          .doc(artistUid)
          .collection('private')
          .doc('settings')
          .get();
      expect(savedDoc.data()?['flashBookingConfirmationEnabled'], isTrue);
      expect(
        savedDoc.data()?['flashBookingConfirmationMessage'],
        equals(updatedMsg),
      );
    },
  );

  testWidgets(
    'Requires non-empty confirmation message, has no disable toggle, and saves always-enabled setting after Reset to Default',
    (WidgetTester tester) async {
      final fakeFirestore = FakeFirebaseFirestore();
      const artistUid = 'artist_confirm_2';

      await tester.pumpWidget(
        MaterialApp(
          home: ArtistBookingConfirmationMessageScreen(
            initialEnabled: true,
            initialMessage: 'Custom hello!',
            currentUid: artistUid,
            firestore: fakeFirestore,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Toggle switch must not exist — message is always required
      expect(find.byType(FlashSwitch), findsNothing);
      expect(
        find.byKey(const Key('booking_confirmation_enabled_switch')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('booking_confirmation_required_banner')),
        findsOneWidget,
      );

      // Clear text -> warning shown and save button disabled
      await tester.enterText(
        find.byKey(const Key('booking_confirmation_message_field')),
        '   ',
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Enter a confirmation message before saving, or tap Reset to Default.',
        ),
        findsOneWidget,
      );
      final saveDisabled = tester.widget<ElevatedButton>(
        find.byKey(const Key('save_booking_confirmation_button')),
      );
      expect(saveDisabled.onPressed, isNull);

      // Reset to Default -> warning clears and save persists enabled default
      await tester.tap(
        find.byKey(const Key('booking_confirmation_reset_button')),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Enter a confirmation message before saving, or tap Reset to Default.',
        ),
        findsNothing,
      );

      await tester.ensureVisible(
        find.byKey(const Key('save_booking_confirmation_button')),
      );
      await tester.tap(
        find.byKey(const Key('save_booking_confirmation_button')),
      );
      await tester.pumpAndSettle();

      final savedDoc = await fakeFirestore
          .collection('artists')
          .doc(artistUid)
          .collection('private')
          .doc('settings')
          .get();
      expect(savedDoc.data()?['flashBookingConfirmationEnabled'], isTrue);
      expect(
        savedDoc.data()?['flashBookingConfirmationMessage'],
        equals(ArtistRepository.defaultFlashBookingConfirmationMessage),
      );
    },
  );

  testWidgets(
    'Reset to Default restores default Flash booking confirmation message',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: ArtistBookingConfirmationMessageScreen(
            initialEnabled: true,
            initialMessage: 'Temporary custom note',
            currentUid: 'artist_confirm_3',
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('booking_confirmation_reset_button')),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(ArtistRepository.defaultFlashBookingConfirmationMessage),
        findsNWidgets(2),
      );
    },
  );
}
