import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flash_ink/services/auth_service.dart';
import 'package:flash_ink/widgets/reauthentication_bottom_sheet.dart';

class _PhoneTestUser extends Fake implements User {
  @override
  String get uid => 'phone_kbd_user';

  @override
  String? get phoneNumber => '+15550192834';
}

class _FakeAuthService extends AuthService {
  final _PhoneTestUser _user = _PhoneTestUser();

  @override
  User? get currentUser => _user;

  @override
  List<String> get currentUserProviders => ['phone'];

  @override
  bool get isGuest => false;

  @override
  Future<void> sendPhoneReauthCode({
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(Exception error) onVerificationFailed,
    void Function(PhoneAuthCredential credential)? onVerificationCompleted,
  }) async {
    onCodeSent('vid_kbd_test', null);
  }
}

void main() {
  group('ReauthenticationBottomSheet Keyboard Avoidance Tests', () {
    testWidgets('Renders seamless keyboard spacer and hairline divider without external padding', (tester) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3.0;
      tester.view.padding = const FakeViewPadding(bottom: 102);
      tester.view.viewPadding = const FakeViewPadding(bottom: 102);
      tester.view.viewInsets = const FakeViewPadding(bottom: 900); // 300 pt keyboard
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetPadding();
        tester.view.resetViewPadding();
        tester.view.resetViewInsets();
      });

      final authService = _FakeAuthService();

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              viewPadding: EdgeInsets.only(bottom: 34),
              viewInsets: EdgeInsets.only(bottom: 300),
            ),
            child: Scaffold(
              body: Builder(
                builder: (context) {
                  return ElevatedButton(
                    onPressed: () {
                      ReauthenticationBottomSheet.show(
                        context: context,
                        authService: authService,
                      );
                    },
                    child: const Text('Open Sheet'),
                  );
                },
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Sheet'));
      await tester.pumpAndSettle();

      // Send verification code so the SMS code text field is displayed
      await tester.tap(find.byKey(const Key('reauth_send_code_button')));
      await tester.pumpAndSettle();

      // Verify the sheet content is present
      expect(find.text('Security Verification'), findsOneWidget);
      expect(find.byKey(const Key('reauth_sms_code_field')), findsOneWidget);

      // Verify hairline divider and keyboard spacer are rendered
      expect(find.byKey(const Key('sheet_keyboard_hairline_divider')), findsOneWidget);
      expect(find.byKey(const Key('sheet_keyboard_spacer')), findsOneWidget);

      final spacer = tester.widget<SizedBox>(find.byKey(const Key('sheet_keyboard_spacer')));
      expect(spacer.height, equals(300.0));

      // Verify SingleChildScrollView has onDrag keyboard dismissal
      final scrollView = tester.widget<SingleChildScrollView>(
        find.descendant(
          of: find.byType(ReauthenticationBottomSheet),
          matching: find.byType(SingleChildScrollView),
        ),
      );
      expect(
        scrollView.keyboardDismissBehavior,
        equals(ScrollViewKeyboardDismissBehavior.onDrag),
      );
    });
  });
}
