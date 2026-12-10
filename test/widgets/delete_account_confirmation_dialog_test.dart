import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flash_ink/widgets/delete_account_confirmation_dialog.dart';

void main() {
  Widget buildHost({
    required bool includesArtistProfile,
    required ValueChanged<bool> onResult,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            key: const Key('open_delete_dialog_button'),
            onPressed: () async {
              final confirmed = await DeleteAccountConfirmationDialog.show(
                context,
                includesArtistProfile: includesArtistProfile,
              );
              onResult(confirmed);
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
  }

  group('DeleteAccountConfirmationDialog', () {
    testWidgets(
      'Client-only mode keeps Delete Account disabled until checkbox is checked',
      (tester) async {
        bool? result;
        await tester.pumpWidget(
          buildHost(
            includesArtistProfile: false,
            onResult: (value) => result = value,
          ),
        );

        await tester.tap(find.byKey(const Key('open_delete_dialog_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('delete_account_dialog')), findsOneWidget);
        expect(find.byKey(const Key('delete_account_impact_list')), findsOneWidget);
        expect(
          find.textContaining('client profile, preferences, and profile photo'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Artist & Client profiles'),
          findsNothing,
        );

        // Checkbox starts unchecked and confirm button is disabled
        final checkboxBefore = tester.widget<Checkbox>(
          find.byKey(const Key('delete_account_acknowledge_checkbox')),
        );
        expect(checkboxBefore.value, isFalse);

        final confirmBtnBefore = tester.widget<ElevatedButton>(
          find.byKey(const Key('delete_account_confirm_button')),
        );
        expect(confirmBtnBefore.onPressed, isNull);

        // Tapping disabled Delete Account does nothing
        await tester.tap(find.byKey(const Key('delete_account_confirm_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('delete_account_dialog')), findsOneWidget);
        expect(result, isNull);

        // Checking the acknowledgment checkbox unlocks the button
        await tester.tap(
          find.byKey(const Key('delete_account_acknowledge_checkbox')),
        );
        await tester.pumpAndSettle();

        final confirmBtnAfter = tester.widget<ElevatedButton>(
          find.byKey(const Key('delete_account_confirm_button')),
        );
        expect(confirmBtnAfter.onPressed, isNotNull);

        // Unchecking locks it again
        await tester.tap(
          find.byKey(const Key('delete_account_acknowledge_tile')),
        );
        await tester.pumpAndSettle();
        final confirmBtnReDisabled = tester.widget<ElevatedButton>(
          find.byKey(const Key('delete_account_confirm_button')),
        );
        expect(confirmBtnReDisabled.onPressed, isNull);

        // Re-check via tile and confirm
        await tester.tap(
          find.byKey(const Key('delete_account_acknowledge_tile')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('delete_account_confirm_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('delete_account_dialog')), findsNothing);
        expect(result, isTrue);
      },
    );

    testWidgets(
      'Artist mode shows Artist & Client impact summary and Cancel returns false',
      (tester) async {
        bool? result;
        await tester.pumpWidget(
          buildHost(
            includesArtistProfile: true,
            onResult: (value) => result = value,
          ),
        );

        await tester.tap(find.byKey(const Key('open_delete_dialog_button')));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('both your Artist and Client profiles'),
          findsOneWidget,
        );
        expect(
          find.textContaining('flash artwork, portfolio photos, and claimed username'),
          findsOneWidget,
        );
        expect(
          find.textContaining('schedule, waitlist, notifications'),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('delete_account_cancel_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('delete_account_dialog')), findsNothing);
        expect(result, isFalse);
      },
    );
  });
}
