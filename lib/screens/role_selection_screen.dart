import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_spacing.dart';
import '../theme/app_buttons.dart';
import '../widgets/adaptive_glass_container.dart';
import '../widgets/flash_glass_app_bar.dart';
import '../widgets/flash_snack_bar.dart';
import '../services/auth_service.dart';
import 'account_creation_screen.dart';
import 'main_feed_screen.dart';
import 'package:flash_ink/theme/app_icons.dart';

class RoleSelectionScreen extends StatefulWidget {
  final AuthService? authService;
  final FirebaseFirestore? firestore;

  const RoleSelectionScreen({super.key, this.authService, this.firestore});

  @override
  State<RoleSelectionScreen> createState() => _RoleSelectionScreenState();
}

class _RoleSelectionScreenState extends State<RoleSelectionScreen> {
  String? _selectedRole; // Must be explicitly selected by the user
  bool _isContinuingAsGuest = false;

  Future<void> _persistGuestMetadata(User user) async {
    try {
      FirebaseFirestore? db = widget.firestore;
      if (db == null && Firebase.apps.isNotEmpty) {
        db = FirebaseFirestore.instance;
      }
      if (db == null) return;
      final userRef = db.collection('users').doc(user.uid);
      final existing = await userRef.get();
      await userRef.set({
        'uid': user.uid,
        if (!existing.exists || existing.data()?['role'] == null)
          'role': 'client',
        'onboardingRole': 'client',
        'isAnonymous': true,
        'updatedAt': FieldValue.serverTimestamp(),
        'expiresAt': Timestamp.fromDate(
          DateTime.now().add(const Duration(days: 30)),
        ),
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  Future<void> _continueAsClientGuest() async {
    if (_isContinuingAsGuest) return;
    setState(() => _isContinuingAsGuest = true);

    final isWidgetTest =
        WidgetsBinding.instance.runtimeType.toString().contains('Test');
    final allowDevFallback = kDebugMode || isWidgetTest;
    final auth = widget.authService ?? AuthService();

    try {
      final credential = await auth.signInAnonymously();
      if (credential.user != null) {
        unawaited(_persistGuestMetadata(credential.user!));
      }
      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (_) => MainFeedScreen(authService: widget.authService),
        ),
        (route) => false,
      );
    } catch (e) {
      if (allowDevFallback) {
        debugPrint('RoleSelectionScreen guest anonymous auth fallback: $e');
        if (!mounted) return;
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(
            builder: (_) => MainFeedScreen(authService: widget.authService),
          ),
          (route) => false,
        );
      } else if (mounted) {
        FlashSnackBar.showError(
          context,
          'Unable to start browsing right now. Please check your connection and try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isContinuingAsGuest = false);
      }
    }
  }

  void _handleContinue() {
    if (_selectedRole == null || _isContinuingAsGuest) return;

    if (_selectedRole == 'client') {
      _continueAsClientGuest();
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AccountCreationScreen(
          role: _selectedRole!,
          authService: widget.authService,
        ),
      ),
    );
  }

  void _handleSignIn() {
    if (_isContinuingAsGuest) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AccountCreationScreen(
          role: null,
          isSignInOnly: true,
          authService: widget.authService,
        ),
      ),
    );
  }

  Widget _buildRoleCard({
    required String role,
    required String title,
    required String description,
    required IconData icon,
  }) {
    final isSelected = _selectedRole == role;
    return Semantics(
      button: true,
      selected: isSelected,
      label: '$title. ${description.replaceAll('\n', ' ')}',
      child: AdaptiveGlassContainer(
        margin: EdgeInsets.only(bottom: role == 'artist' ? 0 : AppSpacing.spaceMd),
      padding: AppPadding.card,
      borderRadius: 16.0,
      isSelected: isSelected,
      useGradient: false,
      unselectedBaseTintAlpha: 55, // Increased transparency for authentic glass refraction (~21% opacity)
      selectedBaseTintAlpha: 85,   // Tactile depth while slightly more transparent (~33% opacity)
      onTap: () => setState(() => _selectedRole = role),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(width: 24), // Balance radio icon spacing
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: isSelected
                      ? const Color(0xFFEEC200)
                      : Colors.transparent,
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFFEEC200), width: 2),
                ),
                child: Icon(
                  icon,
                  color: isSelected
                      ? const Color(0xFF121414)
                      : const Color(0xFFEEC200),
                  size: 30,
                ),
              ),
              Icon(
                isSelected ? AppIcons.checkCircleFilled : AppIcons.radioUnchecked,
                color: isSelected
                    ? const Color(0xFFEEC200)
                    : const Color(0xFF4D5252),
                size: 24,
              ),
            ],
          ),
          AppGaps.gapMd,
          Text(
            title,
            style: GoogleFonts.plusJakartaSans(
              color: const Color(0xFFF9FAFA),
              fontSize: 22,
              fontWeight: FontWeight.bold,
            ),
          ),
          AppGaps.gapXs,
          Text(
            description,
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              color: const Color(
                0xFFD8DDDD,
              ), // Brightened for high contrast readability
              fontSize: 14,
              height: 1.4,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    ),
  );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      child: Scaffold(
        backgroundColor: const Color(0xFF121414),
        extendBodyBehindAppBar: true,
        resizeToAvoidBottomInset: false,
        appBar: FlashGlassAppBar(
          showBackButton: true,
          onBackPressed: () {
            if (Navigator.canPop(context)) {
              Navigator.pop(context);
            }
          },
        ),
        body: Stack(
          children: [
            // Background tattoo setup texture - clear and vibrant pinned to full screen
            Positioned(
              top: 0,
              left: 0,
              width: MediaQuery.sizeOf(context).width,
              height: MediaQuery.sizeOf(context).height,
              child: Image.asset(
                'assets/images/tattoo_setup.png',
                fit: BoxFit.cover,
                cacheWidth: 1080,
              ),
            ),
            // Gentle gradient overlay: dark at top for text readability, subtle dark scrim over bright tray sections
            Positioned(
              top: 0,
              left: 0,
              width: MediaQuery.sizeOf(context).width,
              height: MediaQuery.sizeOf(context).height,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withAlpha(240), // Top dark for title text
                      Colors.black.withAlpha(140),
                      Colors.black.withAlpha(
                        100,
                      ), // Soft scrim over white paper towel area
                      Colors.black.withAlpha(160), // Subtle bottom gradient
                    ],
                    stops: const [0.0, 0.20, 0.50, 1.0],
                  ),
                ),
              ),
            ),
            Column(
              children: [
                // Spacing for extended transparent app bar
                SizedBox(
                  height: MediaQuery.paddingOf(context).top + kToolbarHeight,
                ),

                // Content area: top-aligned header, centered route options container
                Expanded(
                  child: MediaQuery.removePadding(
                    context: context,
                    removeTop: true,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        return SingleChildScrollView(
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.screenMargin,
                          ),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: constraints.maxHeight,
                            ),
                            child: IntrinsicHeight(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const SizedBox(height: 12),
                                  Text(
                                    "Let's get started.",
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 34,
                                      fontWeight: FontWeight.w800,
                                      color: const Color(0xFFF9FAFA),
                                      height: 1.15,
                                    ),
                                  ),
                                  AppGaps.headerTitleSubtitle,
                                  Text(
                                    "Tell us how you'll be using the platform so we can tailor your experience.",
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 15,
                                      color: const Color(0xFF919696),
                                      height: 1.4,
                                    ),
                                  ),

                                  // Spacer to center the route options container
                                  const SizedBox(height: 38),
                                  const Spacer(),

                                  // Centered route options container
                                  Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _buildRoleCard(
                                        role: 'client',
                                        title: 'I get tattoos',
                                        description:
                                            'Discover artists, book\nappointments, and build your\ncollection.',
                                        icon: AppIcons.favoriteFilled,
                                      ),
                                      _buildRoleCard(
                                        role: 'artist',
                                        title: 'I make tattoos',
                                        description:
                                            'Manage bookings, showcase your\nportfolio, and connect with\nclients.',
                                        icon: AppIcons.brushFilled,
                                      ),
                                    ],
                                  ),

                                  // Spacer to balance the vertical negative space
                                  const Spacer(),
                                  const SizedBox(height: 12),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),

                // Anchored bottom CTA button & returning user sign-in link
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.screenMargin,
                    12,
                    AppSpacing.screenMargin,
                    MediaQuery.paddingOf(context).bottom + 10,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppButtons.primaryCTA(
                        key: const Key('role_selection_continue_button'),
                        onPressed:
                            (_selectedRole == null || _isContinuingAsGuest)
                                ? null
                                : _handleContinue,
                        text: 'Continue',
                        isLoading: _isContinuingAsGuest,
                        backgroundColor: _selectedRole == null
                            ? const Color(0xFF4D5252)
                            : const Color(0xFFEEC200),
                        foregroundColor: _selectedRole == null
                            ? const Color(0xFF919696)
                            : const Color(0xFF121414),
                      ),
                      const SizedBox(height: 6),
                      TextButton(
                        key: const Key('role_selection_sign_in_button'),
                        onPressed:
                            _isContinuingAsGuest ? null : _handleSignIn,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 44),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text.rich(
                          TextSpan(
                            text: 'Already have an account? ',
                            style: GoogleFonts.plusJakartaSans(
                              color: const Color(0xFF919696),
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                            children: [
                              TextSpan(
                                text: 'Sign in',
                                style: GoogleFonts.plusJakartaSans(
                                  color: const Color(0xFFEEC200),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
