import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../features/auth/presentation/screens/account_recovery_hub_screen.dart';
import '../features/onboarding/shared/age_denied_screen.dart';
import '../features/onboarding/shared/age_verification_screen.dart';
import '../services/age_verification_service.dart';
import '../services/auth/auth_formatters.dart';
import '../services/auth/dev_mock_user.dart';
import '../services/auth/email_link_coordinator.dart';
import '../services/auth_service.dart';
import '../theme/app_buttons.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import 'adaptive_glass_container.dart';
import 'app_underlined_field.dart';
import 'fade_page_route.dart';
import 'social_auth_buttons.dart';

/// Contextual trigger type for guest auth gating prompts.
enum AuthActionPromptType {
  favoriteArtist,
  favoriteArtwork,
  bookFlash,
  customRequest,
  waitlist,
}

extension AuthActionPromptTypeExtension on AuthActionPromptType {
  String get title {
    switch (this) {
      case AuthActionPromptType.favoriteArtist:
        return 'Save Your Favorites';
      case AuthActionPromptType.favoriteArtwork:
        return 'Save This Artwork';
      case AuthActionPromptType.bookFlash:
        return 'Book Your Flash Piece';
      case AuthActionPromptType.customRequest:
        return 'Submit Custom Request';
      case AuthActionPromptType.waitlist:
        return 'Join VIP Waitlist';
    }
  }

  String get description {
    switch (this) {
      case AuthActionPromptType.favoriteArtist:
        return 'Create an account to save artists, bookmark designs, and sync favorites across devices.';
      case AuthActionPromptType.favoriteArtwork:
        return 'Create an account to bookmark flash pieces, track availability, and view them anytime.';
      case AuthActionPromptType.bookFlash:
        return 'Create an account to reserve this flash design, select your appointment date, and confirm your booking.';
      case AuthActionPromptType.customRequest:
        return 'Create an account to share your concept, upload reference photos, and collaborate with the artist.';
      case AuthActionPromptType.waitlist:
        return 'Create an account to receive priority notifications and early access when books open.';
    }
  }

  IconData get icon {
    switch (this) {
      case AuthActionPromptType.favoriteArtist:
        return Icons.favorite_rounded;
      case AuthActionPromptType.favoriteArtwork:
        return Icons.favorite_rounded;
      case AuthActionPromptType.bookFlash:
        return Icons.bolt_rounded;
      case AuthActionPromptType.customRequest:
        return Icons.edit_note_rounded;
      case AuthActionPromptType.waitlist:
        return Icons.stars_rounded;
    }
  }
}

/// A branded liquid glass bottom sheet modal prompting guest clients
/// to upgrade/create an account before performing gated actions.
class GuestAuthPromptBottomSheet extends StatefulWidget {
  final AuthActionPromptType actionType;
  final AuthService? authService;

  const GuestAuthPromptBottomSheet({
    super.key,
    required this.actionType,
    this.authService,
  });

  /// Check whether the current user is authenticated and 18+ age-verified.
  ///
  /// If guest, displays this bottom sheet to sign up/link first. Once signed
  /// into a permanent account, verifies that the user is not `ageBlocked` and
  /// has completed 18+ age verification (prompting [AgeVerificationScreen]
  /// inline if needed) before returning `true`.
  static Future<bool> ensureAuthenticated(
    BuildContext context, {
    required AuthActionPromptType actionType,
    AuthService? authService,
    FirebaseFirestore? firestore,
    AgeVerificationService? ageVerificationService,
    DateTime Function()? nowProvider,
  }) async {
    final auth = authService ?? AuthService();
    if (auth.isGuest) {
      final upgraded = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => GuestAuthPromptBottomSheet(
          actionType: actionType,
          authService: auth,
        ),
      );
      if (upgraded != true || !context.mounted) {
        return false;
      }
    }

    return _ensureAgeVerified(
      context,
      authService: auth,
      firestore: firestore,
      ageVerificationService: ageVerificationService,
      nowProvider: nowProvider,
    );
  }

  static Future<bool> _ensureAgeVerified(
    BuildContext context, {
    required AuthService authService,
    FirebaseFirestore? firestore,
    AgeVerificationService? ageVerificationService,
    DateTime Function()? nowProvider,
  }) async {
    final user = authService.currentUser;
    if (user == null) {
      return false;
    }
    bool isAnonymous = false;
    try {
      isAnonymous = user.isAnonymous;
    } catch (_) {}
    if (isAnonymous) {
      return false;
    }

    // In local mock/unit tests without an injected Firestore, treat DevMockUser
    // as pre-verified so non-age tests aren't blocked by missing Firebase state.
    if (user is DevMockUser && firestore == null) {
      return true;
    }

    FirebaseFirestore? resolvedDb = firestore;
    if (resolvedDb == null && Firebase.apps.isNotEmpty) {
      try {
        resolvedDb = FirebaseFirestore.instance;
      } catch (_) {}
    }

    Map<String, dynamic>? data;
    if (resolvedDb != null) {
      try {
        final doc = await resolvedDb
            .collection('users')
            .doc(user.uid)
            .get()
            .timeout(const Duration(seconds: 6));
        data = doc.data();
      } catch (_) {
        data = null;
      }
    }

    if (!context.mounted) return false;

    String? email;
    try {
      email = user.email;
    } catch (_) {}

    if (data != null && data['ageBlocked'] == true) {
      try {
        await authService.signOut();
      } catch (_) {}
      if (!context.mounted) return false;
      Navigator.pushAndRemoveUntil(
        context,
        FadePageRoute(
          builder: (_) => AgeDeniedScreen(
            authService: authService,
            initialEmail: email,
          ),
        ),
        (route) => false,
      );
      return false;
    }

    final bool isAgeVerified = data != null &&
        data['ageVerified'] == true &&
        data['dateOfBirth'] is String &&
        (data['dateOfBirth'] as String).trim().isNotEmpty;
    if (isAgeVerified) {
      return true;
    }

    final verified = await Navigator.push<bool>(
      context,
      FadePageRoute(
        builder: (routeContext) => AgeVerificationScreen(
          user: user,
          defaultRole: 'client',
          authService: authService,
          firestore: resolvedDb,
          ageVerificationService: ageVerificationService,
          nowProvider: nowProvider,
          onVerified: () => Navigator.of(routeContext).pop(true),
          onCancel: () => Navigator.of(routeContext).pop(false),
        ),
      ),
    );
    return verified == true;
  }

  @override
  State<GuestAuthPromptBottomSheet> createState() =>
      _GuestAuthPromptBottomSheetState();
}

class _GuestAuthPromptBottomSheetState extends State<GuestAuthPromptBottomSheet> {
  static const int _defaultResendCooldownSeconds = 60;

  late final AuthService _authService;

  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();

  bool _showEmailFields = false;
  bool _linkSent = false;
  String _sentEmail = '';
  int _resendCooldown = 0;
  Timer? _resendTimer;
  bool _isLoading = false;
  bool _isGoogleLoading = false;
  bool _isAppleLoading = false;
  String? _errorMessage;
  StreamSubscription<bool>? _guestLinkSub;

  @override
  void initState() {
    super.initState();
    _authService = widget.authService ?? AuthService();
    EmailLinkCoordinator.instance.registerGuestListener();
    _guestLinkSub = EmailLinkCoordinator.instance.onGuestLinkCompleted.listen((completed) {
      if (completed && mounted) {
        Navigator.of(context).pop(true);
      }
    });
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    EmailLinkCoordinator.instance.unregisterGuestListener();
    _guestLinkSub?.cancel();
    _emailController.dispose();
    super.dispose();
  }

  void _startResendCooldown() {
    _resendTimer?.cancel();
    setState(() => _resendCooldown = _defaultResendCooldownSeconds);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendCooldown <= 1) {
        timer.cancel();
        _resendTimer = null;
        setState(() => _resendCooldown = 0);
      } else {
        setState(() => _resendCooldown -= 1);
      }
    });
  }

  Future<void> _handleOAuth(Future<dynamic> Function() oAuthCall, {bool isGoogle = false, bool isApple = false}) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      if (isGoogle) _isGoogleLoading = true;
      if (isApple) _isAppleLoading = true;
    });

    try {
      final credential = await oAuthCall();
      if (credential != null && mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString().replaceAll('Exception: ', '');
        });
      }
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

  Future<void> _handleEmailAuth() async {
    if (_linkSent) {
      if (_resendCooldown > 0) return;
      final targetEmail =
          _sentEmail.isNotEmpty ? _sentEmail : _emailController.text.trim();
      if (targetEmail.isEmpty) return;
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
      try {
        await _authService.sendSignInLinkToEmail(
          targetEmail,
          intent: 'linkGuest',
        );
        if (mounted) {
          _startResendCooldown();
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _errorMessage = e.toString().replaceAll('Exception: ', '');
          });
        }
      } finally {
        if (mounted) {
          setState(() => _isLoading = false);
        }
      }
      return;
    }

    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final email = _emailController.text.trim();
      await _authService.sendSignInLinkToEmail(
        email,
        intent: 'linkGuest',
      );
      if (mounted) {
        setState(() {
          _linkSent = true;
          _sentEmail = email;
        });
        _startResendCooldown();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString().replaceAll('Exception: ', '');
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdaptiveGlassContainer.bottomSheet(
      topRadius: AppRadius.radiusSheet,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.spaceLg,
        14,
        AppSpacing.spaceLg,
        AppSpacing.spaceLg,
      ),
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top drag pill
                Center(
                  child: Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFF4D5252),
                      borderRadius: BorderRadius.circular(AppRadius.dragHandle),
                    ),
                  ),
                ),
                AppGaps.gapLg,

                // Icon + Header Badge
                Center(
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFFEEC200).withAlpha(30),
                      border: Border.all(
                        color: const Color(0xFFEEC200).withAlpha(120),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFEEC200).withAlpha(25),
                          blurRadius: 16,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: Icon(
                      widget.actionType.icon,
                      color: const Color(0xFFEEC200),
                      size: 28,
                    ),
                  ),
                ),
                AppGaps.gapMd,

                // Title & Subtitle
                Text(
                  widget.actionType.title,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    color: const Color(0xFFF9FAFA),
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                AppGaps.gapXs,
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    widget.actionType.description,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFF919696),
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ),
                AppGaps.gapLg,

                // Error message if any
                if (_errorMessage != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444).withAlpha(30),
                      borderRadius: BorderRadius.circular(AppRadius.radiusSm),
                      border: Border.all(color: const Color(0xFFEF4444).withAlpha(120)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.error_outline, color: Color(0xFFEF4444), size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _errorMessage!,
                            style: GoogleFonts.plusJakartaSans(
                              color: const Color(0xFFFCA5A5),
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  AppGaps.gapMd,
                ],

                // Social Auth Row (Google & Apple)
                SocialAuthRow(
                  onGooglePressed: () => _handleOAuth(
                    _authService.linkWithGoogle,
                    isGoogle: true,
                  ),
                  onApplePressed: () => _handleOAuth(
                    _authService.linkWithApple,
                    isApple: true,
                  ),
                  isLoading: _isLoading,
                  isGoogleLoading: _isGoogleLoading,
                  isAppleLoading: _isAppleLoading,
                ),
                AppGaps.gapMd,

                // Divider
                const SocialAuthDivider(),
                AppGaps.gapMd,

                // Expandable Email Auth Section
                if (!_showEmailFields)
                  AppButtons.primaryCTA(
                    icon: Icons.mail_outline_rounded,
                    text: 'Continue with Email',
                    backgroundColor: const Color(0xFF262929),
                    foregroundColor: const Color(0xFFF9FAFA),
                    onPressed: _isLoading ? null : () {
                      setState(() {
                        _showEmailFields = true;
                      });
                    },
                  )
                else if (!_linkSent) ...[
                  Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppUnderlinedTextField(
                          key: const Key('guest_email_link_field'),
                          label: 'Email Address',
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          hintText: 'you@example.com',
                          prefixIcon: Icons.email_outlined,
                          validator: (v) {
                            final trimmed = v?.trim() ?? '';
                            if (trimmed.isEmpty ||
                                !AuthFormatters.recoveryEmailPattern
                                    .hasMatch(trimmed)) {
                              return 'Enter a valid email address';
                            }
                            return null;
                          },
                        ),
                        AppGaps.gapMd,
                        AppButtons.primaryCTA(
                          key: const Key('guest_send_email_link_cta'),
                          text: 'Send Sign-In Link',
                          isLoading: _isLoading && !_isGoogleLoading && !_isAppleLoading,
                          backgroundColor: const Color(0xFFEEC200),
                          foregroundColor: const Color(0xFF121414),
                          onPressed: _isLoading ? null : _handleEmailAuth,
                        ),
                      ],
                    ),
                  ),
                ] else ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E2020),
                      borderRadius: BorderRadius.circular(AppRadius.radiusMd),
                      border: Border.all(
                        color: const Color(0xFFEEC200).withAlpha(110),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.mark_email_read_outlined,
                              color: Color(0xFFEEC200),
                              size: 22,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Check your inbox',
                                style: GoogleFonts.plusJakartaSans(
                                  color: const Color(0xFFF9FAFA),
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        AppGaps.gapXs,
                        Text(
                          'We sent a sign-in link to $_sentEmail. Tap the link in your email to finish signing in.',
                          style: GoogleFonts.plusJakartaSans(
                            color: const Color(0xFF919696),
                            fontSize: 13,
                            height: 1.4,
                          ),
                        ),
                        AppGaps.gapMd,
                        AppButtons.primaryCTA(
                          key: const Key('guest_resend_email_link_button'),
                          text: _resendCooldown > 0
                              ? 'Resend Link (${_resendCooldown}s)'
                              : 'Resend Link',
                          isLoading: _isLoading && !_isGoogleLoading && !_isAppleLoading,
                          backgroundColor: const Color(0xFFEEC200),
                          foregroundColor: const Color(0xFF121414),
                          onPressed: (_isLoading || _resendCooldown > 0)
                              ? null
                              : _handleEmailAuth,
                        ),
                        AppGaps.gapXs,
                        Center(
                          child: TextButton(
                            key: const Key('guest_change_email_button'),
                            style: TextButton.styleFrom(
                              minimumSize: const Size(48, 48),
                              tapTargetSize: MaterialTapTargetSize.padded,
                            ),
                            onPressed: _isLoading
                                ? null
                                : () {
                                    _resendTimer?.cancel();
                                    _resendTimer = null;
                                    setState(() {
                                      _linkSent = false;
                                      _resendCooldown = 0;
                                      _errorMessage = null;
                                    });
                                  },
                            child: Text(
                              'Change Email',
                              style: GoogleFonts.plusJakartaSans(
                                color: const Color(0xFFD8DDDD),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // "Maybe Later" Cancel Option
                Center(
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    children: [
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          tapTargetSize: MaterialTapTargetSize.padded,
                        ),
                        onPressed: _isLoading ? null : () => Navigator.of(context).pop(false),
                        child: Text(
                          'Maybe Later',
                          style: GoogleFonts.plusJakartaSans(
                            color: const Color(0xFF6B7272),
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const Text('•', style: TextStyle(color: Color(0xFF4D5252))),
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          tapTargetSize: MaterialTapTargetSize.padded,
                        ),
                        onPressed: _isLoading
                            ? null
                            : () {
                                Navigator.of(context).pop(false);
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
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            decoration: TextDecoration.underline,
                            decorationColor: const Color(0xFF8C9191),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
  }
}
