import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_stripe/flutter_stripe.dart';

import 'core/utils/device_corner_radius.dart';
import 'theme/app_theme.dart';

import 'firebase_options.dart';
import 'screens/splash_screen.dart';
import 'services/auth/email_link_coordinator.dart';
import 'services/notification_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Lock orientation to portrait mode only
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);
  
  // Load environment secrets
  try {
    await dotenv.load(fileName: ".env");
  } catch (_) {
    // If .env is missing in certain environments, continue gracefully
  }

  // Initialize Stripe SDK if configured
  final stripePublishableKey = dotenv.env['STRIPE_PUBLISHABLE_KEY'];
  if (stripePublishableKey != null && stripePublishableKey.isNotEmpty) {
    Stripe.publishableKey = stripePublishableKey;
    Stripe.merchantIdentifier = dotenv.env['STRIPE_MERCHANT_IDENTIFIER'] ?? 'merchant.com.seejaye.flash_ink';
    try {
      await Stripe.instance.applySettings();
    } catch (_) {
      // In tests or unsupported environments, continue gracefully
    }
  }
  
  // Initialize Firebase
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  // Initialize push & local notifications
  try {
    await NotificationService.initialize();
  } catch (_) {}

  // Cap image cache to prevent Jetsam memory terminations on iOS devices
  PaintingBinding.instance.imageCache.maximumSizeBytes = 80 << 20; // 80 MB limit
  PaintingBinding.instance.imageCache.maximumSize = 60; // 60 image limit

  // Pre-fetch native display corner radii after the first window layout.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    DeviceCornerRadius.warmUp();
  });

  runApp(const ProviderScope(child: MyApp()));
}

class MyApp extends StatefulWidget {
  final Duration splashDelay;

  const MyApp({
    super.key,
    this.splashDelay = const Duration(seconds: 2),
  });

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late final bool _isWidgetTest =
      WidgetsBinding.instance.runtimeType.toString().contains('Test');

  @override
  void initState() {
    super.initState();
    if (!_isWidgetTest) {
      WidgetsBinding.instance.addObserver(this);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          EmailLinkCoordinator.instance.start(navigatorKey: _navigatorKey);
        }
      });
    }
  }

  @override
  void dispose() {
    if (!_isWidgetTest) {
      WidgetsBinding.instance.removeObserver(this);
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(NotificationService.handleAppResumed());
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'Flash Ink',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme(),
      builder: (context, child) {
        return Stack(
          children: [
            child ?? const SizedBox.shrink(),
            ValueListenableBuilder<bool>(
              valueListenable: EmailLinkCoordinator.instance.isHandlingLink,
              builder: (context, isHandling, _) {
                if (!isHandling) return const SizedBox.shrink();
                return ColoredBox(
                  color: Colors.black.withAlpha(185),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 20,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E2020),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: const Color(0xFF4D4530),
                            width: 1.5,
                          ),
                        ),
                        child: const Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(
                              valueColor: AlwaysStoppedAnimation<Color>(
                                Color(0xFFEEC200),
                              ),
                            ),
                            SizedBox(height: 14),
                            Text(
                              'Signing you in...',
                              style: TextStyle(
                                color: Color(0xFFF9FAFA),
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
      home: SplashScreen(delay: widget.splashDelay),
    );
    final hasScope = context.findAncestorWidgetOfExactType<ProviderScope>() !=
            null ||
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
            null;
    return hasScope ? app : ProviderScope(child: app);
  }
}
