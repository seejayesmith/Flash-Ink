import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../theme/app_buttons.dart';
import '../../../../theme/app_radius.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_theme.dart';
import '../../../../widgets/adaptive_glass_container.dart';
import '../../../../widgets/flash_snack_bar.dart';
import '../../domain/models/client_referral_summary.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Bottom sheet allowing clients to copy or share their personal Flash invite link.
class ReferralShareSheet extends StatelessWidget {
  final ClientReferralSummary summary;
  final BuildContext parentContext;

  const ReferralShareSheet({
    super.key,
    required this.summary,
    required this.parentContext,
  });

  static Future<void> show(
    BuildContext context, {
    required ClientReferralSummary summary,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ReferralShareSheet(
        summary: summary,
        parentContext: context,
      ),
    );
  }

  String get _shareMessage =>
      'Book your next tattoo on Flash with my link: ${summary.inviteUrl}';

  Future<void> _copyLink(BuildContext sheetContext) async {
    await Clipboard.setData(ClipboardData(text: summary.inviteUrl));
    if (sheetContext.mounted) {
      Navigator.of(sheetContext).pop();
    }
    if (parentContext.mounted) {
      FlashSnackBar.showSuccess(
        parentContext,
        'Invite link copied to clipboard',
      );
    }
  }

  Future<void> _sendViaMessages(BuildContext sheetContext) async {
    final smsUri = Uri(
      scheme: 'sms',
      queryParameters: {'body': _shareMessage},
    );
    var launched = false;
    try {
      if (await canLaunchUrl(smsUri)) {
        launched = await launchUrl(
          smsUri,
          mode: LaunchMode.externalApplication,
        );
      }
    } catch (_) {
      launched = false;
    }

    if (!launched) {
      await Clipboard.setData(ClipboardData(text: _shareMessage));
    }

    if (sheetContext.mounted) {
      Navigator.of(sheetContext).pop();
    }
    if (parentContext.mounted) {
      FlashSnackBar.showSuccess(
        parentContext,
        launched
            ? 'Opening Messages with your invite'
            : 'Invite message copied to clipboard',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdaptiveGlassContainer.bottomSheet(
      topRadius: AppRadius.radiusSheet,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: AppTheme.actionButtonBorder,
                  borderRadius: BorderRadius.circular(AppRadius.dragHandle),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.spaceMd),
            Text(
              'Share your Flash invite',
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                color: AppTheme.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: AppSpacing.spaceXs),
            Text(
              'When a friend joins with your link, your next platform booking fee is waived.',
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                color: AppTheme.navInactive,
                fontSize: 13,
                height: 1.4,
              ),
            ),
            const SizedBox(height: AppSpacing.spaceMd),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.cardBackground,
                borderRadius: BorderRadius.circular(AppRadius.radiusMd),
                border: Border.all(color: AppTheme.cardBorder),
              ),
              child: Text(
                '"$_shareMessage"',
                style: GoogleFonts.plusJakartaSans(
                  color: AppTheme.inputLabel,
                  fontSize: 13,
                  height: 1.45,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.spaceMd),
            AppButtons.primaryCTA(
              key: const Key('referral_share_copy_button'),
              onPressed: () => _copyLink(context),
              text: 'Copy invite link',
              icon: AppIcons.copy,
              backgroundColor: AppTheme.gold,
              foregroundColor: AppTheme.onyxBackground,
            ),
            const SizedBox(height: AppSpacing.spaceSm),
            AppButtons.secondaryCTA(
              key: const Key('referral_share_messages_button'),
              onPressed: () => _sendViaMessages(context),
              text: 'Send via Messages',
              icon: AppIcons.chat,
              borderColor: AppTheme.goldBorder,
              foregroundColor: AppTheme.textPrimary,
              backgroundColor: AppTheme.onyxContainer,
            ),
            const SizedBox(height: AppSpacing.spaceXs),
            TextButton(
              key: const Key('referral_share_cancel_button'),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(
                'Cancel',
                style: GoogleFonts.plusJakartaSans(
                  color: AppTheme.navInactive,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
