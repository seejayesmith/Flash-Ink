import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_radius.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Shared pill badge for flash listings.
///
/// - Claimed pieces show a muted-red `CLAIMED` badge.
/// - Available 1-of-1 (exclusive) pieces show a gold `1 of 1` badge.
/// - Repeatable (non-exclusive) available pieces render nothing.
class FlashStatusBadge extends StatelessWidget {
  final bool isClaimed;
  final bool isExclusive;
  final bool compact;
  final bool showIcon;
  final bool translucent;

  const FlashStatusBadge({
    super.key,
    required this.isClaimed,
    required this.isExclusive,
    this.compact = false,
    this.showIcon = true,
    this.translucent = false,
  });

  /// Returns whether a badge should be displayed for the given flash state.
  static bool shouldShow({
    required bool isClaimed,
    required bool isExclusive,
  }) {
    return isClaimed || isExclusive;
  }

  @override
  Widget build(BuildContext context) {
    if (!shouldShow(isClaimed: isClaimed, isExclusive: isExclusive)) {
      return const SizedBox.shrink();
    }

    final bool useTranslucentStyle = translucent && !isClaimed;
    final Color bg = isClaimed
        ? const Color(0xFF261919).withAlpha(230)
        : useTranslucentStyle
            ? const Color(0x80303030)
            : const Color(0xFF231F14).withAlpha(235);
    final Color border = isClaimed
        ? const Color(0xFF7A3535)
        : const Color(0xFF6B5920);
    final Color foreground = isClaimed
        ? const Color(0xFFF87171)
        : const Color(0xFFEEC200);
    final String label = isClaimed ? 'CLAIMED' : '1 of 1';
    final IconData icon = isClaimed
        ? AppIcons.lock
        : AppIcons.stars;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9,
        vertical: compact ? 3.5 : 4,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.radiusFull),
        border: useTranslucentStyle ? null : Border.all(color: border, width: 1),
        boxShadow: useTranslucentStyle
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withAlpha(85),
                  blurRadius: 4,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showIcon) ...[
            Icon(icon, size: compact ? 10.5 : 12, color: foreground),
            SizedBox(width: compact ? 3.5 : 4),
          ],
          Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              color: foreground,
              fontSize: compact ? 9.5 : 10.5,
              fontWeight: FontWeight.w700,
              height: 1.1,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }
}
