import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../theme/app_buttons.dart';
import '../../../../theme/app_radius.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_theme.dart';
import '../../../../widgets/flash_snack_bar.dart';
import '../../domain/models/client_referral_summary.dart';
import 'referral_share_sheet.dart';

/// Inline Flash system card shown below a client's booking confirmation receipt
/// or artist welcome message inside an unlocked chat thread.
class ChatReferralPromptCard extends StatelessWidget {
  final ClientReferralSummary summary;
  final VoidCallback? onDismiss;

  const ChatReferralPromptCard({
    super.key,
    required this.summary,
    this.onDismiss,
  });

  Future<void> _copyInviteLink(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: summary.inviteUrl));
    if (!context.mounted) return;
    FlashSnackBar.showSuccess(context, 'Invite link copied to clipboard');
  }

  @override
  Widget build(BuildContext context) {

    return Container(
      key: const Key('chat_referral_prompt_card'),
      margin: const EdgeInsets.only(top: 4, bottom: 16),
      padding: const EdgeInsets.all(AppSpacing.cardPadding),
      decoration: BoxDecoration(
        color: AppTheme.customRequestBackground,
        borderRadius: BorderRadius.circular(AppRadius.radiusLg),
        border: Border.all(color: AppTheme.goldBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  'Spread the word and we’ll cover the booking fee.',
                  style: GoogleFonts.plusJakartaSans(
                    color: AppTheme.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                  ),
                ),
              ),
              if (onDismiss != null) ...[
                const SizedBox(width: 8),
                IconButton(
                  key: const Key('chat_referral_dismiss_button'),
                  onPressed: onDismiss,
                  tooltip: 'Dismiss invite card',
                  icon: const Icon(
                    Icons.close_rounded,
                    color: AppTheme.navInactive,
                    size: 18,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 28,
                    minHeight: 28,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Every time someone uses your link, you won’t have to pay the next booking fee',
            style: GoogleFonts.plusJakartaSans(
              color: AppTheme.inputLabel,
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: AppTheme.onyxBackground.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(AppRadius.radiusSm),
              border: Border.all(color: AppTheme.goldBorder),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    summary.inviteUrl,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      color: AppTheme.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton(
                  key: const Key('chat_referral_copy_button'),
                  onPressed: () => _copyInviteLink(context),
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.gold,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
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
          const SizedBox(height: 12),
          AppButtons.primaryCTA(
            key: const Key('chat_referral_share_button'),
            onPressed: () =>
                ReferralShareSheet.show(context, summary: summary),
            text: 'Share invite link',
            icon: Icons.ios_share_rounded,
            backgroundColor: AppTheme.gold,
            foregroundColor: AppTheme.onyxBackground,
          ),
        ],
      ),
    );
  }
}
