import 'package:flutter/material.dart';
import '../features/messages/domain/models/message_thread.dart';
import '../services/booking_sync_service.dart';
import '../theme/app_radius.dart';
import '../theme/app_theme.dart';
import 'flash_mark_icon.dart';
import 'notification_bell_button.dart';
import 'notifications_sheet.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Standardized top action bar for Artist screens.
///
/// Features:
/// - Standardized left-side [FlashMarkIcon] (size 36, matching avatar height) or optional back button.
/// - Dynamic messages button with a numeric unread count badge (hidden when 0).
/// - Live notification bell button immediately to the left of the account avatar.
/// - Profile avatar with gold border.
class ArtistTopBar extends StatelessWidget {
  final Key? logoKey;
  final Key? messagesKey;
  final Key? notificationsKey;
  final Key? avatarKey;
  final VoidCallback? onLogoTap;
  final VoidCallback onMessagesTap;
  final VoidCallback? onNotificationsTap;
  final VoidCallback onAvatarTap;
  final Widget avatarChild;
  final Widget? leadingWidget;
  final String? artistId;
  final int? explicitUnreadCount;
  final int? explicitNotificationUnreadCount;

  const ArtistTopBar({
    super.key,
    this.logoKey,
    this.messagesKey,
    this.notificationsKey,
    this.avatarKey,
    this.onLogoTap,
    required this.onMessagesTap,
    this.onNotificationsTap,
    required this.onAvatarTap,
    required this.avatarChild,
    this.leadingWidget,
    this.artistId,
    this.explicitUnreadCount,
    this.explicitNotificationUnreadCount,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: MessageThread.unreadUpdateNotifier,
      builder: (context, _, child) {
        final resolvedArtistId =
            (artistId != null && artistId!.trim().isNotEmpty)
                ? artistId!.trim()
                : BookingSyncService.resolveCurrentUid('');
        final unreadCount = explicitUnreadCount ??
            MessageThread.totalUnreadCountForArtist(resolvedArtistId);

        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            leadingWidget ??
                (onLogoTap != null
                    ? Semantics(
                        button: true,
                        label: 'Home',
                        child: GestureDetector(
                          key: logoKey,
                          behavior: HitTestBehavior.opaque,
                          onTap: onLogoTap,
                          child: const SizedBox(
                            width: 56,
                            height: 48,
                            child: Padding(
                              padding: EdgeInsets.only(left: 16),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: FlashMarkIcon(size: 36),
                              ),
                            ),
                          ),
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.only(left: 16),
                        child: FlashMarkIcon(
                          key: logoKey,
                          size: 36,
                        ),
                      )),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  button: true,
                  label: unreadCount > 0
                      ? 'Messages ($unreadCount unread)'
                      : 'Messages',
                  child: GestureDetector(
                    key: messagesKey ?? const Key('top_action_messages_button'),
                    behavior: HitTestBehavior.opaque,
                    onTap: onMessagesTap,
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Center(
                        child: Container(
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
                              const Icon(
                                AppIcons.chat,
                                color: Color(0xFFEEC200),
                                size: 20,
                              ),
                              if (unreadCount > 0)
                                Positioned(
                                  top: -2,
                                  right: -2,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEEC200),
                                      borderRadius: BorderRadius.circular(
                                        AppRadius.radiusSm,
                                      ),
                                    ),
                                    constraints: const BoxConstraints(
                                      minWidth: 14,
                                      minHeight: 14,
                                    ),
                                    child: Text(
                                      '$unreadCount',
                                      style: const TextStyle(
                                        color: AppTheme.onyxBackground,
                                        fontSize: 8,
                                        fontWeight: FontWeight.bold,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                NotificationBellButton(
                  key: notificationsKey ??
                      const Key('top_action_notifications_button'),
                  circled: true,
                  iconColor: const Color(0xFFEEC200),
                  explicitUnreadCount: explicitNotificationUnreadCount,
                  onTap: onNotificationsTap ??
                      () => NotificationsSheet.show(context),
                ),
                const SizedBox(width: 4),
                Semantics(
                  button: true,
                  label: 'Account and profile',
                  child: GestureDetector(
                    key: avatarKey ?? const Key('top_action_avatar_button'),
                    behavior: HitTestBehavior.opaque,
                    onTap: onAvatarTap,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      child: Center(
                        widthFactor: 1.0,
                        heightFactor: 1.0,
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: const Color(0xFFEEC200).withAlpha(120),
                              width: 1.5,
                            ),
                          ),
                          child: avatarChild,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
