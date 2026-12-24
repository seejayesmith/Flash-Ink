import 'package:flutter/material.dart';
import '../services/notification_service.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_theme.dart';
import 'notifications_sheet.dart';

/// Top-bar notification bell button with a live unread numeric badge.
///
/// Displays a clean bell icon with no badge or dot when unread count is `0`,
/// and overlays a gold numeric pill badge when unread notifications exist.
class NotificationBellButton extends StatelessWidget {
  final VoidCallback? onTap;
  final bool circled;
  final Color? iconColor;
  final int? explicitUnreadCount;

  const NotificationBellButton({
    super.key,
    this.onTap,
    this.circled = true,
    this.iconColor,
    this.explicitUnreadCount,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: NotificationService.unreadCountNotifier,
      builder: (context, liveUnreadCount, _) {
        final unreadCount = explicitUnreadCount ?? liveUnreadCount;
        final badgeText = unreadCount > 99 ? '99+' : '$unreadCount';
        final resolvedIconColor = iconColor ??
            (circled && unreadCount > 0
                ? AppTheme.gold
                : AppTheme.textPrimary);

        final iconWidget = Icon(
          AppIcons.notifications,
          color: resolvedIconColor,
          size: circled ? 20 : 24,
        );

        Widget buildBadge({required double top, required double right}) {
          return Positioned(
            top: top,
            right: right,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: AppTheme.gold,
                borderRadius: BorderRadius.circular(AppRadius.radiusSm),
              ),
              constraints: const BoxConstraints(
                minWidth: 14,
                minHeight: 14,
              ),
              child: Text(
                badgeText,
                style: const TextStyle(
                  color: AppTheme.onyxBackground,
                  fontSize: 8,
                  fontWeight: FontWeight.bold,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          );
        }

        return Semantics(
          button: true,
          label: unreadCount > 0
              ? 'Notifications ($unreadCount unread)'
              : 'Notifications',
          child: Tooltip(
            message: 'Notifications',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap ?? () => NotificationsSheet.show(context),
              child: SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: circled
                      ? Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E2121),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: const Color(0xFF333737),
                              width: 1.2,
                            ),
                          ),
                          child: Stack(
                            alignment: Alignment.center,
                            clipBehavior: Clip.none,
                            children: [
                              iconWidget,
                              if (unreadCount > 0)
                                buildBadge(top: -2, right: -2),
                            ],
                          ),
                        )
                      : Stack(
                          alignment: Alignment.center,
                          clipBehavior: Clip.none,
                          children: [
                            SizedBox(
                              width: 40,
                              height: 40,
                              child: Center(child: iconWidget),
                            ),
                            if (unreadCount > 0) buildBadge(top: 2, right: 2),
                          ],
                        ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
