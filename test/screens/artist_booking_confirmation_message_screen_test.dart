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
    'Shows validation warning when enabled with empty text and allows saving when toggled off',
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

      // Clear text while enabled -> warning shown and save disabled
      await tester.enterText(
        find.byKey(const Key('booking_confirmation_message_field')),
        '   ',
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Enter a message or turn off auto-send before saving.'),
        findsOneWidget,
      );

      // Toggle switch off -> warning disappears and save works
      final switchWidget = tester.widget<FlashSwitch>(
        find.byKey(const Key('booking_confirmation_enabled_switch')),
      );
      switchWidget.onChanged?.call(false);
      await tester.pumpAndSettle();

      expect(
        find.text('Enter a message or turn off auto-send before saving.'),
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
      expect(savedDoc.data()?['flashBookingConfirmationEnabled'], isFalse);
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
