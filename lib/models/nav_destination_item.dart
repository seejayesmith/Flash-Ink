import 'package:flutter/material.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Strongly typed data model representing a navigation destination item.
///
/// Configures destination icons, active icons, localized/standard labels,
/// navigation routes, test keys, and optional notification badges.
class NavDestinationItem {
  /// The default icon rendered in inactive state.
  final IconData icon;

  /// The icon rendered when this destination is active. Defaults to [icon].
  final IconData? activeIcon;

  /// Display text label for this destination.
  final String label;

  /// Optional route path identifier (e.g., '/client/home' or '/artist/bookings').
  final String? route;

  /// Optional widget key for target-specific testing and identification.
  final Key? key;

  /// Whether to display a notification indicator badge on the destination.
  final bool hasNotificationBadge;

  /// Optional badge count displayed inside the badge indicator.
  final int? badgeCount;

  const NavDestinationItem({
    required this.icon,
    this.activeIcon,
    required this.label,
    this.route,
    this.key,
    this.hasNotificationBadge = false,
    this.badgeCount,
  });

  /// The active icon to render, falling back to [icon] if not provided.
  IconData get effectiveActiveIcon => activeIcon ?? icon;

  static const List<NavDestinationItem> clientDestinations = [
    NavDestinationItem(
      icon: AppIcons.viewStream,
      activeIcon: AppIcons.viewStreamFilled,
      label: 'Feed',
      route: '/client/feed',
      key: Key('nav_item_0'),
    ),
    NavDestinationItem(
      icon: AppIcons.explore,
      activeIcon: AppIcons.exploreFilled,
      label: 'Explore',
      route: '/client/explore',
      key: Key('nav_item_1'),
    ),
    NavDestinationItem(
      icon: AppIcons.bookmark,
      activeIcon: AppIcons.bookmarkFilled,
      label: 'Saved',
      route: '/client/saved',
      key: Key('nav_item_2'),
    ),
    NavDestinationItem(
      icon: AppIcons.calendar,
      activeIcon: AppIcons.calendarFilled,
      label: 'Bookings',
      route: '/client/appointments',
      key: Key('nav_item_3'),
    ),
    NavDestinationItem(
      icon: AppIcons.chat,
      activeIcon: AppIcons.chatFilled,
      label: 'Messages',
      route: '/client/messages',
      key: Key('nav_item_4'),
      hasNotificationBadge: false,
    ),
  ];

  /// Standard destinations for the Artist interface (Home, Calendar, Messages, Books, Earnings).
  static const List<NavDestinationItem> artistDestinations = [
    NavDestinationItem(
      icon: AppIcons.home,
      activeIcon: AppIcons.homeFilled,
      label: 'Home',
      route: '/artist/home',
      key: Key('nav_item_0'),
    ),
    NavDestinationItem(
      icon: AppIcons.calendar,
      activeIcon: AppIcons.calendarFilled,
      label: 'Calendar',
      route: '/artist/calendar',
      key: Key('nav_item_1'),
    ),
    NavDestinationItem(
      icon: AppIcons.photoLibrary,
      activeIcon: AppIcons.photoLibraryFilled,
      label: 'Collections',
      route: '/artist/collections',
      key: Key('nav_item_2'),
    ),
    NavDestinationItem(
      icon: AppIcons.book,
      activeIcon: AppIcons.bookFilled,
      label: 'Books',
      route: '/artist/books',
      key: Key('nav_item_3'),
    ),
    NavDestinationItem(
      icon: AppIcons.attachMoney,
      activeIcon: AppIcons.attachMoney,
      label: 'Earnings',
      route: '/artist/earnings',
      key: Key('nav_item_4'),
    ),
  ];

  /// Legacy uppercase destinations for backward compatibility.
  static const List<NavDestinationItem> legacyClientDestinations = [
    NavDestinationItem(
      icon: AppIcons.home,
      activeIcon: AppIcons.homeFilled,
      label: 'HOME',
      route: '/client/home',
      key: Key('nav_item_0'),
    ),
    NavDestinationItem(
      icon: AppIcons.search,
      activeIcon: AppIcons.search,
      label: 'EXPLORE',
      route: '/client/explore',
      key: Key('nav_item_1'),
    ),
    NavDestinationItem(
      icon: AppIcons.calendar,
      activeIcon: AppIcons.calendarFilled,
      label: 'APPOINTMENTS',
      route: '/client/appointments',
      key: Key('nav_item_2'),
    ),
    NavDestinationItem(
      icon: AppIcons.notifications,
      activeIcon: AppIcons.notificationsFilled,
      label: 'ALERTS',
      route: '/client/alerts',
      key: Key('nav_item_3'),
    ),
  ];

  /// Legacy artist destinations for backward compatibility.
  static const List<NavDestinationItem> legacyArtistDestinations = [
    NavDestinationItem(
      icon: AppIcons.home,
      activeIcon: AppIcons.homeFilled,
      label: 'HOME',
      route: '/artist/home',
      key: Key('nav_item_0'),
    ),
    NavDestinationItem(
      icon: AppIcons.calendar,
      activeIcon: AppIcons.calendarFilled,
      label: 'CALENDAR',
      route: '/artist/calendar',
      key: Key('nav_item_1'),
    ),
    NavDestinationItem(
      icon: AppIcons.chat,
      activeIcon: AppIcons.chatFilled,
      label: 'MESSAGES',
      route: '/artist/messages',
      key: Key('nav_item_2'),
      hasNotificationBadge: false,
    ),
    NavDestinationItem(
      icon: AppIcons.book,
      activeIcon: AppIcons.bookFilled,
      label: 'BOOKS',
      route: '/artist/books',
      key: Key('nav_item_3'),
    ),
    NavDestinationItem(
      icon: AppIcons.attachMoney,
      activeIcon: AppIcons.attachMoney,
      label: 'EARNINGS',
      route: '/artist/earnings',
      key: Key('nav_item_4'),
    ),
  ];

  /// Dynamically resolves standardized destination items based on the active role.
  static List<NavDestinationItem> forRole(String role) {
    switch (role.toLowerCase().trim()) {
      case 'artist':
        return artistDestinations;
      case 'legacy_artist':
        return legacyArtistDestinations;
      case 'legacy_client':
        return legacyClientDestinations;
      case 'client':
      default:
        return clientDestinations;
    }
  }

  NavDestinationItem copyWith({
    IconData? icon,
    IconData? activeIcon,
    String? label,
    String? route,
    Key? key,
    bool? hasNotificationBadge,
    int? badgeCount,
  }) {
    return NavDestinationItem(
      icon: icon ?? this.icon,
      activeIcon: activeIcon ?? this.activeIcon,
      label: label ?? this.label,
      route: route ?? this.route,
      key: key ?? this.key,
      hasNotificationBadge: hasNotificationBadge ?? this.hasNotificationBadge,
      badgeCount: badgeCount ?? this.badgeCount,
    );
  }
}
