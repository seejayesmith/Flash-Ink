import 'package:flutter/material.dart';
import '../../../../screens/custom_request_screen.dart';
import '../../../../theme/app_radius.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_theme.dart';
import '../../../../theme/app_typography.dart';
import '../../domain/models/artist_profile.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Interactive mid-page banner inviting clients to submit a custom tattoo brief.
class CustomRequestBanner extends StatelessWidget {
  final ArtistProfile artist;
  final VoidCallback? onTap;

  const CustomRequestBanner({
    super.key,
    required this.artist,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenGutter),
      child: Semantics(
        button: true,
        label: 'Submit a Custom Request',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap ??
                () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => CustomRequestScreen(artist: artist),
                    ),
                  );
                },
            borderRadius: BorderRadius.circular(AppRadius.radiusLg),
            child: Ink(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.customRequestBackground,
                borderRadius: BorderRadius.circular(AppRadius.radiusLg),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withAlpha(80),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Row(
                children: [
                  // Copy details
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Submit a Custom Request',
                          style: AppTypography.bodySmallBold.copyWith(
                            color: AppTheme.textPrimary,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 5),
                        RichText(
                          text: TextSpan(
                            style: AppTypography.label.copyWith(
                              color: AppTheme.navInactive,
                              fontSize: 11,
                            ),
                            children: const [
                              TextSpan(text: 'Skip the DM wait  '),
                              TextSpan(
                                text: '•',
                                style: TextStyle(
                                  color: Color(0xFFFBFBF2),
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              TextSpan(text: '  2 minute guided brief'),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.spaceSm),

                  // Yellow circular CTA button with forward arrow
                  Container(
                    width: 32,
                    height: 32,
                    decoration: const BoxDecoration(
                      color: AppTheme.gold,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      AppIcons.arrowForward,
                      color: AppTheme.onyxBackground,
                      size: 16,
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
