import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import 'adaptive_glass_container.dart';
import 'flash_image.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Canonical tattoo aesthetic style option shared between onboarding
/// and client account preferences.
class AestheticStyleOption {
  final String id;
  final String label;
  final IconData icon;
  final String image;

  const AestheticStyleOption({
    required this.id,
    required this.label,
    required this.icon,
    required this.image,
  });
}

/// Standardized aesthetic options shown in both onboarding and account settings.
const List<AestheticStyleOption> kClientAestheticOptions = [
  AestheticStyleOption(
    id: 'traditional',
    label: 'TRADITIONAL',
    icon: AppIcons.anchor,
    image: 'assets/images/flash_traditional_dagger.jpg',
  ),
  AestheticStyleOption(
    id: 'fineline',
    label: 'FINE LINE',
    icon: AppIcons.gesture,
    image: 'assets/images/flash_fineline_flora.jpg',
  ),
  AestheticStyleOption(
    id: 'japanese',
    label: 'JAPANESE',
    icon: AppIcons.water,
    image: 'assets/images/flash_japanese_koi.jpg',
  ),
  AestheticStyleOption(
    id: 'realism',
    label: 'REALISM',
    icon: AppIcons.visibility,
    image: 'assets/images/flash_american_eagle.jpg',
  ),
  AestheticStyleOption(
    id: 'blackwork',
    label: 'BLACKWORK',
    icon: AppIcons.contrast,
    image: 'assets/images/flash_blackwork_skull.jpg',
  ),
  AestheticStyleOption(
    id: 'watercolor',
    label: 'WATERCOLOR',
    icon: AppIcons.palette,
    image: 'assets/images/flash_traditional_moth.jpg',
  ),
];

/// Normalizes stored aesthetic identifiers (e.g. 'fine_line', 'Fine Line')
/// to their canonical IDs ('fineline').
String normalizeAestheticId(String raw) {
  return raw.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), '');
}

/// Visual image card for a tattoo aesthetic style, matching the onboarding
/// aesthetics selection grid.
class AestheticStyleCard extends StatelessWidget {
  final AestheticStyleOption option;
  final bool isSelected;
  final VoidCallback onTap;

  const AestheticStyleCard({
    super.key,
    required this.option,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isSelected,
      label: option.label,
      child: AdaptiveGlassContainer(
        useGradient: false,
        borderRadius: AppRadius.radiusLg,
        isSelected: isSelected,
        onTap: onTap,
        child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.radiusLg - 1.0),
        child: Stack(
          children: [
            // Background image with graceful fallback
            Positioned.fill(
              child: FlashImage(
                urlOrPath: option.image,
                fit: BoxFit.cover,
                color: Colors.black.withAlpha(isSelected ? 90 : 150),
                colorBlendMode: BlendMode.darken,
                errorWidget: Center(
                  child: Icon(
                    option.icon,
                    color: (isSelected
                            ? const Color(0xFFEEC200)
                            : const Color(0xFF4D5252))
                        .withAlpha(80),
                    size: 48,
                  ),
                ),
              ),
            ),
            // Subtle bottom gradient for label contrast
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black.withAlpha(180),
                    ],
                    stops: const [0.45, 1.0],
                  ),
                ),
              ),
            ),
            // Label & selection checkmark
            Positioned(
              bottom: AppSpacing.spaceMd,
              left: AppSpacing.spaceSm,
              right: AppSpacing.spaceSm,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      option.label,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFFF9FAFA),
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                  if (isSelected) ...[
                    AppGaps.gapXs,
                    const Icon(
                      AppIcons.checkCircleFilled,
                      color: Color(0xFFEEC200),
                      size: 16,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}
