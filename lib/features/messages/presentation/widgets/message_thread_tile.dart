import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../theme/app_radius.dart';
import '../../../../theme/app_theme.dart';
import '../../../../widgets/user_avatar.dart';
import '../../domain/models/message_thread.dart';
import '../screens/chat_conversation_screen.dart';

/// Reusable thread tile component for the Messages inbox.
class MessageThreadTile extends StatelessWidget {
  final MessageThread thread;
  final VoidCallback? onTap;
  final bool isArtistView;
  final FirebaseFirestore? firestore;

  const MessageThreadTile({
    super.key,
    required this.thread,
    this.onTap,
    this.isArtistView = false,
    this.firestore,
  });

  String _formatRelativeTime(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 60) {
      return '${diff.inMinutes}m';
    } else if (diff.inHours < 24) {
      return '${diff.inHours}h';
    } else {
      return '${diff.inDays}d';
    }
  }

  @override
  Widget build(BuildContext context) {
    final unreadCount = thread.unreadCountFor(isArtistView: isArtistView);
    final hasUnread = unreadCount > 0;
    final displayTitle = isArtistView
        ? (thread.clientName?.isNotEmpty == true
            ? thread.clientName!
            : (thread.flashTitleContext ?? 'Client'))
        : thread.artistName;
    final displaySubtitle = isArtistView
        ? (thread.flashTitleContext ?? 'Direct Consultation')
        : thread.studioName;

    final unreadLabel = hasUnread
        ? '$unreadCount unread ${unreadCount == 1 ? 'message' : 'messages'}'
        : 'No unread messages';
    final statusLabel = <String>[
      displayTitle,
      if (thread.isOnline) 'Online',
      displaySubtitle,
      if (thread.lastMessage.trim().isNotEmpty) thread.lastMessage,
      _formatRelativeTime(thread.lastMessageTime),
      unreadLabel,
    ].join(', ');

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        button: true,
        excludeSemantics: true,
        label: statusLabel,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            FocusManager.instance.primaryFocus?.unfocus();
            FocusScope.of(context).unfocus();
            if (onTap != null) {
              onTap!();
              return;
            }
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => ChatConversationScreen(
                  thread: thread,
                  isArtistView: isArtistView,
                  firestore: firestore,
                ),
              ),
            );
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.cardBackground,
              borderRadius: BorderRadius.circular(AppRadius.radiusLg),
              border: Border.all(
                color: hasUnread ? AppTheme.goldBorder : AppTheme.cardBorder,
                width: hasUnread ? 1.2 : 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withAlpha(70),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              children: [
                // Avatar with online status badge
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(1.5),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: hasUnread ? AppTheme.gold : AppTheme.darkBorder,
                          width: 1.5,
                        ),
                      ),
                      child: UserAvatar(
                        imageUrl: isArtistView ? thread.clientAvatar : thread.artistAvatar,
                        displayName: displayTitle,
                        radius: 24.5,
                        backgroundColor: AppTheme.onyxContainer,
                        foregroundColor: AppTheme.gold,
                        fallbackInitial: isArtistView ? 'C' : 'A',
                      ),
                    ),
                    if (thread.isOnline)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          width: 13,
                          height: 13,
                          decoration: BoxDecoration(
                            color: const Color(0xFF4ADE80),
                            shape: BoxShape.circle,
                            border: Border.all(color: AppTheme.cardBackground, width: 2),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 14),

                // Name, Studio/Context, and Message Snippet
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                color: AppTheme.textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _formatRelativeTime(thread.lastMessageTime),
                            style: GoogleFonts.plusJakartaSans(
                              color: hasUnread ? AppTheme.gold : AppTheme.navInactive,
                              fontSize: 11,
                              fontWeight: hasUnread ? FontWeight.bold : FontWeight.normal,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        displaySubtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          color: AppTheme.gold,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              thread.lastMessage,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                color: hasUnread ? AppTheme.textPrimary : AppTheme.navInactive,
                                fontSize: 12,
                                fontWeight: hasUnread ? FontWeight.w600 : FontWeight.normal,
                              ),
                            ),
                          ),
                          if (hasUnread) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.gold,
                                borderRadius: BorderRadius.circular(AppRadius.radiusFull),
                              ),
                              child: Text(
                                '$unreadCount',
                                style: GoogleFonts.plusJakartaSans(
                                  color: AppTheme.onyxBackground,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
