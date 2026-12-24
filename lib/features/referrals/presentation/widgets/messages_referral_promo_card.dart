import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../theme/app_icons.dart';
import '../../../../theme/app_radius.dart';
import '../../../../theme/app_theme.dart';
import '../../../../widgets/flash_snack_bar.dart';
import '../../domain/models/client_referral_summary.dart';
import 'referral_share_sheet.dart';

/// Minimal referral promo banner shown on the client Messages inbox screen.
///
/// Features a direct Share CTA and a collapsible referral code section for
/// clients who prefer to copy and paste their referral code directly.
class MessagesReferralPromoCard extends StatefulWidget {
  final ClientReferralSummary summary;
  final EdgeInsetsGeometry margin;

  const MessagesReferralPromoCard({
    super.key,
    required this.summary,
    this.margin = const EdgeInsets.only(bottom: 12),
  });

  @override
  State<MessagesReferralPromoCard> createState() =>
      _MessagesReferralPromoCardState();
}

class _MessagesReferralPromoCardState extends State<MessagesReferralPromoCard> {
  bool _isCodeExpanded = false;

  Future<void> _copyReferralCode(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: widget.summary.referralCode));
    if (!context.mounted) return;
    FlashSnackBar.showSuccess(context, 'Referral code copied to clipboard');
  }

  void _toggleCodeVisibility() {
    setState(() {
      _isCodeExpanded = !_isCodeExpanded;
    });
  }

  @override
  Widget build(BuildContext context) {
    final toggleLabel = _isCodeExpanded ? 'Hide code' : 'Referral code';

    return Container(
      key: const Key('messages_referral_promo_card'),
      margin: widget.margin,
      padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
      decoration: BoxDecoration(
        color: AppTheme.customRequestBackground,
        borderRadius: BorderRadius.circular(AppRadius.radiusLg),
        border: Border.all(color: AppTheme.goldBorder),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  expanded: _isCodeExpanded,
                  excludeSemantics: true,
                  label:
                      'Invite a friend, skip the next booking fee. ${_isCodeExpanded ? 'Hide referral code' : 'Show referral code'}',
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: const Key('messages_referral_toggle_code_button'),
                      onTap: _toggleCodeVisibility,
                      borderRadius: BorderRadius.circular(AppRadius.radiusSm),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Invite a friend, skip the next fee',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.plusJakartaSans(
                                  color: AppTheme.textPrimary,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  height: 1.25,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      toggleLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.plusJakartaSans(
                                        color: AppTheme.gold,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        height: 1.2,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    _isCodeExpanded
                                        ? AppIcons.chevronUp
                                        : AppIcons.chevronDown,
                                    color: AppTheme.gold,
                                    size: 14,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                key: const Key('messages_referral_share_button'),
                onPressed: () =>
                    ReferralShareSheet.show(context, summary: widget.summary),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.gold,
                  foregroundColor: AppTheme.onyxBackground,
                  minimumSize: const Size(48, 36),
                  tapTargetSize: MaterialTapTargetSize.padded,
                  shape: const StadiumBorder(),
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(AppIcons.iosShare, size: 15),
                    const SizedBox(width: 6),
                    Text(
                      'Share',
                      maxLines: 1,
                      softWrap: false,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        height: 1.1,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _isCodeExpanded
                ? Padding(
                    padding: const EdgeInsets.only(top: 4, right: 6, bottom: 6),
                    child: Container(
                      key: const Key('messages_referral_code_container'),
                      padding: const EdgeInsets.only(left: 12, right: 4),
                      decoration: BoxDecoration(
                        color: AppTheme.onyxBackground.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(AppRadius.radiusSm),
                        border: Border.all(color: AppTheme.goldBorder),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              widget.summary.referralCode,
                              key: const Key('messages_referral_code_text'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                color: AppTheme.textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.0,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            key: const Key('messages_referral_copy_code_button'),
                            onPressed: () => _copyReferralCode(context),
                            style: TextButton.styleFrom(
                              foregroundColor: AppTheme.gold,
                              minimumSize: const Size(48, 36),
                              tapTargetSize: MaterialTapTargetSize.padded,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                            ),
                            icon: const Icon(
                              AppIcons.copy,
                              size: 15,
                              color: AppTheme.gold,
                            ),
                            label: Text(
                              'Copy',
                              style: GoogleFonts.plusJakartaSans(
                                color: AppTheme.gold,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
