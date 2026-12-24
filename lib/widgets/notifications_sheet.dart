import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/app_notification.dart';
import '../services/notification_service.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_theme.dart';
import 'adaptive_glass_container.dart';

/// Modal bottom sheet displaying the user's active in-app notifications,
/// allowing read state updates, swipe-to-dismiss, and tap-to-navigate.
class NotificationsSheet extends StatefulWidget {
  final FirebaseFirestore? firestore;

  const NotificationsSheet({
    super.key,
    this.firestore,
  });

  static Future<void> show(
    BuildContext context, {
    FirebaseFirestore? firestore,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => NotificationsSheet(firestore: firestore),
    );
  }

  @override
  State<NotificationsSheet> createState() => _NotificationsSheetState();
}

class _NotificationsSheetState extends State<NotificationsSheet> {
  @override
  void initState() {
    super.initState();
    if (NotificationService.unreadCountNotifier.value == 0) {
      unawaited(NotificationService.syncAppBadgeCount(0, force: true));
    }
  }

  IconData _iconForCategory(String category) {
    switch (category) {
      case 'direct_message':
      case 'artist_message':
      case 'client_message':
        return AppIcons.chat;
      case 'flash_drop':
        return AppIcons.flash;
      case 'books_open':
      case 'books_early_access':
        return AppIcons.book;
      case 'booking_confirmed':
      case 'booking_request':
      case 'custom_request':
      case 'touchup_booked':
        return AppIcons.eventAvailable;
      case 'rescheduled':
        return AppIcons.calendarMonth;
      case 'cancelled':
      case 'booking_cancelled':
        return AppIcons.eventBusy;
      case 'reminder':
      case 'client_reminder':
      case 'artist_reminder':
        return AppIcons.clock;
      case 'payout_released':
      case 'checkin_confirmed':
        return AppIcons.payments;
      default:
        return AppIcons.notifications;
    }
  }

  String _formatRelativeTime(DateTime createdAt) {
    if (createdAt.millisecondsSinceEpoch <= 0) return '';
    final diff = DateTime.now().difference(createdAt);
    if (diff.inSeconds < 60) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[createdAt.month - 1]} ${createdAt.day}';
  }

  void _handleNotificationTap(AppNotification item) {
    unawaited(
      NotificationService.markAsRead(item.id, firestore: widget.firestore),
    );
    Navigator.of(context).pop();
    NotificationService.lastTappedPayload.value = item.toPayload();
  }

  @override
  Widget build(BuildContext context) {
    final maxListHeight = MediaQuery.sizeOf(context).height * 0.55;

    return AdaptiveGlassContainer.bottomSheet(
      glassEnabled: true,
      androidSurfaceColor: const Color(0xFF161818),
      selectedBorderColor: AppTheme.gold,
      unselectedBorderColor: AppTheme.gold,
      selectedBorderWidth: 1.5,
      unselectedBorderWidth: 1.5,
      topRadius: AppRadius.radiusSheet,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: ValueListenableBuilder<List<AppNotification>>(
          valueListenable: NotificationService.notificationsNotifier,
          builder: (context, items, _) {
            final unreadCount = items.where((item) => !item.isRead).length;

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFF333838),
                      borderRadius: BorderRadius.circular(AppRadius.dragHandle),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.gold.withAlpha(28),
                        borderRadius: BorderRadius.circular(AppRadius.radiusMd),
                        border: Border.all(
                          color: AppTheme.gold.withAlpha(120),
                          width: 1,
                        ),
                      ),
                      child: const Icon(
                        AppIcons.notificationsFilled,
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
                            'Notifications',
                            style: GoogleFonts.plusJakartaSans(
                              color: AppTheme.textPrimary,
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            unreadCount > 0
                                ? '$unreadCount unread'
                                : 'All caught up',
                            style: GoogleFonts.plusJakartaSans(
                              color: AppTheme.navInactiveAlt,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (unreadCount > 0)
                      TextButton(
                        key: const Key('notifications_mark_all_read'),
                        onPressed: () => NotificationService.markAllAsRead(
                          firestore: widget.firestore,
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: AppTheme.gold,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                        ),
                        child: Text(
                          'Mark all read',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    IconButton(
                      key: const Key('notifications_close_button'),
                      tooltip: 'Close',
                      icon: const Icon(
                        AppIcons.close,
                        color: AppTheme.navInactive,
                        size: 20,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E2121),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: AppTheme.darkBorder,
                              ),
                            ),
                            child: const Icon(
                              AppIcons.notifications,
                              color: AppTheme.navInactive,
                              size: 26,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'No notifications yet',
                            style: GoogleFonts.plusJakartaSans(
                              color: AppTheme.textPrimary,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Booking updates, flash drops, and messages will appear here.',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.plusJakartaSans(
                              color: AppTheme.navInactiveAlt,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxListHeight),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final item = items[index];
                        final relativeTime =
                            _formatRelativeTime(item.createdAt);

                        return Dismissible(
                          key: ValueKey('notif_dismiss_${item.id}'),
                          direction: DismissDirection.endToStart,
                          background: Container(
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.only(right: 20),
                            decoration: BoxDecoration(
                              color: AppTheme.inputError.withAlpha(45),
                              borderRadius:
                                  BorderRadius.circular(AppRadius.radiusMd),
                            ),
                            child: const Icon(
                              AppIcons.delete,
                              color: AppTheme.inputError,
                              size: 20,
                            ),
                          ),
                          onDismissed: (_) =>
                              NotificationService.deleteNotification(
                            item.id,
                            firestore: widget.firestore,
                          ),
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              key: Key('notification_item_${item.id}'),
                              borderRadius:
                                  BorderRadius.circular(AppRadius.radiusMd),
                              onTap: () => _handleNotificationTap(item),
                              child: Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: item.isRead
                                      ? AppTheme.cardBackground
                                      : const Color(0xFF1F1E18),
                                  borderRadius: BorderRadius.circular(
                                    AppRadius.radiusMd,
                                  ),
                                  border: Border.all(
                                    color: item.isRead
                                        ? AppTheme.cardBorder
                                        : AppTheme.goldBorder,
                                  ),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      width: 38,
                                      height: 38,
                                      decoration: BoxDecoration(
                                        color: item.isRead
                                            ? const Color(0xFF222525)
                                            : AppTheme.gold.withAlpha(28),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        _iconForCategory(item.category),
                                        color: item.isRead
                                            ? AppTheme.navInactive
                                            : AppTheme.gold,
                                        size: 18,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  item.title,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: GoogleFonts
                                                      .plusJakartaSans(
                                                    color: AppTheme.textPrimary,
                                                    fontSize: 14,
                                                    fontWeight: item.isRead
                                                        ? FontWeight.w600
                                                        : FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                              if (relativeTime.isNotEmpty) ...[
                                                const SizedBox(width: 8),
                                                Text(
                                                  relativeTime,
                                                  style: GoogleFonts
                                                      .plusJakartaSans(
                                                    color:
                                                        AppTheme.navInactiveAlt,
                                                    fontSize: 11,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          if (item.body.isNotEmpty) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                              item.body,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style:
                                                  GoogleFonts.plusJakartaSans(
                                                color: AppTheme.inputLabel,
                                                fontSize: 13,
                                                height: 1.35,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    if (!item.isRead) ...[
                                      const SizedBox(width: 8),
                                      Container(
                                        margin: const EdgeInsets.only(top: 6),
                                        width: 8,
                                        height: 8,
                                        decoration: const BoxDecoration(
                                          color: AppTheme.gold,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
