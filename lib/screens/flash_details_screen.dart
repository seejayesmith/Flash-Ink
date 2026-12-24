import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../core/mock/mock_data_config.dart';
import '../models/artist.dart';
import '../providers/app_providers.dart';
import '../services/auth_service.dart';
import '../services/notification_service.dart';
import '../theme/app_buttons.dart';
import '../theme/app_spacing.dart';
import '../widgets/flash_image.dart';
import '../widgets/flash_snack_bar.dart';
import '../widgets/flash_status_badge.dart';
import '../widgets/guest_auth_prompt_bottom_sheet.dart';
import 'booking/flash_booking_screen.dart';
import 'package:flash_ink/theme/app_icons.dart';

class FlashDetailsScreen extends StatelessWidget {
  final FlashArtwork flash;
  final Artist? artist;
  final bool isVipEarlyAccess;
  final AuthService? authService;

  const FlashDetailsScreen({
    super.key,
    required this.flash,
    this.artist,
    this.isVipEarlyAccess = false,
    this.authService,
  });

  @override
  Widget build(BuildContext context) {
    final content = _FlashDetailsContent(
      flash: flash,
      artist: artist,
      isVipEarlyAccess: isVipEarlyAccess,
      authService: authService,
    );
    final hasScope =
        context.findAncestorWidgetOfExactType<ProviderScope>() != null ||
            context
                    .findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
                null;
    return hasScope ? content : ProviderScope(child: content);
  }
}

class _FlashDetailsContent extends ConsumerStatefulWidget {
  final FlashArtwork flash;
  final Artist? artist;
  final bool isVipEarlyAccess;
  final AuthService? authService;

  const _FlashDetailsContent({
    required this.flash,
    this.artist,
    this.isVipEarlyAccess = false,
    this.authService,
  });

  @override
  ConsumerState<_FlashDetailsContent> createState() =>
      _FlashDetailsContentState();
}

class _FlashDetailsContentState extends ConsumerState<_FlashDetailsContent> {
  bool _isClaimed = false;
  bool _isUpdatingBooksAlert = false;

  @override
  void initState() {
    super.initState();
    _isClaimed = widget.flash.isClaimed;
  }

  void _claimFlash() async {
    FlashSnackBar.showSuccess(
      context,
      'Reserved "${widget.flash.title}"! Deposit \$${widget.flash.deposit} confirmed.',
      duration: const Duration(seconds: 4),
    );

    final booked = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => FlashBookingScreen(
          flash: widget.flash,
          artist: widget.artist,
        ),
      ),
    );

    if (booked == true && mounted) {
      if (Navigator.canPop(context)) {
        Navigator.pop(context, true);
        return;
      }

      setState(() {
        _isClaimed = true;
      });

      FlashSnackBar.showSuccess(
        context,
        'Reserved "${widget.flash.title}"! Deposit \$${widget.flash.deposit} confirmed.',
        duration: const Duration(seconds: 4),
      );
    }
  }


  Artist? _resolveEffectiveArtist() {
    final artistId = (widget.artist?.id.trim().isNotEmpty == true)
        ? widget.artist!.id.trim()
        : widget.flash.artistId.trim();
    if (artistId.isEmpty) return widget.artist;
    if (MockDataConfig.isEnabled && widget.artist != null) {
      return widget.artist;
    }
    final liveArtistAsync =
        ref.watch(artistDetailWithDistanceProvider(artistId));
    return liveArtistAsync.maybeWhen(
      data: (live) => live ?? widget.artist,
      orElse: () => widget.artist,
    );
  }

  String _resolveArtistId(Artist? artist) {
    final fromArtist = artist?.id.trim() ?? '';
    if (fromArtist.isNotEmpty) return fromArtist;
    return widget.flash.artistId.trim();
  }

  String _resolveArtistName(Artist? artist) {
    final fromArtist = artist?.name.trim() ?? '';
    if (fromArtist.isNotEmpty) return fromArtist;
    final fromFlash = widget.flash.artistName?.trim() ?? '';
    if (fromFlash.isNotEmpty) return fromFlash;
    return 'this artist';
  }

  Future<void> _toggleBooksOpenNotification(Artist? artist) async {
    if (_isUpdatingBooksAlert) return;

    final firestore = ref.read(firebaseFirestoreProvider);
    final authenticated = await GuestAuthPromptBottomSheet.ensureAuthenticated(
      context,
      actionType: AuthActionPromptType.waitlist,
      authService: widget.authService,
      firestore: firestore,
    );
    if (!authenticated || !mounted) return;

    final artistId = _resolveArtistId(artist);
    if (artistId.isEmpty) return;

    final artistName = _resolveArtistName(artist);
    final currentlySubscribed =
        ref.read(savedArtistIdsProvider).contains(artistId);
    final nextSubscribed = !currentlySubscribed;

    setState(() => _isUpdatingBooksAlert = true);
    try {
      await ref
          .read(savedArtistIdsProvider.notifier)
          .setSaved(artistId, isSaved: nextSubscribed);

      if (nextSubscribed) {
        final uid = ref.read(activeUidProvider) ??
            widget.authService?.currentUser?.uid ??
            AuthService.devMockUser?.uid;
        if (uid != null && uid.isNotEmpty) {
          await NotificationService.updatePreference(
            uid,
            key: 'booksOpenAlerts',
            value: true,
            firestore: firestore,
          );
        }
      }

      if (!mounted) return;
      if (nextSubscribed) {
        FlashSnackBar.showSuccess(
          context,
          "We'll notify you as soon as $artistName opens their books.",
        );
      } else {
        FlashSnackBar.showInfo(
          context,
          'Books open alerts turned off for $artistName.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isUpdatingBooksAlert = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final flash = widget.flash;
    final artist = _resolveEffectiveArtist();
    final isFavorited = ref.watch(savedFlashIdsProvider).contains(flash.id);

    return Scaffold(
      backgroundColor: const Color(0xFF121414),
      appBar: AppBar(
        backgroundColor: const Color(0xFF121414),
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
        ),
        leading: IconButton(
          tooltip: 'Back',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: const Icon(AppIcons.arrowBack, color: Color(0xFFF9FAFA)),
          onPressed: () => Navigator.pop(context, _isClaimed),
        ),
        title: Text(
          'Flash Artwork',
          style: GoogleFonts.plusJakartaSans(
            color: const Color(0xFFF9FAFA),
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        centerTitle: true,
        actions: [
          IconButton(
            key: const Key('flash_details_favorite_button'),
            tooltip: isFavorited ? 'Remove from saved' : 'Save flash artwork',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: Icon(
              isFavorited ? AppIcons.favoriteFilled : AppIcons.favorite,
              color: isFavorited ? const Color(0xFFEF4444) : const Color(0xFFF9FAFA),
            ),
            onPressed: () async {
              final authenticated = await GuestAuthPromptBottomSheet.ensureAuthenticated(
                context,
                actionType: AuthActionPromptType.favoriteArtwork,
              );
              if (!authenticated || !mounted) return;

              final nowSaved = await ref
                  .read(savedFlashIdsProvider.notifier)
                  .toggle(flash.id);
              if (!context.mounted) return;
              FlashSnackBar.showInfo(
                context,
                nowSaved
                    ? 'Saved "${flash.title}" to Saved'
                    : 'Removed "${flash.title}" from Saved',
                duration: const Duration(seconds: 1),
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(AppSpacing.screenGutter, 12, AppSpacing.screenGutter, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
                    // Artwork Hero Image
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF1B1E1E),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFF2E3333)),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withAlpha(120),
                            blurRadius: 12,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: AspectRatio(
                          aspectRatio: 0.95,
                          child: FlashImage(
                            urlOrPath: flash.imageUrl,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Title and Price Row
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            flash.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              color: const Color(0xFFF9FAFA),
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              height: 1.2,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.spaceXl),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '\$${flash.fullPrice}',
                              style: GoogleFonts.plusJakartaSans(
                                color: const Color(0xFFEEC200),
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                                height: 1.1,
                              ),
                            ),
                            if (FlashStatusBadge.shouldShow(
                              isClaimed: _isClaimed,
                              isExclusive: widget.flash.isExclusive,
                            )) ...[
                              const SizedBox(height: 6),
                              FlashStatusBadge(
                                isClaimed: _isClaimed,
                                isExclusive: widget.flash.isExclusive,
                                compact: true,
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Specs Container
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1B1E1E),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFF2E3333)),
                      ),
                      child: Row(
                        children: [
                          Expanded(child: _buildSpecItem('PLACEMENT', flash.location)),
                          Container(width: 1, height: 32, color: const Color(0xFF333737)),
                          Expanded(child: _buildSpecItem('SIZE', flash.size)),
                          Container(width: 1, height: 32, color: const Color(0xFF333737)),
                          Expanded(child: _buildSpecItem('DEPOSIT', '\$${flash.deposit}', valueColor: const Color(0xFFEEC200))),
                          Container(width: 1, height: 32, color: const Color(0xFF333737)),
                          Expanded(child: _buildSpecItem('EST. TIME', flash.estimatedTime)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Artist Info Tile
                    if (artist != null) ...[
                      Semantics(
                        button: true,
                        label: 'View artist ${artist.name}',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => Navigator.pop(context),
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 48),
                            padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1B1E1E),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFF2E3333)),
                          ),
                          child: Row(
                            children: [
                              ClipOval(
                                child: SizedBox(
                                  width: 40,
                                  height: 40,
                                  child: artist.avatarUrl.startsWith('http')
                                      ? Image.network(
                                          artist.avatarUrl,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) => Container(
                                            color: const Color(0xFF262929),
                                            child: const Icon(AppIcons.personFilled, color: Color(0xFFEEC200), size: 20),
                                          ),
                                        )
                                      : Image.asset(
                                          artist.avatarUrl,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) => Container(
                                            color: const Color(0xFF262929),
                                            child: const Icon(AppIcons.personFilled, color: Color(0xFFEEC200), size: 20),
                                          ),
                                        ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Designed by ${artist.name}',
                                      style: GoogleFonts.plusJakartaSans(
                                        color: const Color(0xFFF9FAFA),
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${artist.location} • ${artist.studioType}',
                                      style: GoogleFonts.plusJakartaSans(
                                        color: const Color(0xFF919696),
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const Icon(
                                AppIcons.chevronRight,
                                color: Color(0xFF919696),
                              ),
                            ],
                          ),
                        ),
                      ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    const SizedBox(height: AppSpacing.spaceLg),
                    _buildInlineCTA(flash, artist),
                  ],
                ),
              ),
            ),
          );
        }

  bool _isOwnFlashListing(FlashArtwork flash, Artist? artist) {
    String? currentUid =
        widget.authService?.currentUser?.uid ?? AuthService.devMockUser?.uid;
    if (currentUid == null || currentUid.isEmpty) {
      try {
        currentUid = FirebaseAuth.instance.currentUser?.uid;
      } catch (_) {}
    }
    if (currentUid == null || currentUid.isEmpty) return false;
    final artistId = _resolveArtistId(artist);
    return artistId.isNotEmpty && artistId == currentUid;
  }

  Widget _buildInlineCTA(FlashArtwork flash, Artist? artist) {
    final bool isOwnListing = _isOwnFlashListing(flash, artist);
    final bool isBooksClosed =
        artist != null && !artist.isBooksOpen && !widget.isVipEarlyAccess;
    final String artistId = _resolveArtistId(artist);
    final String artistName = _resolveArtistName(artist);

    if (!isOwnListing && !_isClaimed && isBooksClosed) {
      final bool isSubscribed = artistId.isNotEmpty &&
          ref.watch(savedArtistIdsProvider).contains(artistId);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isSubscribed)
            AppButtons.secondaryCTA(
              key: const Key('flash_details_notify_books_open_button'),
              onPressed: () => _toggleBooksOpenNotification(artist),
              text: 'Notifying When Books Open',
              icon: AppIcons.notificationsActive,
              isLoading: _isUpdatingBooksAlert,
              borderColor: const Color(0xFFEEC200),
              foregroundColor: const Color(0xFFEEC200),
              backgroundColor: const Color(0xFF262214),
            )
          else
            AppButtons.primaryCTA(
              key: const Key('flash_details_notify_books_open_button'),
              onPressed: () => _toggleBooksOpenNotification(artist),
              text: 'Notify Me When Books Are Open',
              icon: AppIcons.notifications,
              isLoading: _isUpdatingBooksAlert,
              backgroundColor: const Color(0xFFEEC200),
              foregroundColor: const Color(0xFF121414),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  AppIcons.info,
                  color: Color(0xFF919696),
                  size: 14,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    isSubscribed
                        ? "You'll get a push alert as soon as $artistName opens their books"
                        : "$artistName's books are currently closed • Get alerted when bookings open",
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFF919696),
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    final bool isDisabled = _isClaimed || isOwnListing;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppButtons.primaryCTA(
          onPressed: isDisabled ? null : _claimFlash,
          text: isOwnListing
              ? 'Your Flash Listing'
              : (_isClaimed ? 'Piece Already Claimed' : 'Claim & Book Flash'),
          backgroundColor: const Color(0xFFEEC200),
          foregroundColor: const Color(0xFF121414),
          disabledBackgroundColor: const Color(0xFF2E3333),
          disabledForegroundColor: const Color(0xFF6B7272),
        ),
        if (!isDisabled) ...[
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  AppIcons.info,
                  color: Color(0xFF919696),
                  size: 14,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    flash.status != FlashStatus.repeatable
                        ? '\$${flash.deposit} deposit reserves this exclusive piece • Applied to final balance'
                        : '\$${flash.deposit} deposit goes towards final balance',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFF919696),
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSpecItem(String label, String value, {Color valueColor = const Color(0xFFF9FAFA)}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              color: const Color(0xFF919696),
              fontSize: 9,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              color: valueColor,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}
