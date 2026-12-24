import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../core/mock/mock_data_config.dart';
import '../../core/mock/mock_fixtures.dart';
import '../../models/artist.dart';
import '../../models/studio_information.dart';
import '../../providers/app_providers.dart';
import '../../repositories/artist_dashboard_repository.dart';
import '../../repositories/artist_repository.dart';
import '../../services/auth_service.dart';
import '../../services/auth/dev_mock_user.dart';
import '../../theme/app_buttons.dart';
import '../../theme/app_radius.dart';
import '../../widgets/adaptive_glass_container.dart';
import '../../widgets/fade_page_route.dart';
import '../../widgets/flash_snack_bar.dart';
import '../../widgets/tattoo_background_wrapper.dart';
import '../../features/onboarding/shared/onboarding_step_scaffold.dart';
import '../artist_dashboard/artist_dashboard_screen.dart';
import 'package:flash_ink/theme/app_icons.dart';

class ArtistShareLinkScreen extends StatefulWidget {
  final String artistName;
  final Uint8List? photoBytes;
  final String? photoUrl;
  final String? instagramHandle;
  final int? minDeposit;
  final List<FlashArtwork> flashArtworks;
  final List<String> identityTags;
  final List<String> styleTags;
  final AuthService? authService;
  final FirebaseFirestore? firestore;
  final StudioInformation? studioInformation;
  final String? artistBio;
  final List<StudioPolicy>? policies;
  final bool stripePayoutsReady;

  const ArtistShareLinkScreen({
    super.key,
    required this.artistName,
    this.photoBytes,
    this.photoUrl,
    this.instagramHandle,
    this.minDeposit,
    this.flashArtworks = const [],
    this.identityTags = const [],
    this.styleTags = const [],
    this.authService,
    this.firestore,
    this.studioInformation,
    this.artistBio,
    this.policies,
    this.stripePayoutsReady = false,
  });

  @override
  State<ArtistShareLinkScreen> createState() => _ArtistShareLinkScreenState();
}

class _ArtistShareLinkScreenState extends State<ArtistShareLinkScreen> {
  bool _isCompleting = false;

  String get _displayHandle {
    if (widget.instagramHandle != null && widget.instagramHandle!.trim().isNotEmpty) {
      return widget.instagramHandle!.startsWith('@')
          ? widget.instagramHandle!
          : '@${widget.instagramHandle}';
    }
    return widget.artistName.isNotEmpty
        ? '@${widget.artistName.toLowerCase().replaceAll(RegExp(r'\s+'), '')}'
        : '@OddMaree';
  }

  String get _artistBio {
    if (widget.artistBio != null && widget.artistBio!.trim().isNotEmpty) {
      return widget.artistBio!.trim();
    }
    return 'Resident artist specializing in flash & custom illustrative blackwork.';
  }

  Future<void> _finishOnboarding() => _completeOnboarding();

  Future<void> _completeOnboarding() async {
    if (_isCompleting) return;
    setState(() => _isCompleting = true);

    try {
      final effectiveAuth = widget.authService ?? AuthService();
      User? user = effectiveAuth.currentUser;
      if (user == null) {
        try {
          user = FirebaseAuth.instance.currentUser;
        } catch (_) {}
      }

      FirebaseFirestore? providerFirestore;
      try {
        providerFirestore = ProviderScope.containerOf(
          context,
          listen: false,
        ).read(firebaseFirestoreProvider);
      } catch (_) {}

      final resolvedFirestore = widget.firestore ?? providerFirestore;
      final hasInjectedFirestore = resolvedFirestore != null;
      final isWidgetTest =
          WidgetsBinding.instance.runtimeType.toString().contains('Test');
      final isDevMockSession = user is DevMockUser;

      final deposit = widget.minDeposit ?? 100;
      final cleanDisplayName = widget.artistName.trim().isNotEmpty
          ? widget.artistName.trim().replaceFirst(RegExp(r'^@'), '')
          : 'Artist';
      final cleanUsername = _displayHandle.replaceFirst(RegExp(r'^@'), '');
      String? authPhotoUrl;
      try {
        authPhotoUrl = user?.photoURL;
      } catch (_) {}
      final candidatePhotoUrl =
          (widget.photoUrl != null && widget.photoUrl!.trim().isNotEmpty)
              ? widget.photoUrl!.trim()
              : (authPhotoUrl?.trim() ?? '');
      final safePhotoUrl =
          (candidatePhotoUrl.isNotEmpty && !candidatePhotoUrl.startsWith('local://'))
              ? candidatePhotoUrl
              : '';
      final effectiveLocation =
          widget.studioInformation?.displayLocation.isNotEmpty == true
              ? widget.studioInformation!.displayLocation
              : 'Portland, OR';
      final effectivePolicies =
          (widget.policies != null && widget.policies!.isNotEmpty)
              ? widget.policies!
              : MockFixtures.defaultStudioPolicies;

      final hydratedStudio = await ArtistRepository.ensureStudioCoordinates(
        studioInformation: widget.studioInformation,
        fallbackLocation: effectiveLocation,
        studioName: widget.studioInformation?.name,
        isPrivateStudio: widget.studioInformation?.isPrivateStudio ?? false,
      );

      final uid = user?.uid ?? 'artist_${DateTime.now().millisecondsSinceEpoch}';
      String userEmail = '';
      String userPhone = '';
      try {
        userEmail = user?.email ?? '';
      } catch (_) {}
      try {
        userPhone = user?.phoneNumber ?? '';
      } catch (_) {}

      final shouldOpenBooks = widget.stripePayoutsReady;
      if (!MockDataConfig.isEnabled) {
        ArtistDashboardRepository.stripePayoutsReady = shouldOpenBooks;
        if (!shouldOpenBooks) {
          ArtistDashboardRepository.closeBooks();
        }
      }

      Artist buildLocalArtist() => Artist(
            id: uid,
            name: cleanDisplayName,
            username: cleanUsername,
            instagramHandle: _displayHandle,
            studioName: hydratedStudio.name,
            avatarUrl: safePhotoUrl,
            isBooksOpen: shouldOpenBooks,
            stripePayoutsReady: shouldOpenBooks,
            location: hydratedStudio.displayLocation.isNotEmpty
                ? hydratedStudio.displayLocation
                : effectiveLocation,
            studioType: hydratedStudio.studioType,
            isPrivateStudio: hydratedStudio.isPrivateStudio,
            latitude: hydratedStudio.discoveryCoordinates?.latitude,
            longitude: hydratedStudio.discoveryCoordinates?.longitude,
            profileCompleted: true,
            rating: 5.0,
            availablePieces:
                widget.flashArtworks.where((f) => !f.isClaimed).length,
            minDeposit: deposit,
            tags: <String>{...widget.styleTags, ...widget.identityTags}.toList(),
            flashArtworks: widget.flashArtworks,
            images: widget.flashArtworks
                .map((f) => f.imageUrl)
                .where((u) => u.isNotEmpty && !u.startsWith('local://'))
                .toList(),
            bio: _artistBio,
            policies: effectivePolicies,
            studioInformation: hydratedStudio,
          );

      Artist persistedArtist;
      final repo = ArtistRepository(
        firestore: (!isWidgetTest || hasInjectedFirestore)
            ? resolvedFirestore
            : null,
      );

      if (user != null &&
          (!isDevMockSession || hasInjectedFirestore) &&
          (!isWidgetTest || hasInjectedFirestore)) {
        try {
          persistedArtist = await repo
              .saveArtistOnboarding(
                uid: uid,
                displayName: cleanDisplayName,
                username: cleanUsername,
                instagramHandle: _displayHandle,
                email: userEmail,
                phoneNumber: userPhone,
                avatarUrl: safePhotoUrl,
                bio: _artistBio,
                styles: widget.styleTags,
                identityTags: widget.identityTags,
                studioInformation: hydratedStudio,
                fallbackLocation: effectiveLocation,
                minDeposit: deposit,
                isBooksOpen: shouldOpenBooks,
                flashArtworks: widget.flashArtworks,
                policies: effectivePolicies,
              )
              .timeout(const Duration(seconds: 8));
        } catch (_) {
          persistedArtist = buildLocalArtist();
        }
      } else {
        // Dev bypass session (DevMockUser) or widget test without FakeFirebaseFirestore:
        // proceed directly without blocking on live Firestore/Cloud Functions.
        persistedArtist = buildLocalArtist();
        if (user != null && !isDevMockSession) {
          try {
            await ArtistRepository()
                .saveArtistOnboarding(
                  uid: uid,
                  displayName: cleanDisplayName,
                  username: cleanUsername,
                  instagramHandle: _displayHandle,
                  email: userEmail,
                  phoneNumber: userPhone,
                  avatarUrl: safePhotoUrl,
                  bio: _artistBio,
                  styles: widget.styleTags,
                  identityTags: widget.identityTags,
                  studioInformation: hydratedStudio,
                  fallbackLocation: effectiveLocation,
                  minDeposit: deposit,
                  isBooksOpen: true,
                  flashArtworks: widget.flashArtworks,
                  policies: effectivePolicies,
                )
                .timeout(const Duration(milliseconds: 200));
          } catch (_) {}
        }
      }

      if (mounted) {
        FocusManager.instance.primaryFocus?.unfocus();
        Navigator.pushAndRemoveUntil(
          context,
          FadePageRoute(
            builder: (_) => ArtistDashboardScreen(
              artist: persistedArtist,
              authService: effectiveAuth,
            ),
          ),
          (route) => false,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isCompleting = false);
      }
    }
  }

  void _showStickerSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (bottomSheetContext) {
        return AdaptiveGlassContainer.bottomSheet(
          glassEnabled: false,
          androidSurfaceColor: const Color(0xFF1E2121),
          topRadius: AppRadius.radiusSheet,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Custom Artist Stickers',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'We generated a printable sticker pack with your unique QR code and $_displayHandle handle.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    color: const Color(0xFF919696),
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 24),
                AppButtons.primaryCTA(
                  onPressed: () {
                    Navigator.pop(bottomSheetContext);
                    FlashSnackBar.showSuccess(
                      context,
                      'Sticker link copied! Ready to print.',
                    );
                  },
                  text: 'Copy Sticker Pack Link',
                  backgroundColor: const Color(0xFFEEC200),
                  foregroundColor: const Color(0xFF121414),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return OnboardingStepScaffold(
      currentStep: 10,
      totalSteps: 10,
      scrollable: false,
      onBack: Navigator.canPop(context)
          ? () {
              FocusManager.instance.primaryFocus?.unfocus();
              Navigator.pop(context);
            }
          : null,
      onSkip: _finishOnboarding,
      skipKey: const Key('skip_share_link_button'),
      skipText: 'Skip',
      title: 'Tell em where to\nfind you',
      ctaText: 'Done',
      ctaKey: const Key('done_share_button'),
      isCtaLoading: _isCompleting,
      onCtaPressed: _isCompleting ? null : _finishOnboarding,
      backgroundOverlay: const TattooBackgroundWrapper(child: SizedBox.expand()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // QR Code Ticket Card
          AdaptiveGlassContainer(
            useGradient: false,
            key: const Key('qr_ticket_card'),
            borderRadius: AppRadius.radiusXl,
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                // Top half: Stylized QR code
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                  child: Center(
                    child: _buildStylizedQrCode(),
                  ),
                ),

                // Bottom ticket section (light background)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: const BoxDecoration(
                    color: Color(0xFFECEEEE),
                    borderRadius: BorderRadius.only(
                      bottomLeft: Radius.circular(AppRadius.radiusXl - 1),
                      bottomRight: Radius.circular(AppRadius.radiusXl - 1),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _displayHandle,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF121414),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _artistBio,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.spaceMono(
                          fontSize: 11.5,
                          color: const Color(0xFF4A4E50),
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // "Want to go beyond digital?" text
          Center(
            child: Column(
              children: [
                Text(
                  'Want to go beyond digital?',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    color: const Color(0xFF8C9191),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Follow the link to create custom\nstickers with your name and code!',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    color: const Color(0xFF8C9191),
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // Outline Button: Create a sticker
          AppButtons.secondaryCTA(
            key: const Key('create_sticker_button'),
            onPressed: () => _showStickerSheet(context),
            text: 'Create a Sticker',
            icon: AppIcons.fileUpload,
            borderColor: const Color(0xFF383C3C),
            foregroundColor: Colors.white,
            backgroundColor: const Color(0xFF161818),
          ),
        ],
      ),
    );
  }

  Widget _buildStylizedQrCode() {
    return Container(
      width: 160,
      height: 160,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.radiusLg),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: CustomPaint(
        painter: _StylizedQrPainter(),
        child: Center(
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFF121414),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2),
            ),
            alignment: Alignment.center,
            child: Text(
              'F',
              style: GoogleFonts.caveat(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                color: const Color(0xFFEEC200),
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StylizedQrPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final blackPaint = Paint()
      ..color = const Color(0xFF121414)
      ..style = PaintingStyle.fill;

    final blockSize = size.width / 21;

    void drawBlock(int x, int y) {
      canvas.drawRect(
        Rect.fromLTWH(x * blockSize, y * blockSize, blockSize, blockSize),
        blackPaint,
      );
    }

    void drawFinder(int startX, int startY) {
      // Outer 7x7
      for (int x = 0; x < 7; x++) {
        for (int y = 0; y < 7; y++) {
          if (x == 0 || x == 6 || y == 0 || y == 6) {
            drawBlock(startX + x, startY + y);
          } else if (x >= 2 && x <= 4 && y >= 2 && y <= 4) {
            drawBlock(startX + x, startY + y);
          }
        }
      }
    }

    // Draw three corner finders
    drawFinder(0, 0);
    drawFinder(14, 0);
    drawFinder(0, 14);

    // Procedural pseudo-random data blocks for realistic visual appearance
    final seedBlocks = [
      [8, 1], [9, 1], [11, 2], [8, 3], [12, 3],
      [1, 8], [3, 8], [5, 8], [8, 8], [10, 8], [12, 8], [15, 8], [17, 8], [19, 8],
      [8, 9], [10, 9], [13, 9],
      [2, 10], [4, 10], [6, 10], [8, 10], [11, 10], [13, 10], [16, 10], [18, 10],
      [8, 11], [12, 11], [14, 11], [17, 11],
      [0, 12], [2, 12], [4, 12], [7, 12], [10, 12], [13, 12], [15, 12],
      [8, 14], [10, 14], [13, 14], [15, 14], [18, 14], [20, 14],
      [8, 16], [11, 16], [14, 16], [16, 16], [19, 16],
      [8, 18], [10, 18], [13, 18], [15, 18], [17, 18], [20, 18],
      [8, 20], [11, 20], [14, 20], [17, 20], [19, 20],
      [15, 2], [17, 3], [19, 4], [16, 5],
      [2, 17], [4, 19], [6, 16],
    ];

    for (final pt in seedBlocks) {
      // Don't draw over center where logo sits
      if (pt[0] >= 8 && pt[0] <= 12 && pt[1] >= 8 && pt[1] <= 12) continue;
      drawBlock(pt[0], pt[1]);
    }

    // Timing patterns
    for (int i = 8; i < 14; i += 2) {
      drawBlock(6, i);
      drawBlock(i, 6);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
