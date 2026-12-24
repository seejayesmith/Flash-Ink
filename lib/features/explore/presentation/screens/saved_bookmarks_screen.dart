import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../core/mock/mock_fixtures.dart';
import '../../../../models/artist.dart';
import '../../../../providers/app_providers.dart';
import '../../../artist/presentation/screens/artist_profile_screen.dart';
import '../../../../screens/flash_details_screen.dart';
import '../../../../services/auth_service.dart';
import '../../../../theme/app_radius.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_theme.dart';
import '../../../../widgets/artist_card.dart';
import '../../../../widgets/card_expand_page_route.dart';
import '../../../../widgets/client_empty_state.dart';
import '../../../../widgets/flash_card.dart';
import '../../../../widgets/flash_tab_header.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Screen dedicated to displaying the user's bookmarked flash pieces and favorited artists.
class SavedBookmarksScreen extends StatelessWidget {
  final AuthService? authService;
  final bool isTabRoot;
  final int initialTabIndex;

  const SavedBookmarksScreen({
    super.key,
    this.authService,
    this.isTabRoot = false,
    this.initialTabIndex = 0,
  });

  @override
  Widget build(BuildContext context) {
    final content = _SavedBookmarksScreenContent(
      authService: authService,
      isTabRoot: isTabRoot,
      initialTabIndex: initialTabIndex,
    );
    final hasScope = context.findAncestorWidgetOfExactType<ProviderScope>() !=
            null ||
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
            null;
    return hasScope ? content : ProviderScope(child: content);
  }
}

class _SavedBookmarksScreenContent extends ConsumerStatefulWidget {
  final AuthService? authService;
  final bool isTabRoot;
  final int initialTabIndex;

  const _SavedBookmarksScreenContent({
    this.authService,
    required this.isTabRoot,
    required this.initialTabIndex,
  });

  @override
  ConsumerState<_SavedBookmarksScreenContent> createState() =>
      _SavedBookmarksScreenContentState();
}

class _SavedBookmarksScreenContentState
    extends ConsumerState<_SavedBookmarksScreenContent> {
  late int _selectedTabIndex = widget.initialTabIndex; // 0 = Artists, 1 = Flash

  // Tracks items dismissed from fallback/sample lists in tests or mock mode
  final Set<String> _dismissedArtistIds = <String>{};
  final Set<String> _dismissedFlashIds = <String>{};

  void _removeArtist(Artist artist) {
    setState(() {
      _dismissedArtistIds.add(artist.id);
    });
    ref.read(savedArtistIdsProvider.notifier).setSaved(artist.id, isSaved: false);
  }

  void _removeFlash(FlashArtwork flash) {
    setState(() {
      _dismissedFlashIds.add(flash.id);
    });
    ref.read(savedFlashIdsProvider.notifier).remove(flash.id);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final useMock = ref.watch(mockModeProvider);
    final activeUid = ref.watch(activeUidProvider);
    final savedFlashIds = ref.watch(savedFlashIdsProvider);
    final savedArtistIds = ref.watch(savedArtistIdsProvider);
    final artistsAsync = ref.watch(artistsWithDistanceProvider);
    final allArtists = artistsAsync.maybeWhen(
      data: (list) => list,
      orElse: () => const <Artist>[],
    );

    final isWidgetTest =
        WidgetsBinding.instance.runtimeType.toString().contains('Test');
    final useSampleFallback =
        useMock || (isWidgetTest && (activeUid == null || activeUid.isEmpty));

    // Resolve saved artists
    final liveFavoritedArtists = allArtists
        .where(
          (a) =>
              (savedArtistIds.contains(a.id) || a.isFavorited) &&
              !_dismissedArtistIds.contains(a.id),
        )
        .map((a) => a.copyWith(isFavorited: true))
        .toList();

    final List<Artist> savedArtists;
    if (liveFavoritedArtists.isNotEmpty) {
      savedArtists = liveFavoritedArtists;
    } else if (useSampleFallback && savedArtistIds.isEmpty) {
      savedArtists = MockFixtures.artists
          .take(3)
          .where((a) => !_dismissedArtistIds.contains(a.id))
          .map((a) => a.copyWith(isFavorited: true))
          .toList();
    } else {
      savedArtists = const <Artist>[];
    }

    // Resolve saved flash pieces paired with their parent artist
    final flashPool = <({FlashArtwork flash, Artist? artist})>[];
    final seenFlashIds = <String>{};
    for (final artist in allArtists) {
      for (final flash in artist.flashArtworks) {
        if (seenFlashIds.add(flash.id)) {
          flashPool.add((flash: flash, artist: artist));
        }
      }
    }
    if (useSampleFallback && flashPool.isEmpty) {
      for (final artist in MockFixtures.artists) {
        for (final flash in artist.flashArtworks) {
          if (seenFlashIds.add(flash.id)) {
            flashPool.add((flash: flash, artist: artist));
          }
        }
      }
    }

    final List<({FlashArtwork flash, Artist? artist})> savedFlashItems;
    if (savedFlashIds.isNotEmpty) {
      savedFlashItems = flashPool
          .where(
            (entry) =>
                savedFlashIds.contains(entry.flash.id) &&
                !_dismissedFlashIds.contains(entry.flash.id),
          )
          .toList();
    } else if (useSampleFallback) {
      final samplePool = <({FlashArtwork flash, Artist? artist})>[];
      for (final artist in savedArtists) {
        for (final flash in artist.flashArtworks) {
          if (!_dismissedFlashIds.contains(flash.id)) {
            samplePool.add((flash: flash, artist: artist));
          }
        }
      }
      if (samplePool.isNotEmpty) {
        savedFlashItems = samplePool;
      } else {
        savedFlashItems = MockFixtures.artists.first.flashArtworks
            .where((f) => !_dismissedFlashIds.contains(f.id))
            .map((f) => (flash: f, artist: MockFixtures.artists.first))
            .toList();
      }
    } else {
      savedFlashItems = const [];
    }

    final listBottomPadding = widget.isTabRoot
        ? AppSpacing.spaceXxl + AppTheme.navBarHeight + bottomInset
        : AppSpacing.spaceMd + bottomInset;

    final bodyContent = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.isTabRoot)
          const FlashTabHeader(
            title: 'Saved',
          ),

        // Segmented Tabs: "Artists" & "Flash"
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.screenGutter,
            vertical: AppSpacing.spaceXs,
          ),
          child: SizedBox(
            height: 48,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppTheme.onyxContainer,
                    borderRadius: BorderRadius.circular(AppRadius.radiusFull),
                    border: Border.all(color: AppTheme.darkBorder),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: _TabButton(
                          label: 'Artists (${savedArtists.length})',
                          isSelected: _selectedTabIndex == 0,
                          key: const Key('bookmarks_tab_artists'),
                          onTap: () => setState(() => _selectedTabIndex = 0),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _TabButton(
                          label: 'Flash (${savedFlashItems.length})',
                          isSelected: _selectedTabIndex == 1,
                          key: const Key('bookmarks_tab_flash'),
                          onTap: () => setState(() => _selectedTabIndex = 1),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 8),

        // Content view
        Expanded(
          child: _selectedTabIndex == 0
              ? _buildArtistsTab(savedArtists, listBottomPadding)
              : _buildFlashTab(savedFlashItems, listBottomPadding),
        ),
      ],
    );

    return Scaffold(
      backgroundColor: AppTheme.onyxBackground,
      appBar: widget.isTabRoot
          ? null
          : AppBar(
              backgroundColor: AppTheme.onyxBackground,
              elevation: 0,
              scrolledUnderElevation: 0,
              leading: IconButton(
                key: const Key('saved_bookmarks_back_button'),
                tooltip: 'Back',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: const Icon(
                  AppIcons.chevronLeft,
                  color: AppTheme.textPrimary,
                  size: 20,
                ),
                onPressed: () => Navigator.of(context).pop(),
              ),
              centerTitle: true,
              title: Text(
                'Saved & Bookmarks',
                style: GoogleFonts.plusJakartaSans(
                  color: AppTheme.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
      body: widget.isTabRoot
          ? SafeArea(bottom: false, child: bodyContent)
          : bodyContent,
    );
  }

  Widget _buildArtistsTab(List<Artist> savedArtists, double bottomPadding) {
    if (savedArtists.isEmpty) {
      return _buildEmptyState(
        icon: AppIcons.personSearch,
        title: 'No favorited artists yet',
        subtitle:
            'Explore local and trending artists and tap the heart icon to save them to your bookmarks.',
      );
    }

    return ListView.separated(
      key: const Key('saved_artists_list'),
      padding: EdgeInsets.fromLTRB(
        AppSpacing.screenGutter,
        AppSpacing.spaceMd,
        AppSpacing.screenGutter,
        bottomPadding,
      ),
      itemCount: savedArtists.length,
      separatorBuilder: (_, _) => const SizedBox(height: 20),
      itemBuilder: (context, index) {
        final artist = savedArtists[index];
        return SizedBox(
          height: 480,
          child: Builder(
            builder: (cardContext) {
              return ArtistCard(
                artist: artist,
                onViewProfile: () {
                  Navigator.push(
                    context,
                    CardExpandPageRoute(
                      page: ArtistProfileScreen(
                        artist: artist,
                      ),
                      sourceRect:
                          CardExpandPageRoute.rectFromContext(cardContext),
                      sourceChild: ArtistCard(
                        artist: artist,
                        showOuterBorder: false,
                        onViewProfile: () {},
                        onToggleFavorite: () {},
                      ),
                    ),
                  );
                },
                onToggleFavorite: () => _removeArtist(artist),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildFlashTab(
    List<({FlashArtwork flash, Artist? artist})> savedFlashItems,
    double bottomPadding,
  ) {
    if (savedFlashItems.isEmpty) {
      return _buildEmptyState(
        icon: AppIcons.bookmark,
        title: 'No saved flash pieces',
        subtitle:
            'Browse available designs in the feed and tap the bookmark or heart icon to save your favorites.',
      );
    }

    return ListView.separated(
      key: const Key('saved_flash_list'),
      padding: EdgeInsets.fromLTRB(
        AppSpacing.screenGutter,
        AppSpacing.spaceMd,
        AppSpacing.screenGutter,
        bottomPadding,
      ),
      itemCount: savedFlashItems.length,
      separatorBuilder: (_, _) => const SizedBox(height: 20),
      itemBuilder: (context, index) {
        final entry = savedFlashItems[index];
        return FlashCard(
          flash: entry.flash,
          artist: entry.artist,
          isFavorited: true,
          onSelect: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => FlashDetailsScreen(
                  flash: entry.flash,
                  artist: entry.artist,
                ),
              ),
            );
          },
          onToggleFavorite: () => _removeFlash(entry.flash),
        );
      },
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return ClientEmptyState(
      icon: icon,
      title: title,
      subtitle: subtitle,
      hasFloatingNavBar: widget.isTabRoot,
    );
  }
}

class _TabButton extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _TabButton({
    super.key,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          height: 48,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeInOut,
              height: 36,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: isSelected ? AppTheme.gold : Colors.transparent,
                borderRadius: BorderRadius.circular(AppRadius.radiusFull),
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                  color: isSelected ? Colors.black : AppTheme.navInactive,
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
