import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../theme/app_radius.dart';
import '../../../../theme/app_theme.dart';
import '../../domain/models/client_referral_summary.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Compact referral invite banner or collapsible code input for client sign-up.
class SignupReferralSection extends StatefulWidget {
  final String? initialReferralCode;
  final String? initialReferrerLabel;
  final bool enabled;
  final ValueChanged<String?>? onReferralCodeChanged;

  const SignupReferralSection({
    super.key,
    this.initialReferralCode,
    this.initialReferrerLabel,
    this.enabled = true,
    this.onReferralCodeChanged,
  });

  @override
  State<SignupReferralSection> createState() => _SignupReferralSectionState();
}

class _SignupReferralSectionState extends State<SignupReferralSection> {
  final TextEditingController _codeController = TextEditingController();
  late bool _showDeepLinkBanner;
  bool _isExpanded = false;
  String? _feedbackMessage;
  bool _isFeedbackValid = false;

  String? get _normalizedInitialCode {
    final raw = widget.initialReferralCode?.trim() ?? '';
    if (raw.isEmpty) return null;
    return ClientReferralSummary.validateReferralCodeFormat(raw) ??
        raw.toUpperCase();
  }

  @override
  void initState() {
    super.initState();
    final initial = _normalizedInitialCode;
    _showDeepLinkBanner = initial != null && initial.isNotEmpty;
    if (initial != null) {
      _codeController.text = initial;
    }
  }

  @override
  void didUpdateWidget(covariant SignupReferralSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialReferralCode != widget.initialReferralCode) {
      final next = _normalizedInitialCode;
      setState(() {
        _showDeepLinkBanner = next != null && next.isNotEmpty;
        if (next != null) {
          _codeController.text = next;
          _feedbackMessage = null;
        }
      });
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  void _switchToManualMode() {
    setState(() {
      _showDeepLinkBanner = false;
      _isExpanded = true;
      _feedbackMessage = null;
      _isFeedbackValid = false;
    });
    widget.onReferralCodeChanged?.call(null);
  }

  void _applyManualCode() {
    final validated =
        ClientReferralSummary.validateReferralCodeFormat(_codeController.text);
    setState(() {
      if (validated != null) {
        _codeController.text = validated;
        _isFeedbackValid = true;
        _feedbackMessage = 'Referral code $validated applied.';
      } else {
        _isFeedbackValid = false;
        _feedbackMessage =
            'Enter a valid referral code (4 to 24 letters or numbers).';
      }
    });
    widget.onReferralCodeChanged?.call(validated);
  }

  @override
  Widget build(BuildContext context) {
    final initialCode = _normalizedInitialCode;
    if (_showDeepLinkBanner && initialCode != null) {
      final referrer = widget.initialReferrerLabel?.trim() ?? '';
      final headline = referrer.isNotEmpty
          ? 'Invited by $referrer'
          : 'Referral invite attached';
      return Container(
        key: const Key('signup_referral_deeplink_banner'),
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppTheme.customRequestBackground,
          borderRadius: BorderRadius.circular(AppRadius.radiusMd),
          border: Border.all(color: AppTheme.goldBorder),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    headline,
                    style: GoogleFonts.plusJakartaSans(
                      color: AppTheme.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Code $initialCode is attached to your sign-up.',
                    style: GoogleFonts.plusJakartaSans(
                      color: AppTheme.navInactive,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              key: const Key('signup_referral_change_button'),
              onPressed: widget.enabled ? _switchToManualMode : null,
              style: TextButton.styleFrom(
                foregroundColor: AppTheme.gold,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                'Change',
                style: GoogleFonts.plusJakartaSans(
                  color: AppTheme.gold,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            key: const Key('signup_referral_toggle_button'),
            onTap: widget.enabled
                ? () => setState(() => _isExpanded = !_isExpanded)
                : null,
            borderRadius: BorderRadius.circular(AppRadius.radiusSm),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Have a referral code?',
                    style: GoogleFonts.plusJakartaSans(
                      color: AppTheme.navInactive,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    _isExpanded
                        ? AppIcons.chevronUp
                        : AppIcons.chevronDown,
                    color: AppTheme.navInactive,
                    size: 16,
                  ),
                ],
              ),
            ),
          ),
          if (_isExpanded) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('signup_referral_code_input'),
                    controller: _codeController,
                    enabled: widget.enabled,
                    textCapitalization: TextCapitalization.characters,
                    style: GoogleFonts.plusJakartaSans(
                      color: AppTheme.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Enter code (e.g. MAYA-84)',
                      hintStyle: GoogleFonts.plusJakartaSans(
                        color: AppTheme.inputHint,
                        fontSize: 13.5,
                      ),
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      enabledBorder: const UnderlineInputBorder(
                        borderSide: BorderSide(color: AppTheme.darkBorder),
                      ),
                      focusedBorder: const UnderlineInputBorder(
                        borderSide: BorderSide(
                          color: AppTheme.textPrimary,
                          width: 1.2,
                        ),
                      ),
                    ),
                    onSubmitted: (_) {
                      if (widget.enabled) _applyManualCode();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  key: const Key('signup_referral_apply_button'),
                  onPressed: widget.enabled ? _applyManualCode : null,
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.gold,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'Apply',
                    style: GoogleFonts.plusJakartaSans(
                      color: AppTheme.gold,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            if (_feedbackMessage != null) ...[
              const SizedBox(height: 6),
              Text(
                _feedbackMessage!,
                key: const Key('signup_referral_feedback'),
                style: GoogleFonts.plusJakartaSans(
                  color:
                      _isFeedbackValid ? AppTheme.success : AppTheme.inputError,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
