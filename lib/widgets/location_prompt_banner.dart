import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_buttons.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_theme.dart';

/// Branded location permission primer displayed at the top of the artist feed
/// when location permission has not yet been granted.
class LocationPromptBanner extends StatelessWidget {
  final VoidCallback onEnableLocation;
  final VoidCallback onDismiss;
  final bool isLoading;

  const LocationPromptBanner({
    super.key,
    required this.onEnableLocation,
    required this.onDismiss,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('location_prompt_banner'),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.spaceMd,
        12,
        8,
        12,
      ),
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.circular(AppRadius.radiusLg),
        border: Border.all(color: AppTheme.goldBorder, width: 1.1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(90),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                margin: const EdgeInsets.only(top: 2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppTheme.gold.withValues(alpha: 0.14),
                  border: Border.all(color: AppTheme.goldBorder),
                ),
                child: const Icon(
                  AppIcons.location,
                  color: AppTheme.gold,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Find Tattoo Artists Near You',
                      style: GoogleFonts.plusJakartaSans(
                        color: AppTheme.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Share your location to see the closest artists, accurate distances, and local flash drops first.',
                      style: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFFB4B9B9),
                        fontSize: 12.5,
                        height: 1.38,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const Key('location_banner_dismiss_button'),
                tooltip: 'Dismiss location prompt',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                padding: EdgeInsets.zero,
                icon: const Icon(
                  AppIcons.close,
                  color: Color(0xFF919696),
                  size: 18,
                ),
                onPressed: isLoading ? null : onDismiss,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: AppButtons.primaryCTA(
              key: const Key('location_banner_enable_button'),
              text: 'Enable Location',
              icon: AppIcons.nearMe,
              isLoading: isLoading,
              backgroundColor: AppTheme.gold,
              foregroundColor: AppTheme.onyxBackground,
              onPressed: isLoading ? null : onEnableLocation,
            ),
          ),
        ],
      ),
    );
  }
}
