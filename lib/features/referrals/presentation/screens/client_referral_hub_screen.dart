import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../models/user.dart';
import '../../../../providers/app_providers.dart';
import '../../../../theme/app_buttons.dart';
import '../../../../theme/app_radius.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_theme.dart';
import '../../../../widgets/flash_snack_bar.dart';
import '../../domain/models/client_referral_summary.dart';
import '../widgets/referral_share_sheet.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Client-facing hub displaying available fee-free booking credits, invite link
/// sharing, and recent referral activity.
class ClientReferralHubScreen extends StatefulWidget {
  final ClientReferralSummary? summaryOverride;

  const ClientReferralHubScreen({
    super.key,
    this.summaryOverride,
  });

  @override
  State<ClientReferralHubScreen> createState() =>
      _ClientReferralHubScreenState();
}

class _ClientReferralHubScreenState extends State<ClientReferralHubScreen> {
  ClientReferralSummary _resolveSummary(BuildContext context) {
    if (widget.summaryOverride != null) {
      return widget.summaryOverride!;
    }
    UserProfile? profile;
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      profile = container.read(currentUserProfileProvider).asData?.value;
    } catch (_) {}
    return ClientReferralSummary.fromUserProfile(profile);
  }

  Future<void> _copyInviteLink(ClientReferralSummary summary) async {
    await Clipboard.setData(ClipboardData(text: summary.inviteUrl));
    if (!mounted) return;
    FlashSnackBar.showSuccess(context, 'Invite link copied to clipboard');
  }

  @override
  Widget build(BuildContext context) {
    final summary = _resolveSummary(context);
    final creditCount = summary.freeBookingsRemaining;
    final creditUnitLabel =
        creditCount == 1 ? 'free booking ready' : 'free bookings ready';

    return Scaffold(
      backgroundColor: AppTheme.onyxBackground,
      appBar: AppBar(
        backgroundColor: AppTheme.onyxBackground,
        elevation: 0,
        leading: IconButton(
          key: const Key('referral_hub_back_button'),
          icon: const Icon(
            AppIcons.chevronLeft,
            color: AppTheme.textPrimary,
            size: 20,
          ),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(
          'Free bookings',
          style: GoogleFonts.plusJakartaSans(
            color: AppTheme.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.spaceMd,
            AppSpacing.spaceXs,
            AppSpacing.spaceMd,
            AppSpacing.spaceLg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeroBalanceBlock(
                summary: summary,
                creditCount: creditCount,
                creditUnitLabel: creditUnitLabel,
              ),
              const SizedBox(height: AppSpacing.spaceLg),
              Text(
                'How it works',
                style: GoogleFonts.plusJakartaSans(
                  color: AppTheme.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.spaceSm),
              _buildHowItWorksRow(
                step: '1',
                title: 'Send your personal link',
              ),
              const Divider(height: 1, color: AppTheme.cardBorder),
              _buildHowItWorksRow(
                step: '2',
                title: 'Your friend creates a Flash account',
              ),
              const Divider(height: 1, color: AppTheme.cardBorder),
              _buildHowItWorksRow(
                step: '3',
                title: 'Book with \$0 platform fees',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeroBalanceBlock({
    required ClientReferralSummary summary,
    required int creditCount,
    required String creditUnitLabel,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF272214),
            AppTheme.cardBackground,
          ],
        ),
        borderRadius: BorderRadius.circular(AppRadius.radiusXl),
        border: Border.all(color: AppTheme.goldBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '$creditCount',
                key: const Key('referral_hub_credit_count'),
                style: GoogleFonts.plusJakartaSans(
                  color: AppTheme.gold,
                  fontSize: 44,
                  height: 1.0,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1.2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  creditUnitLabel,
                  style: GoogleFonts.plusJakartaSans(
                    color: AppTheme.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Applied automatically at checkout so you pay \$0 in platform fees.',
            style: GoogleFonts.plusJakartaSans(
              color: AppTheme.inputLabel,
              fontSize: 14,
              height: 1.4,
            ),
          ),
          const SizedBox(height: AppSpacing.spaceMd),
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
                  key: const Key('referral_hub_copy_button'),
                  onPressed: () => _copyInviteLink(summary),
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
          const SizedBox(height: AppSpacing.spaceMd),
          AppButtons.primaryCTA(
            key: const Key('referral_hub_share_button'),
            onPressed: () =>
                ReferralShareSheet.show(context, summary: summary),
            text: 'Share your invite link',
            icon: AppIcons.iosShare,
            backgroundColor: AppTheme.gold,
            foregroundColor: AppTheme.onyxBackground,
          ),
        ],
      ),
    );
  }

  Widget _buildHowItWorksRow({
    required String step,
    required String title,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 28,
            child: Text(
              step,
              style: GoogleFonts.plusJakartaSans(
                color: AppTheme.gold,
                fontSize: 18,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              style: GoogleFonts.plusJakartaSans(
                color: AppTheme.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
