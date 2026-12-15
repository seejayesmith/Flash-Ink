import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flash_ink/features/auth/presentation/controllers/auth_troubleshooting_controller.dart';
import 'package:flash_ink/features/auth/presentation/screens/auth_lockout_screen.dart';
import 'package:flash_ink/theme/app_theme.dart';

class _PreviewLockoutController extends AuthTroubleshootingController {
  @override
  AuthTroubleshootingState build() {
    return const AuthTroubleshootingState.rateLimited(
      870, // 14:30 remaining
      errorMessage: 'Too many requests.',
    );
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ProviderScope(
      overrides: [
        authTroubleshootingControllerProvider.overrideWith(
          _PreviewLockoutController.new,
        ),
      ],
      child: MaterialApp(
        title: 'Auth Lockout Preview',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.darkTheme(),
        home: Scaffold(
          backgroundColor: const Color(0xFF0A0B0B),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: const AuthLockoutScreen(),
            ),
          ),
        ),
      ),
    ),
  );
}
