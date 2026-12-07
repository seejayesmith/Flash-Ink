import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../services/auth/email_link_coordinator.dart';
import '../services/auth/email_link_storage.dart';
import '../services/auth_service.dart';
import '../theme/app_buttons.dart';
import '../theme/app_radius.dart';
import '../theme/app_theme.dart';
import 'adaptive_glass_container.dart';
import 'app_underlined_field.dart';

/// Modal bottom sheet that prompts users to re-authenticate when attempting
/// sensitive actions (such as account deletion) when Firebase throws `requires-recent-login`.
class ReauthenticationBottomSheet extends StatefulWidget {
  final AuthService authService;
  final VoidCallback? onSuccess;
  final Future<void> Function()? onReauthenticated;

  const ReauthenticationBottomSheet({
    super.key,
    required this.authService,
    this.onSuccess,
    this.onReauthenticated,
  });

  /// Presents the bottom sheet with keyboard awareness.
  static Future<bool?> show({
    required BuildContext context,
    required AuthService authService,
    VoidCallback? onSuccess,
    Future<void> Function()? onReauthenticated,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ReauthenticationBottomSheet(
        authService: authService,
        onSuccess: onSuccess,
        onReauthenticated: onReauthenticated,
      ),
    );
  }

  @override
  State<ReauthenticationBottomSheet> createState() => _ReauthenticationBottomSheetState();
}

class _ReauthenticationBottomSheetState extends State<ReauthenticationBottomSheet> {
  static const int _defaultEmailResendCooldownSeconds = 60;

  final TextEditingController _smsCodeController = TextEditingController();

  bool _isSubmitting = false;
  String? _errorMessage;

  // Email link auth state
  bool _isEmailLinkSent = false;
  bool _isSendingEmailLink = false;
  int _emailResendCooldown = 0;
  Timer? _emailResendTimer;
  StreamSubscription<String>? _reauthLinkSub;

  // Phone auth state
  String? _verificationId;
  bool _isCodeSent = false;
  bool _isSendingCode = false;

  @override
  void initState() {
    super.initState();
    EmailLinkCoordinator.instance.registerReauthListener();
    _reauthLinkSub =
        EmailLinkCoordinator.instance.onReauthLinkReceived.listen(_handleIncomingEmailLink);
  }

  @override
  void dispose() {
    _emailResendTimer?.cancel();
    EmailLinkCoordinator.instance.unregisterReauthListener();
    _reauthLinkSub?.cancel();
    _smsCodeController.dispose();
    super.dispose();
  }

  void _startEmailResendCooldown() {
    _emailResendTimer?.cancel();
    setState(() => _emailResendCooldown = _defaultEmailResendCooldownSeconds);
    _emailResendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_emailResendCooldown <= 1) {
        timer.cancel();
        _emailResendTimer = null;
        setState(() => _emailResendCooldown = 0);
      } else {
        setState(() => _emailResendCooldown -= 1);
      }
    });
  }

  bool get _isCustomAction => widget.onReauthenticated != null;

  List<String> get _providers => widget.authService.currentUserProviders;
  bool get _isGoogle => _providers.contains('google.com');
  bool get _isApple => _providers.contains('apple.com');
  bool get _isPhone => _providers.contains('phone');
  bool get _isEmailLink =>
      _providers.contains('password') ||
      _providers.contains('emailLink') ||
      (!_isGoogle && !_isApple && !_isPhone && (widget.authService.currentUser?.email != null));

  Future<void> _handleReauthSuccess() async {
    try {
      if (widget.onReauthenticated != null) {
        await widget.onReauthenticated!();
      } else {
        await widget.authService.deleteAccount();
      }
      if (mounted) {
        widget.onSuccess?.call();
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _sendEmailReauthLink() async {
    if (_isSendingEmailLink ||
        _isSubmitting ||
        (_isEmailLinkSent && _emailResendCooldown > 0)) {
      return;
    }

    setState(() {
      _isSendingEmailLink = true;
      _errorMessage = null;
    });

    try {
      await widget.authService.sendReauthEmailLink();
      if (mounted) {
        setState(() {
          _isEmailLinkSent = true;
          _isSendingEmailLink = false;
        });
        _startEmailResendCooldown();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSendingEmailLink = false;
          _errorMessage = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _handleIncomingEmailLink(String emailLink) async {
    if (!mounted || _isSubmitting) return;
    final email = widget.authService.currentUser?.email?.trim() ?? '';
    if (email.isEmpty) {
      setState(() {
        _errorMessage = 'No email address associated with this account.';
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.authService.reauthenticateWithEmailLink(
        email: email,
        emailLink: emailLink,
      );
      await _handleReauthSuccess();
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _sendPhoneCode() async {
    setState(() {
      _isSendingCode = true;
      _errorMessage = null;
    });

    try {
      await widget.authService.sendPhoneReauthCode(
        onCodeSent: (verificationId, resendToken) {
          if (mounted) {
            setState(() {
              _verificationId = verificationId;
              _isCodeSent = true;
              _isSendingCode = false;
            });
          }
        },
        onVerificationFailed: (error) {
          if (mounted) {
            setState(() {
              _isSendingCode = false;
              _errorMessage = error.toString().replaceFirst('Exception: ', '');
            });
          }
        },
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSendingCode = false;
          _errorMessage = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _submitPhoneCode() async {
    final code = _smsCodeController.text.trim();
    if (code.isEmpty || code.length < 6) {
      setState(() => _errorMessage = 'Please enter the 6-digit verification code.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.authService.reauthenticateWithPhoneCredential(
        verificationId: _verificationId ?? '',
        smsCode: code,
      );
      await _handleReauthSuccess();
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _submitGoogle() async {
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.authService.reauthenticateWithGoogle();
      await _handleReauthSuccess();
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _submitApple() async {
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.authService.reauthenticateWithApple();
      await _handleReauthSuccess();
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.authService.currentUser;

    return AdaptiveGlassContainer.bottomSheet(
      glassEnabled: false,
      androidSurfaceColor: const Color(0xFF161818),
      selectedBorderColor: AppTheme.gold,
      unselectedBorderColor: AppTheme.goldBorder,
      selectedBorderWidth: 1.5,
      unselectedBorderWidth: 1.5,
      topRadius: AppRadius.radiusSheet,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 28),
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Drag Handle
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFF333838),
                    borderRadius: BorderRadius.circular(AppRadius.dragHandle),
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.gold.withAlpha(28),
                      borderRadius: BorderRadius.circular(AppRadius.radiusMd),
                      border: Border.all(
                        color: AppTheme.gold.withAlpha(120),
                        width: 1,
                      ),
                    ),
                    child: const Icon(
                      Icons.shield_outlined,
                      color: AppTheme.gold,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Security Verification',
                          key: const Key('reauth_modal_title'),
                          style: GoogleFonts.plusJakartaSans(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _isCustomAction
                              ? 'Confirm your identity to update your credentials'
                              : 'Confirm your identity to delete your account',
                          style: GoogleFonts.plusJakartaSans(
                            color: const Color(0xFF8C9191),
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Description banner
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.onyxContainer,
                  borderRadius: BorderRadius.circular(AppRadius.radiusMd),
                  border: Border.all(color: AppTheme.darkBorder),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.info_outline,
                      color: Color(0xFF8C9191),
                      size: 18,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _isCustomAction
                            ? 'For security, Firebase requires recent authentication before updating your email or security credentials.'
                            : 'For security, Firebase requires recent authentication before permanently deleting your account and all associated data.',
                        style: GoogleFonts.plusJakartaSans(
                          color: const Color(0xFFB0B6B6),
                          fontSize: 12,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Inline Error
              if (_errorMessage != null) ...[
                Container(
                  key: const Key('reauth_error_banner'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF4444).withAlpha(25),
                    borderRadius: BorderRadius.circular(AppRadius.radiusSm),
                    border: Border.all(
                      color: const Color(0xFFEF4444).withAlpha(120),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.error_outline,
                        color: Color(0xFFEF4444),
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: GoogleFonts.plusJakartaSans(
                            color: const Color(0xFFEF4444),
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              // Provider-specific input forms
              if (_isEmailLink) _buildEmailLinkForm(user?.email),
              if (_isPhone) _buildPhoneForm(user?.phoneNumber),
              if (_isGoogle) _buildGoogleButton(user?.email),
              if (_isApple) _buildAppleButton(),

              const SizedBox(height: 12),

              // Cancel button
              Center(
                child: TextButton(
                  key: const Key('reauth_cancel_button'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  onPressed: _isSubmitting
                      ? null
                      : () {
                          if (_isEmailLinkSent) {
                            unawaited(EmailLinkStorage.clearPendingEmailLink());
                          }
                          Navigator.of(context).pop(false);
                        },
                  child: Text(
                    _isCustomAction ? 'Cancel' : 'Cancel Deletion',
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFF8C9191),
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmailLinkForm(String? email) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (email != null && email.isNotEmpty) ...[
          Text(
            'Account Email: $email',
            style: GoogleFonts.plusJakartaSans(
              color: const Color(0xFF8C9191),
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (!_isEmailLinkSent) ...[
          AppButtons.primaryCTA(
            key: const Key('reauth_send_email_link_button'),
            onPressed: _isSendingEmailLink ? null : _sendEmailReauthLink,
            icon: Icons.mark_email_read_outlined,
            text: 'Send Verification Link',
            isLoading: _isSendingEmailLink,
            backgroundColor: AppTheme.gold,
            foregroundColor: Colors.black,
          ),
        ] else ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.onyxContainer,
              borderRadius: BorderRadius.circular(AppRadius.radiusMd),
              border: Border.all(color: AppTheme.goldBorder),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_isSubmitting)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(AppTheme.gold),
                    ),
                  )
                else
                  const Icon(
                    Icons.mark_email_read_outlined,
                    color: AppTheme.gold,
                    size: 20,
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _isSubmitting
                        ? 'Verifying your sign-in link...'
                        : 'Verification link sent! Open the link in your email to verify your identity and continue.',
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFFD8DDDD),
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: TextButton(
              key: const Key('reauth_resend_email_link_button'),
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                tapTargetSize: MaterialTapTargetSize.padded,
              ),
              onPressed: (_isSendingEmailLink ||
                      _isSubmitting ||
                      _emailResendCooldown > 0)
                  ? null
                  : _sendEmailReauthLink,
              child: Text(
                _emailResendCooldown > 0
                    ? 'Resend Verification Link (${_emailResendCooldown}s)'
                    : 'Resend Verification Link',
                style: GoogleFonts.plusJakartaSans(
                  color: AppTheme.gold,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPhoneForm(String? phone) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (phone != null && phone.isNotEmpty) ...[
          Text(
            'Registered Phone: $phone',
            style: GoogleFonts.plusJakartaSans(
              color: const Color(0xFF8C9191),
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (!_isCodeSent) ...[
          AppButtons.primaryCTA(
            key: const Key('reauth_send_code_button'),
            onPressed: _isSendingCode ? null : _sendPhoneCode,
            icon: Icons.sms_outlined,
            text: 'Send Verification SMS',
            isLoading: _isSendingCode,
            backgroundColor: AppTheme.gold,
            foregroundColor: Colors.black,
          ),
        ] else ...[
          const AppFieldLabel('Enter 6-digit Code'),
          TextField(
            key: const Key('reauth_sms_code_field'),
            controller: _smsCodeController,
            keyboardType: TextInputType.number,
            maxLength: 6,
            enabled: !_isSubmitting,
            cursorColor: AppTheme.textPrimary,
            style: GoogleFonts.plusJakartaSans(
              color: Colors.white,
              fontSize: 18,
              letterSpacing: 4,
            ),
            decoration: AppInputDecoration.underlined(
              counterText: '',
              hintText: '123456',
              prefixIcon: const Padding(
                padding: EdgeInsets.only(right: 12.0),
                child: Icon(Icons.lock_clock_outlined, size: 20),
              ),
              prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 24),
            ),
            onSubmitted: (_) => _submitPhoneCode(),
          ),
          const SizedBox(height: 12),
          if (_isCustomAction)
            AppButtons.primaryCTA(
              key: const Key('reauth_confirm_button'),
              onPressed: _isSubmitting ? null : _submitPhoneCode,
              text: 'Verify & Continue',
              isLoading: _isSubmitting,
            )
          else
            AppButtons.destructiveCTA(
              key: const Key('reauth_confirm_button'),
              onPressed: _isSubmitting ? null : _submitPhoneCode,
              text: 'Verify & Delete Account',
              isLoading: _isSubmitting,
            ),
          const SizedBox(height: 8),
          Center(
            child: TextButton(
              key: const Key('reauth_resend_code_button'),
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                tapTargetSize: MaterialTapTargetSize.padded,
              ),
              onPressed: _isSendingCode ? null : _sendPhoneCode,
              child: Text(
                'Resend SMS Code',
                style: GoogleFonts.plusJakartaSans(
                  color: AppTheme.gold,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildGoogleButton(String? email) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (email != null && email.isNotEmpty) ...[
          Text(
            'Signed in with Google ($email)',
            style: GoogleFonts.plusJakartaSans(
              color: const Color(0xFF8C9191),
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_isCustomAction)
          AppButtons.primaryCTA(
            key: const Key('reauth_google_button'),
            onPressed: _isSubmitting ? null : _submitGoogle,
            icon: Icons.g_mobiledata,
            text: 'Verify with Google',
            isLoading: _isSubmitting,
          )
        else
          AppButtons.destructiveCTA(
            key: const Key('reauth_google_button'),
            onPressed: _isSubmitting ? null : _submitGoogle,
            icon: Icons.g_mobiledata,
            text: 'Verify with Google & Delete',
            isLoading: _isSubmitting,
          ),
      ],
    );
  }

  Widget _buildAppleButton() {
    if (_isCustomAction) {
      return AppButtons.primaryCTA(
        key: const Key('reauth_apple_button'),
        onPressed: _isSubmitting ? null : _submitApple,
        icon: Icons.apple,
        text: 'Verify with Apple',
        isLoading: _isSubmitting,
      );
    }
    return AppButtons.destructiveCTA(
      key: const Key('reauth_apple_button'),
      onPressed: _isSubmitting ? null : _submitApple,
      icon: Icons.apple,
      text: 'Verify with Apple & Delete',
      isLoading: _isSubmitting,
    );
  }
}
