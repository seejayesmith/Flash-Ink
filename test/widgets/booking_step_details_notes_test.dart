import 'package:flash_ink/screens/booking/widgets/booking_step_details.dart';
import 'package:flash_ink/theme/app_icons.dart';
import 'package:flash_ink/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget buildSubject({
    required TextEditingController notesController,
    VoidCallback? onFieldChanged,
  }) {
    return MaterialApp(
      theme: AppTheme.darkTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: BookingStepDetails(
            nameController: TextEditingController(text: 'Alex Rivers'),
            phoneController: TextEditingController(text: '(555) 234-5678'),
            emailController:
                TextEditingController(text: 'alex.rivers@example.com'),
            notesController: notesController,
            isUserPhoneVerified: true,
            agreedToPolicies: false,
            onFieldChanged: onFieldChanged ?? () {},
            onVerifyPhoneTap: () {},
            onAgreedChanged: (_) {},
          ),
        ),
      ),
    );
  }

  testWidgets(
      'renders boxed notes field with top-left icon, inner placeholder, '
      'focus border, and 500-char counter', (tester) async {
    final notesController = TextEditingController();
    addTearDown(notesController.dispose);

    var changeCount = 0;
    await tester.pumpWidget(
      buildSubject(
        notesController: notesController,
        onFieldChanged: () => changeCount++,
      ),
    );

    final boxFinder = find.byKey(const Key('booking_notes_box'));
    final fieldFinder = find.byKey(const Key('booking_notes_field'));
    final counterFinder = find.byKey(const Key('booking_notes_counter'));

    expect(boxFinder, findsOneWidget);
    expect(fieldFinder, findsOneWidget);
    expect(counterFinder, findsOneWidget);

    // Fixed 128px height matching Figma spec.
    expect(tester.getSize(boxFinder).height, 128.0);

    // Subtle note icon is present inside the boxed container.
    expect(
      find.descendant(of: boxFinder, matching: find.byIcon(AppIcons.note)),
      findsOneWidget,
    );

    // Placeholder lives inside the TextField (no external label above it).
    final textField = tester.widget<TextField>(fieldFinder);
    expect(
      textField.decoration?.hintText,
      'Special Notes or Allergies (optional)',
    );
    expect(textField.expands, isTrue);
    expect(textField.maxLength, 500);
    expect(find.text('0/500'), findsOneWidget);

    // Unfocused border uses the subtle card border.
    final unfocusedDecoration =
        tester.widget<AnimatedContainer>(boxFinder).decoration! as BoxDecoration;
    expect(unfocusedDecoration.color, AppTheme.cardBackground);
    expect(
      (unfocusedDecoration.border! as Border).top.color,
      const Color(0xFF2B2F2F),
    );

    // Tapping focuses the field and switches the border to neutral white.
    await tester.tap(boxFinder);
    await tester.pumpAndSettle();

    final focusedDecoration =
        tester.widget<AnimatedContainer>(boxFinder).decoration! as BoxDecoration;
    expect(
      (focusedDecoration.border! as Border).top.color,
      AppTheme.textPrimary,
    );

    // Typing updates the live character counter and fires onFieldChanged.
    await tester.enterText(fieldFinder, 'Latex allergy');
    await tester.pump();
    expect(find.text('13/500'), findsOneWidget);
    expect(changeCount, greaterThan(0));

    // Enforces 500-character maximum.
    final overLimitText = 'a' * 550;
    await tester.enterText(fieldFinder, overLimitText);
    await tester.pump();
    expect(notesController.text.length, 500);
    expect(find.text('500/500'), findsOneWidget);
  });
}
