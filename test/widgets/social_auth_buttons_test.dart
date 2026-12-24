import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flash_ink/widgets/social_auth_buttons.dart';
import 'package:flash_ink/theme/app_icons.dart';

void main() {
  group('SocialAuthButtons Widget Tests', () {
    testWidgets('Renders GoogleSignInButton with label and handles tap', (tester) async {
      bool tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: GoogleSignInButton(
                onPressed: () => tapped = true,
              ),
            ),
          ),
        ),
      );

      final buttonFinder = find.byKey(const Key('google_sign_in_button'));
      expect(buttonFinder, findsOneWidget);
      expect(find.byType(GoogleLogo), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);

      await tester.tap(buttonFinder);
      await tester.pump();
      expect(tapped, isTrue);
    });

    testWidgets('GoogleSignInButton displays progress indicator when loading', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: GoogleSignInButton(
                isLoading: true,
                onPressed: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('Renders AppleSignInButton with label and handles tap', (tester) async {
      bool tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AppleSignInButton(
                onPressed: () => tapped = true,
              ),
            ),
          ),
        ),
      );

      final buttonFinder = find.byKey(const Key('apple_sign_in_button'));
      expect(buttonFinder, findsOneWidget);
      expect(find.byIcon(AppIcons.apple), findsOneWidget);
      expect(find.text('Continue with Apple'), findsOneWidget);

      await tester.tap(buttonFinder);
      await tester.pump();
      expect(tapped, isTrue);
    });

    testWidgets('AppleSignInButton displays progress indicator when loading', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AppleSignInButton(
                isLoading: true,
                onPressed: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('SocialAuthButtons stacks Google above Apple and handles taps', (tester) async {
      bool googleTapped = false;
      bool appleTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SocialAuthButtons(
                onGooglePressed: () => googleTapped = true,
                onApplePressed: () => appleTapped = true,
              ),
            ),
          ),
        ),
      );

      final googleFinder = find.byType(GoogleSignInButton);
      final appleFinder = find.byType(AppleSignInButton);
      expect(googleFinder, findsOneWidget);
      expect(appleFinder, findsOneWidget);
      expect(
        tester.getTopLeft(googleFinder).dy,
        lessThan(tester.getTopLeft(appleFinder).dy),
      );

      await tester.tap(find.byKey(const Key('google_sign_in_button')));
      await tester.pump();
      expect(googleTapped, isTrue);

      await tester.tap(find.byKey(const Key('apple_sign_in_button')));
      await tester.pump();
      expect(appleTapped, isTrue);
    });
  });
}
