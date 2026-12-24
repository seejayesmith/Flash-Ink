import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../features/appointments/presentation/screens/appointments_screen.dart';
import '../features/artist/presentation/screens/artist_profile_screen.dart';
import '../features/explore/presentation/screens/explore_screen.dart';
import '../features/explore/presentation/screens/saved_bookmarks_screen.dart';
import '../features/messages/domain/models/message_thread.dart';
import '../features/messages/presentation/screens/messages_screen.dart';
import '../models/nav_destination_item.dart';
import '../providers/app_providers.dart';
import '../services/auth_service.dart';
import '../services/booking_sync_service.dart';
import '../services/notification_service.dart';
import '../widgets/scaffold_with_nav_bar.dart';
import 'browse_artists_screen.dart';

/// Main client feed & navigation shell hosting the 5 primary root screens:
/// 1. Feed (Browse Artists)
/// 2. Explore (Curated Drops & Spotlight)
/// 3. Saved (Bookmarked Flash Pieces & Favorited Artists)
/// 4. Bookings (Appointments Management)
/// 5. Messages (Direct Messaging Inbox)
class MainFeedScreen extends StatelessWidget {
  final AuthService? authService;
  final int initialIndex;

  const MainFeedScreen({
    super.key,
    this.authService,
    this.initialIndex = 0,
  });

  @override
  Widget build(BuildContext context) {
    final content = _MainFeedContent(
      authService: authService,
      initialIndex: initialIndex,
    );
    final hasScope = context.findAncestorWidgetOfExactType<ProviderScope>() !=
            null ||
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
            null;
    return hasScope ? content : ProviderScope(child: content);
  }
}

class _MainFeedContent extends ConsumerStatefulWidget {
  final AuthService? authService;
  final int initialIndex;

  const _MainFeedContent({
    required this.authService,
    required this.initialIndex,
  });

  @override
  ConsumerState<_MainFeedContent> createState() => _MainFeedContentState();
}

class _MainFeedContentState extends ConsumerState<_MainFeedContent> {
  static const int _exploreTabIndex = 1;
  static const int _bookingsTabIndex = 3;
  static const int _messagesTabIndex = 4;

  late int _activeTabIndex;
  late int _previousTabIndex;
  String? _lastHydratedUid;
  String? _lastBoundNotifUid;
  bool? _lastBoundNotifUseMock;

  @override
  void initState() {
    super.initState();
    _activeTabIndex = widget.initialIndex;
    _previousTabIndex =
        widget.initialIndex == _messagesTabIndex ? 0 : widget.initialIndex;
    MessageThread.unreadUpdateNotifier.addListener(_onUnreadUpdate);
    NotificationService.lastTappedPayload.addListener(_onNotificationTapped);
    if (NotificationService.lastTappedPayload.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onNotificationTapped());
    }
  }

  void _syncClientDataIfNeeded(String? activeUid, bool useMock) {
    if (_lastBoundNotifUid != activeUid || _lastBoundNotifUseMock != useMock) {
      _lastBoundNotifUid = activeUid;
      _lastBoundNotifUseMock = useMock;
      unawaited(
        NotificationService.bindNotificationsForUser(
          activeUid,
          firestore: ref.read(firebaseFirestoreProvider),
          useMock: useMock,
        ),
      );
    }

    if (useMock || activeUid == null || activeUid.trim().isEmpty) {
      _lastHydratedUid = null;
      return;
    }
    if (_lastHydratedUid == activeUid) return;
    _lastHydratedUid = activeUid;
    BookingSyncService.ensureUserChatsListener(activeUid);
    BookingSyncService.hydrateClientDataFromCloud(activeUid);
  }

  void _onNotificationTapped() {
    if (!mounted) return;
    final payload = NotificationService.lastTappedPayload.value;
    if (payload == null) return;
    NotificationService.lastTappedPayload.value = null;

    final category = (payload['category'] ?? payload['type'] ?? '').toString();
    if (category == 'direct_message' ||
        category == 'artist_message' ||
        category == 'client_message' ||
        payload.containsKey('threadId')) {
      _navigateToTab(_messagesTabIndex); // Messages tab
    } else if (category == 'books_open' || category == 'books_early_access') {
      _navigateToTab(_exploreTabIndex); // Explore tab
      final artistId = payload['artistId']?.toString().trim() ?? '';
      if (artistId.isNotEmpty) {
        unawaited(
          _openArtistProfileFromNotification(
            artistId,
            isVipEarlyAccess: category == 'books_early_access',
          ),
        );
      }
    } else if (category == 'flash_drop') {
      _navigateToTab(_exploreTabIndex); // Explore tab
    } else if (category == 'booking_confirmed' ||
        category == 'rescheduled' ||
        category == 'cancelled' ||
        category == 'reminder' ||
        category == 'client_reminder' ||
        payload.containsKey('appointmentId')) {
      _navigateToTab(_bookingsTabIndex); // Appointments tab
    }
  }

  Future<void> _openArtistProfileFromNotification(
    String artistId, {
    required bool isVipEarlyAccess,
  }) async {
    try {
      final injectedDb = ref.read(firebaseFirestoreProvider);
      final artist = await ref.read(artistRepositoryProvider).getArtist(artistId);
      if (!mounted || artist == null) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ArtistProfileScreen(
            artist: artist,
            isVipEarlyAccess: isVipEarlyAccess,
            authService: widget.authService,
            firestore: injectedDb,
          ),
        ),
      );
    } catch (_) {}
  }

  void _onUnreadUpdate() {
    if (!mounted) return;
    if (WidgetsBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    NotificationService.lastTappedPayload.removeListener(_onNotificationTapped);
    MessageThread.unreadUpdateNotifier.removeListener(_onUnreadUpdate);
    super.dispose();
  }

  void _navigateToTab(int index) {
    if (index == _activeTabIndex) return;
    setState(() {
      if (_activeTabIndex != _messagesTabIndex) {
        _previousTabIndex = _activeTabIndex;
      }
      _activeTabIndex = index;
    });
  }

  void _navigateBackFromMessages() {
    final targetIndex =
        _previousTabIndex == _messagesTabIndex ? 0 : _previousTabIndex;
    _navigateToTab(targetIndex);
  }

  @override
  Widget build(BuildContext context) {
    final useMock = ref.watch(mockModeProvider);
    final activeUid = ref.watch(activeUidProvider);
    _syncClientDataIfNeeded(activeUid, useMock);

    final unreadCount = useMock
        ? MessageThread.totalUnreadCountForClient()
        : MessageThread.totalUnreadCountForClient(activeUid);

    final navItems = NavDestinationItem.clientDestinations.map((item) {
      if (item.route == '/client/messages') {
        return NavDestinationItem(
          icon: item.icon,
          activeIcon: item.activeIcon,
          label: item.label,
          route: item.route,
          key: item.key,
          hasNotificationBadge: unreadCount > 0,
          badgeCount: unreadCount > 0 ? unreadCount : null,
        );
      }
      return item;
    }).toList(growable: false);

    final pages = [
      BrowseArtistsScreen(
        authService: widget.authService,
        showBottomNav: false,
      ),
      ExploreScreen(authService: widget.authService),
      SavedBookmarksScreen(
        authService: widget.authService,
        isTabRoot: true,
        initialTabIndex: 1,
      ),
      AppointmentsScreen(
        onExploreTap: () => _navigateToTab(_exploreTabIndex), // Switch to Explore tab
      ),
      MessagesScreen(
        showBackButton: true,
        onBack: _navigateBackFromMessages,
        currentUidOverride: activeUid,
      ),
    ];

    return ScaffoldWithNavBar(
      pages: pages,
      items: navItems,
      currentIndex: _activeTabIndex,
      onDestinationSelected: _navigateToTab,
      currentUid: activeUid,
    );
  }
}
