import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/utils/age_validator.dart';
import '../../../providers/app_providers.dart';
import '../../../screens/auth_routing.dart';
import '../../../screens/role_selection_screen.dart';
import '../../../services/age_verification_service.dart';
import '../../../services/auth_service.dart';
import '../../../theme/app_radius.dart';
import '../../../theme/app_spacing.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/fade_page_route.dart';
import '../../../widgets/reverse_slide_route.dart';
import '../../../widgets/flash_glass_app_bar.dart';
import '../../../widgets/flow_page_layout.dart';
import '../../../widgets/tattoo_background_wrapper.dart';
import 'age_denied_screen.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Shared 18+ age verification step presented to authenticated users (both
/// Clients and Artists, as well as existing accounts missing a saved DOB)
/// before they can enter onboarding or the main app.
class AgeVerificationScreen extends StatefulWidget {
  final User? user;
  final String? defaultRole;
  final AuthService? authService;
  final FirebaseFirestore? firestore;
  final FirebaseFunctions? functions;
  final AgeVerificationService? ageVerificationService;
  final DateTime Function()? nowProvider;
  final VoidCallback? onVerified;
  final VoidCallback? onCancel;

  const AgeVerificationScreen({
    super.key,
    this.user,
    this.defaultRole,
    this.authService,
    this.firestore,
    this.functions,
    this.ageVerificationService,
    this.nowProvider,
    this.onVerified,
    this.onCancel,
  });

  @override
  State<AgeVerificationScreen> createState() => _AgeVerificationScreenState();
}

class _AgeVerificationScreenState extends State<AgeVerificationScreen> {
  late final AuthService _authService = widget.authService ?? AuthService();
  late final AgeVerificationService _ageService =
      widget.ageVerificationService ??
          AgeVerificationService(
            firestore: widget.firestore,
            functions: widget.functions ?? _readProviderFunctions(),
            nowProvider: widget.nowProvider,
          );

  FirebaseFunctions? _readProviderFunctions() {
    try {
      return ProviderScope.containerOf(
        context,
        listen: false,
      ).read(firebaseFunctionsProvider);
    } catch (_) {
      return null;
    }
  }

  final _monthController = TextEditingController();
  final _dayController = TextEditingController();
  final _yearController = TextEditingController();

  final _monthFocus = FocusNode();
  final _dayFocus = FocusNode();
  final _yearFocus = FocusNode();

  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _monthFocus.addListener(_onFocusChange);
    _dayFocus.addListener(_onFocusChange);
    _yearFocus.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _monthFocus.removeListener(_onFocusChange);
    _dayFocus.removeListener(_onFocusChange);
    _yearFocus.removeListener(_onFocusChange);
    _monthFocus.dispose();
    _dayFocus.dispose();
    _yearFocus.dispose();
    _monthController.dispose();
    _dayController.dispose();
    _yearController.dispose();
    super.dispose();
  }

  User? get _resolvedUser {
    if (widget.user != null) return widget.user;
    try {
      return _authService.currentUser ?? FirebaseAuth.instance.currentUser;
    } catch (_) {
      return _authService.currentUser;
    }
  }

  void _clearError() {
    if (_errorMessage != null) {
      setState(() => _errorMessage = null);
    }
  }

  void _handleMonthChanged(String value) {
    _clearError();
    // Support pasting a full date like "04/19/1998" or "04191998".
    final digits = value.replaceAll(RegExp(r'\D'), '');
    if (digits.length >= 8) {
      _monthController.text = digits.substring(0, 2);
      _dayController.text = digits.substring(2, 4);
      _yearController.text = digits.substring(4, 8);
      _yearController.selection = TextSelection.collapsed(
        offset: _yearController.text.length,
      );
      _yearFocus.requestFocus();
      setState(() {});
      return;
    }
    if (value.length == 2) {
      _dayFocus.requestFocus();
    }
    setState(() {});
  }

  void _handleDayChanged(String value) {
    _clearError();
    if (value.length == 2) {
      _yearFocus.requestFocus();
    }
    setState(() {});
  }

  void _handleYearChanged(String value) {
    _clearError();
    if (value.length == 4) {
      FocusScope.of(context).unfocus();
    }
    setState(() {});
  }

  KeyEventResult _handleBackspaceKey({
    required KeyEvent event,
    required TextEditingController currentController,
    required FocusNode previousFocus,
  }) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.backspace &&
        currentController.text.isEmpty) {
      previousFocus.requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _handleSignOutAndExit() async {
    FocusScope.of(context).unfocus();
    if (widget.onCancel != null) {
      widget.onCancel!();
      return;
    }
    try {
      await _authService.signOut();
    } catch (_) {}
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      ReverseSlidePageRoute(
        builder: (_) => RoleSelectionScreen(authService: _authService),
      ),
      (route) => false,
    );
  }

  Future<void> _handleSubmit() async {
    FocusScope.of(context).unfocus();
    if (_isSubmitting) return;

    final now = widget.nowProvider?.call() ?? DateTime.now();
    final validation = AgeValidator.validateSegments(
      monthText: _monthController.text,
      dayText: _dayController.text,
      yearText: _yearController.text,
      now: now,
    );

    if (!validation.isValidFormat || validation.birthDate == null) {
      setState(() {
        _errorMessage = validation.errorMessage ??
            'Enter a valid date of birth (MM / DD / YYYY).';
      });
      return;
    }

    // Before locking an account as underage, confirm the entered date so an
    // adult who accidentally mistyped a digit can correct it on the spot.
    if (!validation.isAdult) {
      final confirmedUnderage = await _showUnderageConfirmationDialog(
        validation.birthDate!,
      );
      if (!mounted) return;
      if (!confirmedUnderage) {
        _yearFocus.requestFocus();
        return;
      }
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    final user = _resolvedUser;
    String? userEmail;
    try {
      userEmail = user?.email;
    } catch (_) {}

    try {
      final result = await _ageService.submitDateOfBirth(
        user: user,
        birthDate: validation.birthDate!,
      );

      if (!mounted) return;

      switch (result.status) {
        case AgeVerificationStatus.verified:
          if (widget.onVerified != null) {
            widget.onVerified!();
            return;
          }
          if (user != null) {
            await AuthRouting.routeUserAfterAuth(
              context,
              user,
              defaultRole: widget.defaultRole,
              authService: _authService,
              firestore: widget.firestore,
              skipAgeGate: true,
            );
          }
          return;

        case AgeVerificationStatus.deniedUnderage:
          try {
            await _authService.signOut();
          } catch (_) {}
          if (!mounted) return;
          Navigator.pushAndRemoveUntil(
            context,
            FadePageRoute(
              builder: (_) => AgeDeniedScreen(
                authService: _authService,
                initialEmail: userEmail,
              ),
            ),
            (route) => false,
          );
          return;

        case AgeVerificationStatus.error:
          setState(() {
            _isSubmitting = false;
            _errorMessage = result.message ??
                'We could not verify your date of birth. Please try again.';
          });
          return;
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage =
            'We could not verify your date of birth right now. Please try again.';
      });
    }
  }

  Future<bool> _showUnderageConfirmationDialog(DateTime birthDate) async {
    final formattedDate = AgeValidator.formatReadableDate(birthDate);
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        return AlertDialog(
          key: const Key('dob_underage_confirm_dialog'),
          backgroundColor: AppTheme.onyxContainer,
          shape: RoundedRectangleBorder(
            borderRadius: AppBorderRadius.md,
            side: const BorderSide(color: AppTheme.darkBorder, width: 1.0),
          ),
          title: Text(
            'Confirm your date of birth',
            style: GoogleFonts.plusJakartaSans(
              color: AppTheme.textPrimary,
              fontSize: 19,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          content: Text(
            'You entered $formattedDate. Flash.Ink requires users to be 18 or older. Is this date correct?',
            key: const Key('dob_underage_confirm_message'),
            style: GoogleFonts.plusJakartaSans(
              color: const Color(0xFFD8DDDD),
              fontSize: 14,
              height: 1.45,
            ),
          ),
          actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          actions: [
            TextButton(
              key: const Key('dob_confirm_submit_button'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(
                'Confirm',
                style: GoogleFonts.plusJakartaSans(
                  color: AppTheme.inputError,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            ElevatedButton(
              key: const Key('dob_confirm_edit_button'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gold,
                foregroundColor: AppTheme.onyxBackground,
                elevation: 0,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: AppBorderRadius.pill,
                ),
              ),
              child: Text(
                'Edit date',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        );
      },
    );
    return result == true;
  }

  Widget _buildSegmentField({
    required Key fieldKey,
    required TextEditingController controller,
    required FocusNode focusNode,
    required String hint,
    required String semanticLabel,
    required int maxLength,
    required ValueChanged<String> onChanged,
    required TextInputAction textInputAction,
    FocusNode? previousFocus,
    VoidCallback? onSubmitted,
  }) {
    final bool isFocused = focusNode.hasFocus;
    final bool hasError = _errorMessage != null;
    final bool isFilled = controller.text.trim().isNotEmpty;
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);

    final Color underlineColor = hasError
        ? AppTheme.inputError
        : isFocused
            ? AppTheme.gold
            : isFilled
                ? const Color(0xFF6B7272)
                : AppTheme.darkBorder;

    final field = AnimatedContainer(
      duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      height: 60,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: underlineColor,
            width: isFocused || hasError ? 2.0 : 1.5,
          ),
        ),
      ),
      alignment: Alignment.center,
      child: Semantics(
        label: semanticLabel,
        textField: true,
        child: TextField(
          key: fieldKey,
          controller: controller,
          focusNode: focusNode,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          textInputAction: textInputAction,
          inputFormatters: [
            if (fieldKey == const Key('dob_month_field'))
              const _DobMonthInputFormatter()
            else ...[
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(maxLength),
            ],
          ],
          style: GoogleFonts.plusJakartaSans(
            color: AppTheme.textPrimary,
            fontSize: 28,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.5,
            height: 1.15,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
          cursorColor: AppTheme.gold,
          cursorHeight: 28,
          decoration: InputDecoration(
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            errorBorder: InputBorder.none,
            focusedErrorBorder: InputBorder.none,
            filled: false,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
            hintText: hint,
            hintStyle: GoogleFonts.plusJakartaSans(
              color: AppTheme.inputHint,
              fontSize: 28,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.5,
              height: 1.15,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
            counterText: '',
          ),
          onChanged: onChanged,
          onSubmitted: (_) => onSubmitted?.call(),
        ),
      ),
    );

    if (previousFocus == null) return field;

    return Focus(
      onKeyEvent: (_, event) => _handleBackspaceKey(
        event: event,
        currentController: controller,
        previousFocus: previousFocus,
      ),
      child: field,
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_isSubmitting) {
          _handleSignOutAndExit();
        }
      },
      child: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        child: Scaffold(
          backgroundColor: AppTheme.onyxBackground,
          extendBodyBehindAppBar: true,
          resizeToAvoidBottomInset: false,
          appBar: FlashGlassAppBar(
            showBackButton: true,
            onBackPressed: _isSubmitting ? null : _handleSignOutAndExit,
          ),
          body: TattooBackgroundWrapper(
            child: FlowPageLayout(
              title: 'Verify your age',
              subtitle:
                  'Flash.Ink is for adults 18 and older. Enter your date of birth to continue.',
              ctaText: 'Continue',
              ctaKey: const Key('dob_continue_button'),
              isCtaLoading: _isSubmitting,
              onCtaPressed: _handleSubmit,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: AppSpacing.spaceSm),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        flex: 2,
                        child: _buildSegmentField(
                          fieldKey: const Key('dob_month_field'),
                          controller: _monthController,
                          focusNode: _monthFocus,
                          hint: 'MM',
                          semanticLabel: 'Birth month, two digits',
                          maxLength: 2,
                          textInputAction: TextInputAction.next,
                          onChanged: _handleMonthChanged,
                          onSubmitted: () => _dayFocus.requestFocus(),
                        ),
                      ),
                      ExcludeSemantics(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            '/',
                            style: GoogleFonts.plusJakartaSans(
                              color: const Color(0xFF4A4F4F),
                              fontSize: 26,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: _buildSegmentField(
                          fieldKey: const Key('dob_day_field'),
                          controller: _dayController,
                          focusNode: _dayFocus,
                          previousFocus: _monthFocus,
                          hint: 'DD',
                          semanticLabel: 'Birth day, two digits',
                          maxLength: 2,
                          textInputAction: TextInputAction.next,
                          onChanged: _handleDayChanged,
                          onSubmitted: () => _yearFocus.requestFocus(),
                        ),
                      ),
                      ExcludeSemantics(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            '/',
                            style: GoogleFonts.plusJakartaSans(
                              color: const Color(0xFF4A4F4F),
                              fontSize: 26,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: _buildSegmentField(
                          fieldKey: const Key('dob_year_field'),
                          controller: _yearController,
                          focusNode: _yearFocus,
                          previousFocus: _dayFocus,
                          hint: 'YYYY',
                          semanticLabel: 'Birth year, four digits',
                          maxLength: 4,
                          textInputAction: TextInputAction.done,
                          onChanged: _handleYearChanged,
                          onSubmitted: _handleSubmit,
                        ),
                      ),
                    ],
                  ),
                  if (_errorMessage != null) ...[
                    AppGaps.gapMd,
                    Semantics(
                      liveRegion: true,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 1),
                            child: Icon(
                              AppIcons.error,
                              size: 16,
                              color: AppTheme.inputError,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              key: const Key('dob_error_text'),
                              style: GoogleFonts.plusJakartaSans(
                                color: AppTheme.inputError,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  AppGaps.gapLg,
                  Text(
                    'Used only to confirm you meet the 18+ requirement. Your birthday stays private and cannot be changed once verified.',
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFFB0B5B5),
                      fontSize: 13,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Allows pasting a full 8-digit date (e.g. `04/19/1998` or `04191998`) into
/// the month segment so `_handleMonthChanged` can split it across MM/DD/YYYY,
/// while strictly capping normal key-by-key typing at 2 digits.
class _DobMonthInputFormatter extends TextInputFormatter {
  const _DobMonthInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    final oldDigits = oldValue.text.replaceAll(RegExp(r'\D'), '');

    // Permit a multi-character paste containing a full 8-digit date so
    // `_handleMonthChanged` can populate month, day, and year fields.
    if (digits.length >= 8 && (digits.length - oldDigits.length) >= 4) {
      final truncated = digits.substring(0, 8);
      return TextEditingValue(
        text: truncated,
        selection: TextSelection.collapsed(offset: truncated.length),
      );
    }

    final capped = digits.length > 2 ? digits.substring(0, 2) : digits;
    return TextEditingValue(
      text: capped,
      selection: TextSelection.collapsed(offset: capped.length),
    );
  }
}
