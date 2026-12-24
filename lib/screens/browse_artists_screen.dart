import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/utils/distance_calculator.dart';
import '../core/widgets/flash_bottom_nav_bar.dart';
import '../models/artist.dart';
import '../models/user.dart';
import '../providers/app_providers.dart';
import '../services/auth_service.dart';
import '../services/location_service.dart';
import '../theme/app_buttons.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_theme.dart';
import '../widgets/adaptive_glass_container.dart';
import '../widgets/artist_card.dart';
import '../widgets/card_expand_page_route.dart';
import '../widgets/flash_image.dart';
import '../widgets/flash_snack_bar.dart';
import '../widgets/flash_switch.dart';
import '../widgets/flash_tab_header.dart';
import '../widgets/location_prompt_banner.dart';
import '../widgets/notification_bell_button.dart';
import '../widgets/notifications_sheet.dart';
import '../widgets/user_avatar.dart';
import '../features/artist/presentation/screens/artist_profile_screen.dart';
import 'client_account_screen.dart';
import '../widgets/guest_auth_prompt_bottom_sheet.dart';
import 'package:flash_ink/theme/app_icons.dart';

enum ArtistSortOption {
  recommended('Recommended', 'Sort by', 'Sort by'),
  distance('Distance: Nearest First', 'Sort: Nearest', 'Nearest'),
  rating('Rating: Highest Rated', 'Sort: Top Rated', 'Top Rated'),
  deposit('Min Deposit: Low to High', 'Sort: Min Deposit', 'Min Deposit');

  final String label;
  final String chipLabel;
  final String shortLabel;
  const ArtistSortOption(this.label, this.chipLabel, this.shortLabel);
}

class BrowseArtistsScreen extends StatelessWidget {
  final AuthService? authService;
  final bool showBottomNav;
  final List<Artist>? initialArtists;

  const BrowseArtistsScreen({
    super.key,
    this.authService,
    this.showBottomNav = true,
    this.initialArtists,
  });

  @override
  Widget build(BuildContext context) {
    final content = _BrowseArtistsContent(
      authService: authService,
      showBottomNav: showBottomNav,
      initialArtists: initialArtists,
    );
    final hasScope = context.findAncestorWidgetOfExactType<ProviderScope>() !=
            null ||
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
            null;
    return hasScope ? content : ProviderScope(child: content);
  }
}

class _BrowseArtistsContent extends ConsumerStatefulWidget {
  final AuthService? authService;
  final bool showBottomNav;
  final List<Artist>? initialArtists;

  const _BrowseArtistsContent({
    required this.authService,
    required this.showBottomNav,
    required this.initialArtists,
  });

  @override
  ConsumerState<_BrowseArtistsContent> createState() =>
      _BrowseArtistsContentState();
}

class _BrowseArtistsContentState extends ConsumerState<_BrowseArtistsContent> {
  static const String _locationBannerDismissedKey = 'location_banner_dismissed';

  AuthService get _authService =>
      widget.authService ?? ref.read(authServiceProvider);
  String? _lastObservedUid;
  int _activeNavIndex = 0;

  // Search state
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  // Sort state
  ArtistSortOption _sortOption = ArtistSortOption.recommended;
  bool _userManuallySelectedSort = false;
  bool _hasAppliedAutoDistanceSort = false;

  // Location primer banner state
  bool _showLocationBanner = false;
  bool _isRequestingBannerLocation = false;

  // Filter selection state
  bool _filterBooksOpen = false;
  bool _filterFavorited = false;
  bool _filterQueerArtists = false;
  bool _filterFemale = false;
  bool _filterBipoc = false;
  bool _filterSilentAppointment = false;
  bool _filterNearby = false;
  String? _userCity;
  final Set<String> _selectedStyles = <String>{};
  double _maxDeposit = 200.0;
  double _maxPrice = 800.0;

  bool get _hasActiveFilters =>
      _searchQuery.isNotEmpty ||
      _filterBooksOpen ||
      _filterFavorited ||
      _filterQueerArtists ||
      _filterFemale ||
      _filterBipoc ||
      _filterSilentAppointment ||
      _filterNearby ||
      _selectedStyles.isNotEmpty ||
      _maxDeposit < 200.0 ||
      _maxPrice < 800.0;

  int get _activeFilterCount {
    int count = 0;
    if (_filterBooksOpen) count++;
    if (_filterFavorited) count++;
    if (_filterQueerArtists) count++;
    if (_filterFemale) count++;
    if (_filterBipoc) count++;
    if (_filterSilentAppointment) count++;
    if (_filterNearby) count++;
    count += _selectedStyles.length;
    if (_maxDeposit < 200.0) count++;
    if (_maxPrice < 800.0) count++;
    return count;
  }

  List<Artist> _computeFilteredArtists({
    required List<Artist> source,
    required GeoPointCoords? clientCoords,
    required UserProfile? userProfile,
    required Set<String> savedArtistIds,
    required SavedArtistIdsNotifier savedArtistNotifier,
  }) {
    final query = _searchQuery.trim().toLowerCase();

    final filtered = source.map((artist) {
      final isFavorited = savedArtistIds.contains(artist.id) ||
          (artist.isFavorited &&
              !savedArtistNotifier.isExplicitlyRemoved(artist.id));
      return isFavorited != artist.isFavorited
          ? artist.copyWith(isFavorited: isFavorited)
          : artist;
    }).where((artist) {
      if (query.isNotEmpty) {
        final matchesQuery = artist.name.toLowerCase().contains(query) ||
            artist.username.toLowerCase().contains(query) ||
            artist.studioName.toLowerCase().contains(query) ||
            artist.studioType.toLowerCase().contains(query) ||
            artist.location.toLowerCase().contains(query) ||
            artist.tags.any((t) => t.toLowerCase().contains(query));
        if (!matchesQuery) return false;
      }
      if (_filterBooksOpen && !artist.isBooksOpen) {
        return false;
      }
      if (_filterFavorited && !artist.isFavorited) {
        return false;
      }
      if (_filterQueerArtists) {
        final isQueer = artist.tags.any((t) =>
            t.toLowerCase().contains('queer') ||
            t.toLowerCase().contains('lgbt'));
        if (!isQueer) return false;
      }
      if (_filterFemale) {
        final isFemale = artist.tags.any((t) =>
            t.toLowerCase().contains('female') ||
            t.toLowerCase().contains('women'));
        if (!isFemale) return false;
      }
      if (_filterBipoc) {
        final isBipoc = artist.tags.any((t) =>
            t.toLowerCase().contains('bipoc') ||
            t.toLowerCase().contains('indigenous') ||
            t.toLowerCase().contains('black') ||
            t.toLowerCase().contains('person of color'));
        if (!isBipoc) return false;
      }
      if (_filterSilentAppointment) {
        final isSilent =
            artist.tags.any((t) => t.toLowerCase().contains('silent')) ||
                artist.policies.any(
                    (p) => p.description.toLowerCase().contains('silent')) ||
                artist.bio.toLowerCase().contains('silent');
        if (!isSilent) return false;
      }
      if (_filterNearby) {
        final radiusMiles = (userProfile?.travelRadiusMiles ?? 50).toDouble();
        if (clientCoords != null && artist.distanceMiles != null) {
          if (artist.distanceMiles! > radiusMiles) return false;
        } else {
          final loc = artist.location.toLowerCase();
          final targetCity = (_userCity ??
                  userProfile?.cityState?.split(',').first.trim() ??
                  '')
              .toLowerCase();
          if (targetCity.isNotEmpty) {
            if (!loc.contains(targetCity)) return false;
          } else {
            return false;
          }
        }
      }
      if (_selectedStyles.isNotEmpty) {
        final matchesStyle = artist.tags.any((tag) => _selectedStyles
            .any((sel) => tag.toLowerCase().contains(sel.toLowerCase())));
        if (!matchesStyle) return false;
      }
      if (artist.minDeposit > _maxDeposit) {
        return false;
      }
      if (artist.flashArtworks.isNotEmpty) {
        final hasAffordablePiece =
            artist.flashArtworks.any((p) => p.price <= _maxPrice);
        if (!hasAffordablePiece) return false;
      }
      return true;
    }).toList();

    switch (_sortOption) {
      case ArtistSortOption.distance:
        filtered.sort((a, b) {
          final distA = a.distanceMiles ??
              DistanceCalculator.tryParseMiles(a.distance) ??
              double.infinity;
          final distB = b.distanceMiles ??
              DistanceCalculator.tryParseMiles(b.distance) ??
              double.infinity;
          return distA.compareTo(distB);
        });
        break;
      case ArtistSortOption.rating:
        filtered.sort((a, b) => b.rating.compareTo(a.rating));
        break;
      case ArtistSortOption.deposit:
        filtered.sort((a, b) => a.minDeposit.compareTo(b.minDeposit));
        break;
      case ArtistSortOption.recommended:
        break;
    }

    return filtered;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initLocationFeedState();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _isLocationPermissionGranted(
    LocationPermission permission,
    bool serviceEnabled,
  ) {
    return serviceEnabled &&
        (permission == LocationPermission.whileInUse ||
            permission == LocationPermission.always);
  }

  Future<void> _persistLocationBannerDismissed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_locationBannerDismissedKey, true);
    } catch (_) {}
  }

  Future<void> _initLocationFeedState() async {
    if (!mounted) return;
    final useLive = ref.read(useLiveLocationPreferenceProvider);
    if (!useLive) {
      setState(() => _showLocationBanner = false);
      return;
    }

    final serviceEnabled = await LocationService.isLocationServiceEnabled();
    final perm = await LocationService.checkPermission();
    if (!mounted) return;

    if (_isLocationPermissionGranted(perm, serviceEnabled)) {
      setState(() => _showLocationBanner = false);
      final existingCoords = ref.read(effectiveClientCoordinatesProvider);
      if (existingCoords != null && existingCoords.isValid) {
        if (!_userManuallySelectedSort && !_hasAppliedAutoDistanceSort) {
          setState(() {
            _sortOption = ArtistSortOption.distance;
            _hasAppliedAutoDistanceSort = true;
          });
        }
      } else {
        await ref.read(liveGpsCoordinatesProvider.notifier).refreshFromDevice();
      }
      return;
    }

    bool dismissed = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      dismissed = prefs.getBool(_locationBannerDismissedKey) ?? false;
    } catch (_) {}

    if (mounted && !dismissed) {
      setState(() => _showLocationBanner = true);
    }
  }

  Future<void> _handleBannerEnableLocation() async {
    if (_isRequestingBannerLocation) return;
    setState(() => _isRequestingBannerLocation = true);

    try {
      final serviceEnabled = await LocationService.isLocationServiceEnabled();
      if (!serviceEnabled) {
        await LocationService.openLocationSettings();
        if (mounted) {
          FlashSnackBar.showInfo(
            context,
            'Turn on location services in device settings to see nearby artists first.',
          );
        }
        return;
      }

      final perm = await LocationService.checkPermission();
      if (perm == LocationPermission.deniedForever) {
        await LocationService.openAppSettings();
        if (mounted) {
          FlashSnackBar.showInfo(
            context,
            'Location access is blocked in device settings. Enable it there to sort by nearest.',
          );
        }
        return;
      }

      final loc = await LocationService.getCurrentLocation();
      if (!mounted) return;

      if (loc != null) {
        ref.read(useLiveLocationPreferenceProvider.notifier).setEnabled(true);
        ref.read(liveGpsCoordinatesProvider.notifier).setCoordinates(
              GeoPointCoords(latitude: loc.latitude, longitude: loc.longitude),
            );
        await _persistLocationBannerDismissed();
        if (!mounted) return;
        setState(() {
          if (loc.city != null && loc.city!.isNotEmpty) {
            _userCity = loc.city;
          }
          _showLocationBanner = false;
          if (!_userManuallySelectedSort) {
            _sortOption = ArtistSortOption.distance;
            _hasAppliedAutoDistanceSort = true;
          }
        });
      } else {
        await _persistLocationBannerDismissed();
        if (!mounted) return;
        setState(() => _showLocationBanner = false);
        FlashSnackBar.showInfo(
          context,
          'You can enable location anytime from the Nearby filter or Account settings.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isRequestingBannerLocation = false);
      }
    }
  }

  Future<void> _handleBannerDismiss() async {
    setState(() => _showLocationBanner = false);
    await _persistLocationBannerDismissed();
  }

  Future<void> _handleNearbyChipTap() async {
    final currentCoords = ref.read(effectiveClientCoordinatesProvider);
    if (!_filterNearby && currentCoords == null) {
      final loc = await LocationService.getCurrentLocation();
      if (loc != null && mounted) {
        ref.read(useLiveLocationPreferenceProvider.notifier).setEnabled(true);
        ref.read(liveGpsCoordinatesProvider.notifier).setCoordinates(
              GeoPointCoords(latitude: loc.latitude, longitude: loc.longitude),
            );
        unawaited(_persistLocationBannerDismissed());
        setState(() {
          _showLocationBanner = false;
          if (loc.city != null && loc.city!.isNotEmpty) {
            _userCity = loc.city;
          }
          if (!_userManuallySelectedSort) {
            _sortOption = ArtistSortOption.distance;
            _hasAppliedAutoDistanceSort = true;
          }
        });
      }
    }
    if (mounted) {
      setState(() => _filterNearby = !_filterNearby);
    }
  }

  Future<void> _toggleFavorite(Artist targetArtist) async {
    final authenticated = await GuestAuthPromptBottomSheet.ensureAuthenticated(
      context,
      actionType: AuthActionPromptType.favoriteArtist,
      authService: _authService,
    );
    if (!authenticated || !mounted) return;

    final nextFavorited = !targetArtist.isFavorited;

    await ref
        .read(savedArtistIdsProvider.notifier)
        .setSaved(targetArtist.id, isSaved: nextFavorited);

    if (!mounted) return;
    FlashSnackBar.showInfo(
      context,
      nextFavorited
          ? 'Saved ${targetArtist.name} to favorites'
          : 'Removed ${targetArtist.name} from favorites',
      duration: const Duration(seconds: 1),
    );
  }

  void _handleViewProfile(Artist artist, {Rect? sourceRect}) {
    Navigator.push(
      context,
      CardExpandPageRoute(
        page: ArtistProfileScreen(artist: artist),
        sourceRect: sourceRect,
        sourceChild: ArtistCard(
          artist: artist,
          showOuterBorder: false,
          onViewProfile: () {},
          onToggleFavorite: () {},
        ),
      ),
    );
  }

  String? _resolveAvatarUrl(UserProfile? profile) {
    if (profile?.photoUrl != null && profile!.photoUrl!.isNotEmpty) {
      return profile.photoUrl;
    }
    try {
      final authPhoto = _authService.currentUser?.photoURL;
      if (authPhoto != null && authPhoto.isNotEmpty) {
        return authPhoto;
      }
    } catch (_) {}
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final activeUid = ref.watch(activeUidProvider);
    if (_lastObservedUid != activeUid) {
      _lastObservedUid = activeUid;
      _userCity = null;
    }

    final artistsAsync = ref.watch(artistsWithDistanceProvider);
    final savedArtistIds = ref.watch(savedArtistIdsProvider);
    final savedArtistNotifier = ref.read(savedArtistIdsProvider.notifier);
    final userProfile = ref.watch(currentUserProfileProvider).maybeWhen(
          data: (u) => u,
          orElse: () => null,
        );
    final useLiveLocation = ref.watch(useLiveLocationPreferenceProvider);
    final clientCoords = ref.watch(effectiveClientCoordinatesProvider);

    if (useLiveLocation &&
        clientCoords != null &&
        clientCoords.isValid &&
        ((!_hasAppliedAutoDistanceSort && !_userManuallySelectedSort) ||
            _showLocationBanner)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _showLocationBanner = false;
          if (!_userManuallySelectedSort && !_hasAppliedAutoDistanceSort) {
            _sortOption = ArtistSortOption.distance;
            _hasAppliedAutoDistanceSort = true;
          }
        });
      });
    } else if (!useLiveLocation && _showLocationBanner) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _showLocationBanner = false);
      });
    }

    final allArtists = widget.initialArtists != null
        ? widget.initialArtists!
            .map((a) => a.withLiveDistanceFrom(clientCoords))
            .toList(growable: false)
        : artistsAsync.maybeWhen(
            data: (list) => list,
            orElse: () => const <Artist>[],
          );

    final avatarUrl = _resolveAvatarUrl(userProfile);
    final mediaQuery = MediaQuery.of(context);
    return Scaffold(
      backgroundColor: const Color(0xFF121414),
      body: FlashNavBarScope(
        hasFloatingNavBar: widget.showBottomNav,
        child: Stack(
          children: [
          // 1. Edge-to-Edge Feed with Header and Snapping List
          SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Header (Sticky)
                _buildHeader(avatarUrl),

                // Search Bar (Sticky)
                _buildSearchBar(),

                // Filter Chips Row (Sticky)
                _buildFilterRow(),

                if (_showLocationBanner) ...[
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.screenGutter,
                    ),
                    child: LocationPromptBanner(
                      isLoading: _isRequestingBannerLocation,
                      onEnableLocation: _handleBannerEnableLocation,
                      onDismiss: _handleBannerDismiss,
                    ),
                  ),
                ],

                const SizedBox(height: 4),

                // Snapping Artist Feed
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      const topOffset = AppSpacing.spaceXs; // 8.0px
                      const cardGap = 18.0; // Consistent 18px gap between cards

                      // Calculate available space for the card so it fits between
                      // the top filters and the floating bottom navigation bar
                      final bottomNavHeight = AppTheme.navBarHeight;
                      final bottomNavFloatingOffset =
                          mediaQuery.padding.bottom + AppTheme.navBarBottomMargin;
                      final bottomNavTotalOcclusion =
                          bottomNavFloatingOffset + bottomNavHeight;
                      const bottomBreathingGap = 14.0;
                      final bottomReserved =
                          bottomNavTotalOcclusion + bottomBreathingGap;

                      final cardHeight =
                          (constraints.maxHeight - bottomReserved - topOffset)
                              .clamp(460.0, 600.0);
                      final itemExtent = cardHeight + cardGap;

                      // Allow the last card to scroll up and snap to the exact same top position
                      final bottomPadding =
                          (constraints.maxHeight - itemExtent - topOffset)
                              .clamp(0.0, double.infinity);

                      final displayArtists = _computeFilteredArtists(
                        source: allArtists,
                        clientCoords: clientCoords,
                        userProfile: userProfile,
                        savedArtistIds: savedArtistIds,
                        savedArtistNotifier: savedArtistNotifier,
                      );

                      if (displayArtists.isEmpty) {
                        return ListView(
                          padding: EdgeInsets.only(
                            left: AppSpacing.screenGutter,
                            right: AppSpacing.screenGutter,
                            top: topOffset,
                            bottom: bottomReserved,
                          ),
                          children: [
                            _buildEmptyState(
                              bottomReserved: bottomReserved,
                              hasAnyArtistsInDb: allArtists.isNotEmpty,
                            ),
                          ],
                        );
                      }

                      return ListView.builder(
                        physics: SnappingScrollPhysics(itemHeight: itemExtent),
                        padding: EdgeInsets.only(
                          left: AppSpacing.screenGutter,
                          right: AppSpacing.screenGutter,
                          top: topOffset,
                          bottom: bottomPadding,
                        ),
                        itemCount: displayArtists.length,
                        itemBuilder: (context, index) {
                          final artist = displayArtists[index];
                          return SizedBox(
                            height: itemExtent,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: cardGap),
                              child: Builder(
                                builder: (cardContext) {
                                  return ArtistCard(
                                    artist: artist,
                                    onViewProfile: () => _handleViewProfile(
                                      artist,
                                      sourceRect:
                                          CardExpandPageRoute.rectFromContext(
                                        cardContext,
                                      ),
                                    ),
                                    onToggleFavorite: () =>
                                        _toggleFavorite(artist),
                                  );
                                },
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),

          // 2. Floating Translucent/Glassmorphic Bottom Navigation Bar (if standalone)
          if (widget.showBottomNav)
            Positioned(
              left: AppSpacing.screenGutter,
              right: AppSpacing.screenGutter,
              bottom: mediaQuery.padding.bottom + AppTheme.navBarBottomMargin,
              child: FlashBottomNavBar(
                currentIndex: _activeNavIndex,
                onTap: (index) => setState(() => _activeNavIndex = index),
                role: 'legacy_client',
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Sticky Header: "Browse Artists" bold title + notification bell + user avatar
  Widget _buildHeader(String? avatarUrl) {
    return FlashTabHeader(
      title: 'Browse Artists',
      actions: [
        NotificationBellButton(
          key: const Key('feed_notifications_button'),
          circled: true,
          onTap: () => NotificationsSheet.show(
            context,
            firestore: ref.read(firebaseFirestoreProvider),
          ),
        ),
        const SizedBox(width: 4),
        Semantics(
          button: true,
          label: 'Account settings',
          child: Tooltip(
            message: 'Account',
            child: GestureDetector(
              key: const Key('client_avatar_button'),
              behavior: HitTestBehavior.opaque,
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ClientAccountScreen(
                      authService: widget.authService ?? _authService,
                    ),
                  ),
                );
                if (mounted) {
                  ref.invalidate(currentUserProfileProvider);
                  setState(() {});
                }
              },
              child: SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color(0xFF4D4530),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withAlpha(80),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: ClipOval(
                      child: UserAvatar.isValidUrl(avatarUrl)
                          ? FlashImage(
                              urlOrPath: avatarUrl!,
                              width: 40,
                              height: 40,
                              fit: BoxFit.cover,
                              errorWidget: const Center(
                                child: Icon(
                                  AppIcons.personFilled,
                                  size: 22,
                                ),
                              ),
                            )
                          : const Center(
                              child: Icon(
                                AppIcons.personFilled,
                                size: 22,
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Sticky Search Bar: Dark rounded pill container matching Explore design language
  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.screenGutter,
        vertical: AppSpacing.spaceXs,
      ),
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          color: AppTheme.cardBackground,
          borderRadius: BorderRadius.circular(AppRadius.radiusFull),
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.radiusFull),
          border: Border.all(color: AppTheme.cardBorder, width: 1.2),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const Padding(
              padding: EdgeInsets.only(left: 14, right: 10),
              child: Icon(AppIcons.search, color: AppTheme.navInactive, size: 20),
            ),
            Expanded(
              child: TextField(
                controller: _searchController,
                textAlignVertical: TextAlignVertical.center,
                onChanged: (val) {
                  setState(() {
                    _searchQuery = val;
                  });
                },
                style: GoogleFonts.plusJakartaSans(
                  color: AppTheme.textPrimary,
                  fontSize: 14,
                  height: 1.2,
                ).copyWith(
                  leadingDistribution: TextLeadingDistribution.even,
                ),
                decoration: InputDecoration(
                  isCollapsed: true,
                  hintText: 'Search artists, studios, styles...',
                  hintStyle: GoogleFonts.plusJakartaSans(
                    color: AppTheme.navInactive,
                    fontSize: 14,
                    height: 1.2,
                  ).copyWith(
                    leadingDistribution: TextLeadingDistribution.even,
                  ),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  contentPadding: EdgeInsets.only(
                    bottom: 5,
                    right: _searchController.text.isNotEmpty ? 0 : 14,
                  ),
                ),
              ),
            ),
            if (_searchController.text.isNotEmpty)
              IconButton(
                tooltip: 'Clear search',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 48),
                icon: const Icon(AppIcons.close, color: AppTheme.navInactive, size: 18),
                onPressed: () {
                  setState(() {
                    _searchController.clear();
                    _searchQuery = '';
                  });
                },
              ),
          ],
        ),
      ),
    );
  }

  /// Sticky Horizontal Filter Row with pinned Sort button and scrollable Filter Chips
  Widget _buildFilterRow() {
    final activeCount = _activeFilterCount;
    final filterLabel = activeCount > 0 ? 'Filters ($activeCount)' : 'Filters';
    final sortLabel = _sortOption.shortLabel;

    return SizedBox(
      height: 48,
      child: Row(
        children: [
          // Pinned borderless "Sort" button with up/down arrow and selected sort label
          Padding(
            padding: const EdgeInsets.only(left: AppSpacing.screenGutter),
            child: Semantics(
              button: true,
              label: 'Sort artists, currently ${_sortOption.label}',
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: InkWell(
                  key: const Key('sort_by_chip'),
                  onTap: _showSortModal,
                  borderRadius: BorderRadius.circular(AppRadius.radiusSm),
                  child: Center(
                    widthFactor: 1.0,
                    heightFactor: 1.0,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            AppIcons.swapVert,
                            size: 20,
                            color: Color(0xFFF9FAFA),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            sortLabel,
                            style: GoogleFonts.plusJakartaSans(
                              color: const Color(0xFFF9FAFA),
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Vertical divider between Sort and scrollable chips
          Container(
            height: 20,
            width: 1,
            margin: const EdgeInsets.symmetric(horizontal: 10),
            color: const Color(0xFF383B3B),
          ),

          // Scrollable Filter Chips
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.only(
                right: AppSpacing.screenGutter,
              ),
              child: Row(
                children: [
                  // Outline "Filters" Chip with Settings/Sliders Icon
                  _buildOutlineChip(
                    key: const Key('filters_chip'),
                    icon: AppIcons.filter,
                    label: filterLabel,
                    isActive: _hasActiveFilters,
                    onTap: _showFilterModal,
                  ),
                  AppGaps.gapSm,

                  // Filled Yellow "Books Open" Chip
                  _buildFilledChip(
                    key: const Key('filter_chip_books_open'),
                    icon: AppIcons.book,
            label: 'Books Open',
            isActive: _filterBooksOpen,
            onTap: () => setState(() => _filterBooksOpen = !_filterBooksOpen),
          ),
          AppGaps.gapSm,

          // Filled Yellow "Favorited" Chip
          _buildFilledChip(
            key: const Key('filter_chip_favorited'),
            icon: _filterFavorited
                ? AppIcons.favoriteFilled
                : AppIcons.favorite,
            label: 'Favorited',
            isActive: _filterFavorited,
            onTap: () => setState(() => _filterFavorited = !_filterFavorited),
          ),
          AppGaps.gapSm,

          // Filled Yellow "Queer Artists" Chip
          _buildFilledChip(
            key: const Key('filter_chip_queer_artists'),
            label: 'Queer Artists',
            isActive: _filterQueerArtists,
            onTap: () => setState(() => _filterQueerArtists = !_filterQueerArtists),
          ),
          AppGaps.gapSm,

          // Filled Yellow "Female" Chip
          _buildFilledChip(
            key: const Key('filter_chip_female'),
            label: 'Female',
            isActive: _filterFemale,
            onTap: () => setState(() => _filterFemale = !_filterFemale),
          ),
          AppGaps.gapSm,

          // Filled Yellow "BIPOC" Chip
          _buildFilledChip(
            key: const Key('filter_chip_bipoc'),
            label: 'BIPOC',
            isActive: _filterBipoc,
            onTap: () => setState(() => _filterBipoc = !_filterBipoc),
          ),
          AppGaps.gapSm,

          // Filled Yellow "Silent Appt" Chip
          _buildFilledChip(
            key: const Key('filter_chip_silent_appointment'),
            label: 'Silent Appt',
            isActive: _filterSilentAppointment,
            onTap: () => setState(() => _filterSilentAppointment = !_filterSilentAppointment),
          ),
          AppGaps.gapSm,

          // Outline "Nearby" Chip
          _buildOutlineChip(
            key: const Key('filter_chip_nearby'),
            icon: AppIcons.location,
            label: 'Nearby',
            isActive: _filterNearby,
            onTap: _handleNearbyChipTap,
          ),
        ],
      ),
    ),
  ),
  ],
  ),
  );
  }

  /// Honest empty state rendered either when no live artists exist yet or when
  /// active filters yield 0 artist matches.
  Widget _buildEmptyState({
    required double bottomReserved,
    required bool hasAnyArtistsInDb,
  }) {
    final isFilterEmpty = _hasActiveFilters || hasAnyArtistsInDb;
    final isFavoritedOnlyEmpty =
        _filterFavorited && _activeFilterCount == 1 && _searchQuery.trim().isEmpty;

    return Center(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.spaceLg,
          48,
          AppSpacing.spaceLg,
          bottomReserved,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: const Color(0xFF1E2020),
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF383B3B)),
              ),
              child: Icon(
                isFavoritedOnlyEmpty
                    ? AppIcons.favorite
                    : (isFilterEmpty
                        ? AppIcons.searchOff
                        : AppIcons.sparkle),
                color: const Color(0xFFEEC200),
                size: 32,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              isFavoritedOnlyEmpty
                  ? 'No Favorited Artists Yet'
                  : (isFilterEmpty ? 'No Artists Found' : 'No Artists Available Yet'),
              style: GoogleFonts.plusJakartaSans(
                color: const Color(0xFFF9FAFA),
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              isFavoritedOnlyEmpty
                  ? 'Tap the heart on any artist card to save them to your favorites and filter them here.'
                  : (isFilterEmpty
                      ? 'No artists match your active filter criteria.\nTry clearing or adjusting your filters.'
                      : 'Onboarded artists will appear here automatically in real time as soon as their profiles go live.'),
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                color: const Color(0xFF919696),
                fontSize: 13,
                height: 1.4,
              ),
            ),
            if (isFilterEmpty) ...[
              const SizedBox(height: 20),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF262929),
                  foregroundColor: const Color(0xFFEEC200),
                  minimumSize: const Size(48, 48),
                  tapTargetSize: MaterialTapTargetSize.padded,
                  side: const BorderSide(color: Color(0xFFEEC200)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () {
                  setState(() {
                    _searchController.clear();
                    _searchQuery = '';
                    _filterBooksOpen = false;
                    _filterFavorited = false;
                    _filterQueerArtists = false;
                    _filterFemale = false;
                    _filterBipoc = false;
                    _filterSilentAppointment = false;
                    _filterNearby = false;
                    _selectedStyles.clear();
                    _maxDeposit = 200.0;
                    _maxPrice = 800.0;
                    _sortOption = ArtistSortOption.recommended;
                  });
                },
                child: Text(
                  'Reset Filters',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Solid matte dark sheet modal for advanced filtering
  void _showFilterModal() {
    bool tempBooksOpen = _filterBooksOpen;
    bool tempFavorited = _filterFavorited;
    bool tempQueerArtists = _filterQueerArtists;
    bool tempFemale = _filterFemale;
    bool tempBipoc = _filterBipoc;
    bool tempSilentAppointment = _filterSilentAppointment;
    bool tempNearby = _filterNearby;
    final Set<String> tempSelectedStyles = Set<String>.from(_selectedStyles);
    double tempMaxDeposit = _maxDeposit;
    double tempMaxPrice = _maxPrice;

    const availableStyles = [
      'Traditional',
      'Fine Line',
      'Blackwork',
      'Japanese',
      'Realism',
      'Neo-Traditional',
    ];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (modalContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final mediaQuery = MediaQuery.of(context);
            return ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: mediaQuery.size.height * 0.85,
              ),
              child: AdaptiveGlassContainer.bottomSheet(
                glassEnabled: false,
                androidSurfaceColor: const Color(0xFF1E2020),
                selectedBorderColor: const Color(0xFF383B3B),
                unselectedBorderColor: const Color(0xFF383B3B),
                selectedBorderWidth: 1.0,
                unselectedBorderWidth: 1.0,
                topRadius: AppRadius.radiusSheet,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.spaceLg,
                    AppSpacing.spaceMd,
                    AppSpacing.spaceLg,
                    AppSpacing.spaceLg,
                  ),
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Grab Handle
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFF5A5E5E),
                          borderRadius: BorderRadius.circular(AppRadius.dragHandle),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Title Header & Reset Button
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Filters',
                          style: GoogleFonts.plusJakartaSans(
                            color: const Color(0xFFF9FAFA),
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            tapTargetSize: MaterialTapTargetSize.padded,
                          ),
                          onPressed: () {
                            setModalState(() {
                              tempBooksOpen = false;
                              tempFavorited = false;
                              tempQueerArtists = false;
                              tempFemale = false;
                              tempBipoc = false;
                              tempSilentAppointment = false;
                              tempNearby = false;
                              tempSelectedStyles.clear();
                              tempMaxDeposit = 200.0;
                              tempMaxPrice = 800.0;
                            });
                          },
                          child: Text(
                            'Reset All',
                            style: GoogleFonts.plusJakartaSans(
                              color: const Color(0xFFEEC200),
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),

                    // Section 1: Tattoo Styles
                    Text(
                      'TATTOO STYLES',
                      style: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFF919696),
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 0,
                      children: availableStyles.map((style) {
                        final isSelected = tempSelectedStyles.contains(style);
                        return Semantics(
                          button: true,
                          selected: isSelected,
                          label: style,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                setModalState(() {
                                  if (isSelected) {
                                    tempSelectedStyles.remove(style);
                                  } else {
                                    tempSelectedStyles.add(style);
                                  }
                                });
                              },
                              child: Center(
                                widthFactor: 1.0,
                                heightFactor: 1.0,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? const Color(0xFFEEC200)
                                        : const Color(0xFF262929),
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.radiusFull,
                                    ),
                                    border: Border.all(
                                      color: isSelected
                                          ? const Color(0xFFEEC200)
                                          : const Color(0xFF383B3B),
                                      width: 1.0,
                                    ),
                                  ),
                                  child: Text(
                                    style,
                                    style: GoogleFonts.plusJakartaSans(
                                      color: isSelected
                                          ? const Color(0xFF121414)
                                          : const Color(0xFFF9FAFA),
                                      fontSize: 13,
                                      fontWeight: isSelected
                                          ? FontWeight.bold
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 22),

                    // Section 2: Availability & Identity
                    Text(
                      'AVAILABILITY & IDENTITY',
                      style: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFF919696),
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _buildModalSwitchTile(
                      icon: AppIcons.book,
                      title: 'Books Open Only',
                      subtitle: 'Artists currently accepting new bookings',
                      value: tempBooksOpen,
                      onChanged: (val) => setModalState(() => tempBooksOpen = val),
                    ),
                    const SizedBox(height: 8),
                    _buildModalSwitchTile(
                      icon: AppIcons.favoriteFilled,
                      title: 'Favorited Artists Only',
                      subtitle: 'Show only artists you have favorited',
                      value: tempFavorited,
                      onChanged: (val) => setModalState(() => tempFavorited = val),
                    ),
                    const SizedBox(height: 8),
                    _buildModalSwitchTile(
                      title: 'Queer & LGBTQ+ Artists',
                      subtitle: 'Highlight LGBTQ+ community artists',
                      value: tempQueerArtists,
                      onChanged: (val) => setModalState(() => tempQueerArtists = val),
                    ),
                    const SizedBox(height: 8),
                    _buildModalSwitchTile(
                      title: 'Female Artists',
                      subtitle: 'Highlight female and women-owned artists',
                      value: tempFemale,
                      onChanged: (val) => setModalState(() => tempFemale = val),
                    ),
                    const SizedBox(height: 8),
                    _buildModalSwitchTile(
                      title: 'BIPOC Artists',
                      subtitle: 'Black, Indigenous, & People of Color artists',
                      value: tempBipoc,
                      onChanged: (val) => setModalState(() => tempBipoc = val),
                    ),
                    const SizedBox(height: 8),
                    _buildModalSwitchTile(
                      title: 'Silent Appointments',
                      subtitle: 'Artists offering quiet, low-interaction sessions',
                      value: tempSilentAppointment,
                      onChanged: (val) => setModalState(() => tempSilentAppointment = val),
                    ),
                    const SizedBox(height: 8),
                    _buildModalSwitchTile(
                      icon: AppIcons.location,
                      title: 'Nearby (Local Artists)',
                      subtitle: 'Artists located near you',
                      value: tempNearby,
                      onChanged: (val) => setModalState(() => tempNearby = val),
                    ),
                    const SizedBox(height: 22),

                    // Section 3: Pricing & Deposits
                    Text(
                      'PRICING & DEPOSIT',
                      style: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFF919696),
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Max Deposit',
                          style: GoogleFonts.plusJakartaSans(
                            color: const Color(0xFFF9FAFA),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          tempMaxDeposit >= 200 ? 'Any' : '\$${tempMaxDeposit.round()}',
                          style: GoogleFonts.plusJakartaSans(
                            color: const Color(0xFFF9FAFA),
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: const Color(0xFFEEC200),
                        inactiveTrackColor: const Color(0xFF383B3B),
                        thumbColor: const Color(0xFFEEC200),
                        overlayColor: const Color(0xFFEEC200).withAlpha(40),
                        trackHeight: 3.0,
                      ),
                      child: Slider(
                        value: tempMaxDeposit,
                        min: 50.0,
                        max: 200.0,
                        divisions: 15,
                        semanticFormatterCallback: (val) =>
                            val >= 200 ? 'Any deposit' : '\$${val.round()} max deposit',
                        onChanged: (val) => setModalState(() => tempMaxDeposit = val),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Max Piece Price',
                          style: GoogleFonts.plusJakartaSans(
                            color: const Color(0xFFF9FAFA),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          tempMaxPrice >= 800 ? 'Any' : '\$${tempMaxPrice.round()}',
                          style: GoogleFonts.plusJakartaSans(
                            color: const Color(0xFFF9FAFA),
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: const Color(0xFFEEC200),
                        inactiveTrackColor: const Color(0xFF383B3B),
                        thumbColor: const Color(0xFFEEC200),
                        overlayColor: const Color(0xFFEEC200).withAlpha(40),
                        trackHeight: 3.0,
                      ),
                      child: Slider(
                        value: tempMaxPrice,
                        min: 100.0,
                        max: 800.0,
                        divisions: 14,
                        semanticFormatterCallback: (val) =>
                            val >= 800 ? 'Any price' : '\$${val.round()} max piece price',
                        onChanged: (val) => setModalState(() => tempMaxPrice = val),
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Apply Button
                    AppButtons.primaryCTA(
                      text: 'Apply Filters',
                      backgroundColor: const Color(0xFFEEC200),
                      foregroundColor: const Color(0xFF121414),
                      onPressed: () {
                        setState(() {
                          _filterBooksOpen = tempBooksOpen;
                          _filterFavorited = tempFavorited;
                          _filterQueerArtists = tempQueerArtists;
                          _filterFemale = tempFemale;
                          _filterBipoc = tempBipoc;
                          _filterSilentAppointment = tempSilentAppointment;
                          _filterNearby = tempNearby;
                          _selectedStyles.clear();
                          _selectedStyles.addAll(tempSelectedStyles);
                          _maxDeposit = tempMaxDeposit;
                          _maxPrice = tempMaxPrice;
                        });
                        Navigator.pop(modalContext);
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
      },
    );
  }

  /// Solid matte dark sheet modal for selecting sort order
  void _showSortModal() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (modalContext) {
        return AdaptiveGlassContainer.bottomSheet(
          glassEnabled: false,
          androidSurfaceColor: const Color(0xFF1E2020),
          selectedBorderColor: const Color(0xFF383B3B),
          unselectedBorderColor: const Color(0xFF383B3B),
          selectedBorderWidth: 1.0,
          unselectedBorderWidth: 1.0,
          topRadius: AppRadius.radiusSheet,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.spaceLg,
              AppSpacing.spaceMd,
              AppSpacing.spaceLg,
              AppSpacing.spaceLg,
            ),
            child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
              // Grab Handle
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFF5A5E5E),
                    borderRadius: BorderRadius.circular(AppRadius.dragHandle),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Title Header & Reset Button
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Sort Artists',
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFFF9FAFA),
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (_sortOption != ArtistSortOption.recommended)
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        tapTargetSize: MaterialTapTargetSize.padded,
                      ),
                      onPressed: () {
                        setState(() {
                          _userManuallySelectedSort = true;
                          _sortOption = ArtistSortOption.recommended;
                        });
                        Navigator.pop(modalContext);
                      },
                      child: Text(
                        'Reset',
                        style: GoogleFonts.plusJakartaSans(
                          color: const Color(0xFFEEC200),
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),

              ...ArtistSortOption.values.map((option) {
                final isSelected = _sortOption == option;
                IconData icon;
                switch (option) {
                  case ArtistSortOption.recommended:
                    icon = AppIcons.sparkleFilled;
                    break;
                  case ArtistSortOption.distance:
                    icon = AppIcons.nearMe;
                    break;
                  case ArtistSortOption.rating:
                    icon = AppIcons.starFilled;
                    break;
                  case ArtistSortOption.deposit:
                    icon = AppIcons.attachMoney;
                    break;
                }

                return Padding(
                  padding: const EdgeInsets.only(bottom: 8.0),
                  child: Semantics(
                    button: true,
                    selected: isSelected,
                    label: option.label,
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: Key('sort_option_${option.name}'),
                        onTap: () {
                          setState(() {
                            _userManuallySelectedSort = true;
                            _sortOption = option;
                          });
                          Navigator.pop(modalContext);
                        },
                        borderRadius: BorderRadius.circular(AppRadius.radiusMd),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 48),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        decoration: BoxDecoration(
                          color: isSelected ? const Color(0xFF262312) : const Color(0xFF262929),
                          borderRadius: BorderRadius.circular(AppRadius.radiusMd),
                          border: Border.all(
                            color: isSelected ? const Color(0xFFEEC200) : const Color(0xFF383B3B),
                            width: isSelected ? 1.5 : 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              icon,
                              size: 20,
                              color: isSelected ? const Color(0xFFEEC200) : const Color(0xFF919696),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                option.label,
                                style: GoogleFonts.plusJakartaSans(
                                  color: isSelected ? const Color(0xFFEEC200) : const Color(0xFFF9FAFA),
                                  fontSize: 14,
                                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                ),
                              ),
                            ),
                            if (isSelected)
                              const Icon(
                                AppIcons.checkCircleFilled,
                                color: Color(0xFFEEC200),
                                size: 20,
                              )
                            else
                              Container(
                                width: 20,
                                height: 20,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(color: const Color(0xFF5A5E5E), width: 1.5),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  },
    );
  }

  static Widget _buildModalSwitchTile({
    IconData? icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return MergeSemantics(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => onChanged(!value),
          borderRadius: BorderRadius.circular(AppRadius.radiusMd),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF262929),
              borderRadius: BorderRadius.circular(AppRadius.radiusMd),
              border: Border.all(
                color: value ? const Color(0xFFEEC200).withAlpha(120) : const Color(0xFF383B3B),
                width: 1.0,
              ),
            ),
            child: Row(
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: 20,
                    color: value ? const Color(0xFFEEC200) : const Color(0xFF919696),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: GoogleFonts.plusJakartaSans(
                          color: const Color(0xFFF9FAFA),
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: GoogleFonts.plusJakartaSans(
                          color: const Color(0xFF919696),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                FlashSwitch(
                  value: value,
                  onChanged: onChanged,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Outline Filter Chip
  Widget _buildOutlineChip({
    Key? key,
    required IconData icon,
    required String label,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      selected: isActive,
      label: label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Center(
            widthFactor: 1.0,
            heightFactor: 1.0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: isActive ? const Color(0xFF262929) : const Color(0xFF1E2020),
                borderRadius: BorderRadius.circular(AppRadius.radiusFull),
                border: Border.all(
                  color: isActive ? const Color(0xFFEEC200) : const Color(0xFF383B3B),
                  width: 1.5,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: isActive ? const Color(0xFFEEC200) : const Color(0xFFF9FAFA),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: GoogleFonts.plusJakartaSans(
                      color: isActive ? const Color(0xFFEEC200) : const Color(0xFFF9FAFA),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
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

  /// Filled Yellow Filter Chip
  Widget _buildFilledChip({
    Key? key,
    IconData? icon,
    required String label,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      selected: isActive,
      label: label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Center(
            widthFactor: 1.0,
            heightFactor: 1.0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: isActive ? const Color(0xFFEEC200) : const Color(0xFF1E2020),
                borderRadius: BorderRadius.circular(AppRadius.radiusFull),
                border: Border.all(
                  color: isActive ? const Color(0xFFEEC200) : const Color(0xFF383B3B),
                  width: 1.5,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(
                      icon,
                      size: 16,
                      color: isActive ? const Color(0xFF121414) : const Color(0xFFF9FAFA),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    label,
                    style: GoogleFonts.plusJakartaSans(
                      color: isActive ? const Color(0xFF121414) : const Color(0xFFF9FAFA),
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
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

/// Custom snapping scroll physics that ensures each artist card snaps cleanly
/// into the exact viewport position as the first card with snappy, responsive mechanics.
class SnappingScrollPhysics extends ScrollPhysics {
  final double itemHeight;

  const SnappingScrollPhysics({
    required this.itemHeight,
    super.parent,
  });

  @override
  SnappingScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return SnappingScrollPhysics(
      itemHeight: itemHeight,
      parent: buildParent(ancestor),
    );
  }

  /// Organic spring configuration with a cushioned, subtle rebound:
  /// relaxed stiffness (200.0) and lower damping ratio (0.65) for a natural, organic snap.
  @override
  SpringDescription get spring => SpringDescription.withDampingRatio(
        mass: 0.5,
        stiffness: 200.0,
        ratio: 0.65,
      );

  double _getTargetPixels(ScrollMetrics position, Tolerance tolerance, double velocity) {
    double page = position.pixels / itemHeight;
    if (velocity < -tolerance.velocity) {
      page -= 0.5;
    } else if (velocity > tolerance.velocity) {
      page += 0.5;
    } else {
      // Snappier drag release threshold: if the user dragged >= 35% of the card,
      // commit to snapping into the next card instead of requiring a 50% pull.
      final double progress = page - page.floor();
      if (progress >= 0.35 && progress < 0.5) {
        page += (0.5 - progress);
      } else if (progress > 0.5 && progress <= 0.65) {
        page -= (progress - 0.5);
      }
    }
    return (page.roundToDouble() * itemHeight).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
  }

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    // If out of range, allow the parent/BouncingScrollPhysics to handle overscroll
    if ((velocity <= 0.0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0.0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final Tolerance tolerance = toleranceFor(position);
    final double target = _getTargetPixels(position, tolerance, velocity);
    if (target != position.pixels) {
      return ScrollSpringSimulation(
        spring,
        position.pixels,
        target,
        velocity.clamp(-1200.0, 1200.0),
        tolerance: tolerance,
      );
    }
    return null;
  }

  @override
  bool get allowImplicitScrolling => false;
}
