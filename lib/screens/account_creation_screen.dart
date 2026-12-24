import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../features/auth/presentation/screens/account_recovery_hub_screen.dart';
import '../features/auth/presentation/screens/auth_lockout_screen.dart';
import '../features/auth/presentation/sheets/account_collision_sheet.dart';
import '../features/auth/presentation/widgets/unified_auth_input_field.dart';
import '../features/referrals/domain/models/client_referral_summary.dart';
import '../features/referrals/presentation/widgets/signup_referral_section.dart';
import '../widgets/fade_page_route.dart';
import '../widgets/flash_logo.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../config/dev_config.dart';
import '../services/auth_service.dart';
import '../theme/app_spacing.dart';
import '../theme/app_radius.dart';
import '../theme/app_buttons.dart';
import '../theme/app_theme.dart';
import 'email_auth_screen.dart';
import 'main_feed_screen.dart';
import 'phone_verification_screen.dart';
import '../widgets/flash_glass_app_bar.dart';
import '../widgets/flash_snack_bar.dart';
import '../widgets/flow_page_layout.dart';
import '../widgets/social_auth_buttons.dart';
import 'auth_routing.dart';
import 'profile_setup_screen.dart';
import 'artist_onboarding/artist_info_screen.dart';
import 'package:flash_ink/theme/app_icons.dart';

class AccountCreationScreen extends StatefulWidget {
  final String? role;
  final bool isSignInOnly;
  final AuthService? authService;
  final String? initialReferralCode;
  final String? initialReferrerLabel;

  const AccountCreationScreen({
    super.key,
    this.role,
    this.isSignInOnly = false,
    this.authService,
    this.initialReferralCode,
    this.initialReferrerLabel,
  });

  @override
  State<AccountCreationScreen> createState() => _AccountCreationScreenState();
}

class _AccountCreationScreenState extends State<AccountCreationScreen> {
  static const String _pendingReferralCodeKey = 'pending_referral_code';

  late final AuthService _authService = widget.authService ?? AuthService();
  final _formKey = GlobalKey<FormState>();
  final _identifierController = TextEditingController();
  bool _isLoading = false;
  bool _isGoogleLoading = false;
  bool _isAppleLoading = false;
  String? _errorMessage;
  String? _appliedReferralCode;
  bool _hadStoredReferralCode = false;

  @override
  void initState() {
    super.initState();
    final rawInitial = widget.initialReferralCode?.trim() ?? '';
    if (rawInitial.isNotEmpty) {
      _appliedReferralCode =
          ClientReferralSummary.validateReferralCodeFormat(rawInitial) ??
              rawInitial.toUpperCase();
      _persistPendingReferralCode(_appliedReferralCode);
    }
  }

  Future<void> _persistPendingReferralCode(String? code) async {
    final trimmed = code?.trim() ?? '';
    if (trimmed.isEmpty && !_hadStoredReferralCode) {
      return;
    }
    _hadStoredReferralCode = trimmed.isNotEmpty;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (trimmed.isNotEmpty) {
        await prefs.setString(_pendingReferralCodeKey, trimmed);
      } else {
        await prefs.remove(_pendingReferralCodeKey);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _identifierController.dispose();
    super.dispose();
  }



  void _showErrorSnackBar(String message) {
    if (!mounted) return;
    FlashSnackBar.showError(context, message);
  }

  Future<void> _handleOAuth(
    Future<UserCredential?> Function() signInMethod, {
    bool isGoogle = false,
    bool isApple = false,
  }) async {
    setState(() {
      _isLoading = true;
      if (isGoogle) _isGoogleLoading = true;
      if (isApple) _isAppleLoading = true;
    });
    unawaited(_persistPendingReferralCode(_appliedReferralCode));
    try {
      final credential = await signInMethod();
      if (credential != null && credential.user != null) {
        try {
          if (Firebase.apps.isNotEmpty) {
            final uid = credential.user!.uid;
            final userRef = FirebaseFirestore.instance.collection('users').doc(uid);
            final existing = await userRef.get();
            await userRef.set({
              'uid': uid,
              if (!existing.exists) 'role': 'client',
              if (widget.role != null) 'onboardingRole': widget.role,
              if (widget.role != null) 'activeMode': widget.role,
            }, SetOptions(merge: true));
          }
        } catch (_) {}

        if (mounted) {
          await AuthRouting.routeUserAfterAuth(
            context, 
            credential.user!, 
            defaultRole: widget.role,
            authService: _authService,
          );
        }
      }
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      if (e.code == 'account-exists-with-different-credential') {
        AccountCollisionSheet.show(
          context: context,
          email: e.email ?? '',
          existingProvider: 'Existing Account',
          newProvider: isGoogle ? 'Google' : 'Apple',
          pendingCredential: e.credential,
        );
        return;
      }
      if (e.code == 'too-many-requests') {
        Navigator.push(
          context,
          FadePageRoute(builder: (_) => const AuthLockoutScreen()),
        );
        return;
      }
      _showErrorSnackBar(e.message ?? e.toString());
    } catch (e) {
      if (!mounted) return;
      final errorMsg = e.toString();
      if (errorMsg.contains('account-exists-with-different-credential')) {
        AccountCollisionSheet.show(
          context: context,
          email: '',
          existingProvider: 'Existing Account',
          newProvider: isGoogle ? 'Google' : 'Apple',
        );
        return;
      }
      if (errorMsg.contains('too-many-requests')) {
        Navigator.push(
          context,
          FadePageRoute(builder: (_) => const AuthLockoutScreen()),
        );
        return;
      }
      _showErrorSnackBar(errorMsg);
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isGoogleLoading = false;
          _isAppleLoading = false;
        });
      }
    }
  }

  void _showAnonymousAuthDisabledDialog(String errorMsg) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1E2020),
          shape: AppShapes.card,
          title: Row(
            children: [
              const Icon(AppIcons.info, color: Color(0xFFEEC200)),
              AppGaps.gapSm,
              Expanded(
                child: Text(
                  'Anonymous Sign-In Disabled',
                  style: GoogleFonts.plusJakartaSans(
                    color: const Color(0xFFF9FAFA),
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Firebase returned: "$errorMsg"\n\n'
                'To enable Anonymous Auth for live Firebase accounts:\n'
                '1. Go to Firebase Console (flash-ink-app)\n'
                '2. Open Authentication > Sign-in method\n'
                '3. Enable "Anonymous" and Save.',
                style: GoogleFonts.plusJakartaSans(
                  color: const Color(0xFF919696),
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel', style: TextStyle(color: Color(0xFF919696))),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                Navigator.pushAndRemoveUntil(
                  context,
                  MaterialPageRoute(
                    builder: (_) => MainFeedScreen(authService: _authService),
                  ),
                  (route) => false,
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFEEC200),
                foregroundColor: const Color(0xFF121414),
              ),
              child: const Text('Proceed to Test Mode'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _handleGuestMode() async {
    setState(() => _isLoading = true);
    unawaited(_persistPendingReferralCode(_appliedReferralCode));
    try {
      final credential = await _authService.signInAnonymously();
      // Save onboardingRole and default client role for anonymous user
      if (credential.user != null) {
        try {
          final uid = credential.user!.uid;
          final userRef = FirebaseFirestore.instance.collection('users').doc(uid);
          final existing = await userRef.get();
          await userRef.set({
            'uid': uid,
            if (!existing.exists) 'role': 'client',
            if (widget.role != null) 'onboardingRole': widget.role,
            'isAnonymous': true,
            'updatedAt': FieldValue.serverTimestamp(),
            'expiresAt': Timestamp.fromDate(
              DateTime.now().add(const Duration(days: 30)),
            ),
          }, SetOptions(merge: true));
        } catch (_) {}
      }

      if (mounted) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(
            builder: (_) => MainFeedScreen(authService: _authService),
          ),
          (route) => false,
        );
      }
    } catch (e) {
      final errorStr = e.toString().replaceAll('Exception: ', '');
      if (errorStr.contains('Anonymous authentication is disabled') ||
          errorStr.contains('restricted to administrators') ||
          errorStr.contains('admin-restricted-operation')) {
        _showAnonymousAuthDisabledDialog(errorStr);
      } else {
        _showErrorSnackBar(errorStr);
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _navigateToEmailAuth({
    String? initialEmail,
    bool linkAlreadySent = false,
  }) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => EmailAuthScreen(
          role: widget.role,
          authService: _authService,
          initialEmail: initialEmail,
          linkAlreadySent: linkAlreadySent,
        ),
      ),
    );
  }

  Future<void> _handleUnifiedContinue() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) return;
    unawaited(_persistPendingReferralCode(_appliedReferralCode));

    final rawInput = _identifierController.text.trim();
    final inputType = detectAuthInputType(rawInput);

    if (inputType == AuthInputType.email) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
      try {
        await _authService.sendSignInLinkToEmail(
          rawInput,
          role: widget.role,
        );
        if (!mounted) return;
        setState(() => _isLoading = false);
        _navigateToEmailAuth(
          initialEmail: rawInput,
          linkAlreadySent: true,
        );
      } catch (e) {
        final errorMsg = e.toString().replaceAll('Exception: ', '');
        if (mounted) {
          if (errorMsg.contains('too-many-requests') ||
              errorMsg.contains('Too many attempts')) {
            setState(() => _isLoading = false);
            Navigator.push(
              context,
              FadePageRoute(builder: (_) => const AuthLockoutScreen()),
            );
            return;
          }
          setState(() {
            _isLoading = false;
            _errorMessage = errorMsg;
          });
          _showErrorSnackBar(errorMsg);
        }
      }
      return;
    }

    if (inputType == AuthInputType.phone) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });

      final formattedNumber = AuthService.formatE164PhoneNumber(rawInput);

      try {
        await _authService.verifyPhoneNumber(
          phoneNumber: formattedNumber,
          onVerificationCompleted: (PhoneAuthCredential credential) async {
            if (!mounted) return;
            setState(() => _isLoading = false);
            final user = _authService.currentUser;
            if (user != null) {
              try {
                await _authService.updatePhoneVerificationStatus(
                  uid: user.uid,
                  phoneNumber: formattedNumber,
                );
              } catch (_) {}
              if (!mounted) return;
              await AuthRouting.routeUserAfterAuth(
                context,
                user,
                defaultRole: widget.role,
                authService: _authService,
              );
            }
          },
          onCodeSent: (String verificationId, int? resendToken) {
            if (!mounted) return;
            setState(() => _isLoading = false);
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => PhoneVerificationScreen(
                  phoneNumber: formattedNumber,
                  verificationId: verificationId,
                  resendToken: resendToken,
                  role: widget.role,
                  authService: _authService,
                ),
              ),
            );
          },
          onVerificationFailed: (Exception error) {
            final errorMsg = error.toString().replaceAll('Exception: ', '');
            if (mounted) {
              if (errorMsg.contains('too-many-requests') ||
                  errorMsg.contains('Too many attempts')) {
                setState(() => _isLoading = false);
                Navigator.push(
                  context,
                  FadePageRoute(builder: (_) => const AuthLockoutScreen()),
                );
                return;
              }
              setState(() {
                _isLoading = false;
                _errorMessage = errorMsg;
              });
              _showErrorSnackBar(errorMsg);
            }
          },
          onCodeAutoRetrievalTimeout: (String verificationId) {
            // Verification ID is retained in AuthService state for manual SMS code entry
          },
        );
      } catch (e) {
        final errorMsg = e.toString().replaceAll('Exception: ', '');
        if (mounted) {
          if (errorMsg.contains('too-many-requests') ||
              errorMsg.contains('Too many attempts')) {
            setState(() => _isLoading = false);
            Navigator.push(
              context,
              FadePageRoute(builder: (_) => const AuthLockoutScreen()),
            );
            return;
          }
          setState(() {
            _isLoading = false;
            _errorMessage = errorMsg;
          });
          _showErrorSnackBar(errorMsg);
        }
      }
    }
  }

  void _handleSkip() {
    if (kEnableDevBypass) {
      if (widget.role == 'artist') {
        AuthService.createDevMockArtist();
      } else {
        AuthService.createDevMockClient();
      }
    }
    if (widget.role == 'artist') {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ArtistInfoScreen(
            authService: _authService,
            signInMethod: ArtistSignInMethod.oauth,
          ),
        ),
      );
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ProfileSetupScreen(
            authService: _authService,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);

    return Scaffold(
      extendBodyBehindAppBar: true,
      resizeToAvoidBottomInset: false,
      backgroundColor: const Color(0xFF121414),
      appBar: FlashGlassAppBar(
        onSkipPressed: (!kEnableDevBypass || _isLoading) ? null : _handleSkip,
        skipButtonKey: const Key('skip_account_creation_button'),
      ),
      body: Stack(
        children: [
          // Background subtle tattoo texture extending edge to edge pinned to full screen
          Positioned(
            top: 0,
            left: 0,
            width: screenSize.width,
            height: screenSize.height,
            child: Image.asset(
              'assets/images/tattoo_setup.png',
              fit: BoxFit.cover,
              cacheWidth: 1080,
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            width: screenSize.width,
            height: screenSize.height,
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withAlpha(230),
                    Colors.black.withAlpha(130),
                    Colors.black.withAlpha(140),
                    Colors.black.withAlpha(210),
                  ],
                  stops: const [0.0, 0.25, 0.60, 1.0],
                ),
              ),
            ),
          ),
          FlowPageLayout(
            crossAxisAlignment: CrossAxisAlignment.center,
            headerWidget: const FlashLogo(
              fontSize: 64,
            ),
            child: Column(
              children: [
                // Unified Email/Phone Input & Primary CTA
                Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      UnifiedAuthInputField(
                          controller: _identifierController,
                          enabled: !_isLoading,
                          onChanged: (_) {
                            if (_errorMessage != null) {
                              setState(() => _errorMessage = null);
                            }
                          },
                          onFieldSubmitted: (_) {
                            if (!_isLoading) {
                              _handleUnifiedContinue();
                            }
                          },
                        ),
                        if (_errorMessage != null) ...[
                          AppGaps.gapSm,
                          Container(
                            key: const Key('account_creation_error_banner'),
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.spaceMd,
                              vertical: AppSpacing.spaceSm,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEF4444).withAlpha(30),
                              borderRadius: AppBorderRadius.md,
                              border: Border.all(color: const Color(0xFFEF4444)),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  AppIcons.error,
                                  color: Color(0xFFEF4444),
                                  size: 18,
                                ),
                                AppGaps.gapSm,
                                Expanded(
                                  child: Text(
                                    _errorMessage!,
                                    style: GoogleFonts.plusJakartaSans(
                                      color: const Color(0xFFEF4444),
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (widget.role != 'artist' && !widget.isSignInOnly)
                          SignupReferralSection(
                            initialReferralCode: widget.initialReferralCode,
                            initialReferrerLabel: widget.initialReferrerLabel,
                            enabled: !_isLoading,
                            onReferralCodeChanged: (code) {
                              setState(() => _appliedReferralCode = code);
                              _persistPendingReferralCode(code);
                            },
                          ),
                        AppGaps.gapMd,
                        AppButtons.primaryCTA(
                          key: const Key('unified_auth_continue_button'),
                          text: 'Continue',
                          isLoading: _isLoading,
                          onPressed: _isLoading ? null : _handleUnifiedContinue,
                          backgroundColor: AppTheme.gold,
                          foregroundColor: AppTheme.onyxBackground,
                        ),
                      ],
                    ),
                ),
                AppGaps.gapLg,
                // Full-width Google & Apple sign-in buttons
                SocialAuthButtons(
                  onGooglePressed: () => _handleOAuth(
                    _authService.signInWithGoogle,
                    isGoogle: true,
                  ),
                  onApplePressed: () => _handleOAuth(
                    _authService.signInWithApple,
                    isApple: true,
                  ),
                  isLoading: _isLoading,
                  isGoogleLoading: _isGoogleLoading,
                  isAppleLoading: _isAppleLoading,
                ),
                if (widget.role != 'artist' && !widget.isSignInOnly) ...[
                  AppGaps.gapLg,
                  // Guest Mode Action
                  TextButton(
                    onPressed: _isLoading ? null : _handleGuestMode,
                    child: Text(
                      'Continue as Guest',
                      style: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFFEEC200),
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.5,
                        decoration: TextDecoration.underline,
                        decorationColor: const Color(0xFFEEC200),
                      ),
                    ),
                  ),
                ],
                AppGaps.gapSm,
                TextButton(
                  key: const Key('account_creation_trouble_link'),
                  onPressed: () {
                    Navigator.push(
                      context,
                      FadePageRoute(
                        builder: (_) => const AccountRecoveryHubScreen(),
                      ),
                    );
                  },
                  child: Text(
                    'Trouble signing in?',
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFF8C9191),
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.underline,
                      decorationColor: const Color(0xFF8C9191),
                    ),
                  ),
                ),
              ],
            ),
          ),
            if (_isLoading)
            Container(
              color: Colors.black54,
              child: const Center(
                child: CircularProgressIndicator(
                  valueColor: AlwaysStoppedAnimation<Color>(Color(0xFFEEC200)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
