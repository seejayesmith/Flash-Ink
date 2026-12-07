import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../config/dev_config.dart';
import '../features/auth/presentation/screens/account_recovery_hub_screen.dart';
import '../features/auth/presentation/screens/auth_lockout_screen.dart';
import '../services/auth/auth_formatters.dart';
import '../services/auth_service.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../widgets/adaptive_glass_container.dart';
import '../widgets/app_underlined_field.dart';
import '../widgets/fade_page_route.dart';
import '../widgets/flash_glass_app_bar.dart';
import '../widgets/flash_logo.dart';
import '../widgets/flash_snack_bar.dart';
import '../widgets/pinned_bottom_action_scaffold.dart';
import 'artist_onboarding/artist_info_screen.dart';
import 'profile_setup_screen.dart';

class EmailAuthScreen extends StatefulWidget {
  final String role;
  final AuthService? authService;
  final String? initialEmail;
  final bool linkAlreadySent;

  const EmailAuthScreen({
    super.key,
    required this.role,
    this.authService,
    this.initialEmail,
    this.linkAlreadySent = false,
  });

  @override
  State<EmailAuthScreen> createState() => _EmailAuthScreenState();
}

class _EmailAuthScreenState extends State<EmailAuthScreen> {
  static const int _defaultResendCooldownSeconds = 60;

  late final AuthService _authService = widget.authService ?? AuthService();
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _emailController;

  late bool _linkSent = widget.linkAlreadySent;
  late String _sentEmail = (widget.initialEmail ?? '').trim();
  bool _isLoading = false;
  int _resendCooldown = 0;
  Timer? _resendTimer;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController(text: widget.initialEmail ?? '');
    if (_linkSent && _sentEmail.isNotEmpty) {
      _startResendCooldown();
    }
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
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

  void _showErrorSnackBar(String message) {
    if (!mounted) return;
    FlashSnackBar.showError(context, message);
  }

  Future<void> _sendSignInLink() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final cleanEmail = _emailController.text.trim();
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      await _authService.sendSignInLinkToEmail(
        cleanEmail,
        role: widget.role,
      );
      if (!mounted) return;
      setState(() {
        _linkSent = true;
        _sentEmail = cleanEmail;
      });
      _startResendCooldown();
    } catch (e) {
      final errorMsg = e.toString().replaceAll('Exception: ', '');
      if (mounted) {
        if (errorMsg.contains('too-many-requests') ||
            errorMsg.contains('Too many attempts')) {
          Navigator.push(
            context,
            FadePageRoute(builder: (_) => const AuthLockoutScreen()),
          );
          return;
        }
        setState(() => _errorMessage = errorMsg);
        _showErrorSnackBar(errorMsg);
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _resendSignInLink() async {
    if (_isLoading || _resendCooldown > 0) return;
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
        role: widget.role,
      );
      if (!mounted) return;
      _startResendCooldown();
      FlashSnackBar.showSuccess(
        context,
        'Sign-in link resent to $targetEmail',
      );
    } catch (e) {
      final errorMsg = e.toString().replaceAll('Exception: ', '');
      if (mounted) {
        if (errorMsg.contains('too-many-requests') ||
            errorMsg.contains('Too many attempts')) {
          Navigator.push(
            context,
            FadePageRoute(builder: (_) => const AuthLockoutScreen()),
          );
          return;
        }
        setState(() => _errorMessage = errorMsg);
        _showErrorSnackBar(errorMsg);
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _resetToEmailEntry() {
    _resendTimer?.cancel();
    _resendTimer = null;
    setState(() {
      _linkSent = false;
      _resendCooldown = 0;
      _errorMessage = null;
    });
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
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => ArtistInfoScreen(
            authService: _authService,
            signInMethod: ArtistSignInMethod.email,
          ),
        ),
      );
    } else {
      Navigator.pushReplacement(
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
    final String ctaText = !_linkSent
        ? 'Send Sign-In Link'
        : (_resendCooldown > 0
            ? 'Resend in ${_resendCooldown}s'
            : 'Resend Sign-In Link');

    return PinnedBottomActionScaffold(
      extendBodyBehindAppBar: true,
      appBar: FlashGlassAppBar(
        title: const FlashLogo(fontSize: 28),
        onSkipPressed: kEnableDevBypass ? _handleSkip : null,
      ),
      background: Stack(
        children: [
          Positioned.fill(
            child: Image.asset(
              'assets/images/tattoo_setup.png',
              fit: BoxFit.cover,
              cacheWidth: 1080,
            ),
          ),
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withAlpha(240),
                    Colors.black.withAlpha(190),
                    Colors.black.withAlpha(210),
                    Colors.black.withAlpha(245),
                  ],
                  stops: const [0.0, 0.3, 0.7, 1.0],
                ),
              ),
            ),
          ),
        ],
      ),
      centerContent: false,
      ctaKey: _linkSent
          ? const Key('email_link_resend_cta')
          : const Key('email_link_send_cta'),
      ctaText: ctaText,
      isCtaEnabled: !_isLoading && (!_linkSent || _resendCooldown == 0),
      onCtaPressed: _linkSent ? _resendSignInLink : _sendSignInLink,
      isCtaLoading: _isLoading,
      secondaryAction: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_linkSent)
            TextButton(
              key: const Key('email_link_change_email_button'),
              onPressed: _isLoading ? null : _resetToEmailEntry,
              child: const Text(
                'Use a different email',
                style: TextStyle(
                  color: Color(0xFF919696),
                  fontSize: 13,
                ),
              ),
            ),
          TextButton(
            key: const Key('email_auth_trouble_link'),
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
                fontSize: 13,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.underline,
                decorationColor: const Color(0xFF8C9191),
              ),
            ),
          ),
        ],
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: AdaptiveGlassContainer(
            useGradient: false,
            borderRadius: 24.0,
            padding: const EdgeInsets.all(AppSpacing.spaceLg),
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      padding: const EdgeInsets.all(AppSpacing.spaceSm),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEEC200).withAlpha(25),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        _linkSent
                            ? Icons.mark_email_read_outlined
                            : Icons.mail_outline,
                        color: const Color(0xFFEEC200),
                        size: 36,
                      ),
                    ),
                  ),
                  AppGaps.gapMd,
                  Center(
                    child: Text(
                      _linkSent ? 'Check Your Inbox' : 'Sign in with Email',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFFF9FAFA),
                        fontSize: 34,
                        fontWeight: FontWeight.w800,
                        height: 1.15,
                      ),
                    ),
                  ),
                  AppGaps.gapXs,
                  Center(
                    child: Text(
                      _linkSent
                          ? 'We sent a one-time sign-in link to $_sentEmail. Tap the link in your email to open Flash.Ink signed in.'
                          : (widget.role == 'artist'
                              ? 'Enter your studio email and we\'ll send a one-time sign-in link—no password needed.'
                              : 'Enter your email and we\'ll send a one-time sign-in link—no password needed.'),
                      textAlign: TextAlign.center,
                      style: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFF919696),
                        fontSize: 15,
                        height: 1.4,
                      ),
                    ),
                  ),
                  if (!_linkSent) ...[
                    AppGaps.gapLg,
                    AppUnderlinedTextField(
                      key: const Key('email_link_input_field'),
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
                  ],
                  if (_errorMessage != null) ...[
                    AppGaps.gapSm,
                    Container(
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
                            Icons.error_outline,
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
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
