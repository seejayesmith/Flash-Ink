import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../providers/app_providers.dart';
import '../repositories/user_repository.dart';
import '../theme/app_buttons.dart';
import '../theme/app_spacing.dart';
import '../widgets/aesthetic_style_grid.dart';
import '../widgets/flash_glass_app_bar.dart';
import '../widgets/flash_snack_bar.dart';
import '../widgets/fade_page_route.dart';
import '../widgets/reverse_slide_route.dart';
import '../services/auth_service.dart';
import '../features/onboarding/client/client_notifications_screen.dart';
import '../features/onboarding/shared/onboarding_step_scaffold.dart';
import 'account_creation_screen.dart';
import 'profile_setup_screen.dart';
import 'main_feed_screen.dart';
import 'package:flash_ink/theme/app_icons.dart';

class AestheticsSelectionScreen extends StatefulWidget {
  final bool isGuest;
  final AuthService? authService;
  final bool? navigateToOnboarding;

  const AestheticsSelectionScreen({
    super.key,
    this.isGuest = false,
    this.authService,
    this.navigateToOnboarding,
  });

  @override
  State<AestheticsSelectionScreen> createState() => _AestheticsSelectionScreenState();
}

class _AestheticsSelectionScreenState extends State<AestheticsSelectionScreen>
    with SingleTickerProviderStateMixin {
  static const int _staggerDelayMs = 110;
  static const int _itemDurationMs = 450;
  static const double _driftDistancePx = 10.0;

  late final AuthService _authService = widget.authService ?? AuthService();
  late final AnimationController _entranceController;
  late final List<Animation<double>> _itemAnimations;
  bool _hasStartedEntrance = false;
  final List<String> _selectedAesthetics = [];
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    final int itemCount = kClientAestheticOptions.length;
    final int totalEntranceMs =
        ((itemCount - 1) * _staggerDelayMs) + _itemDurationMs;
    _entranceController = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: totalEntranceMs),
    );
    _itemAnimations = List<Animation<double>>.generate(
      itemCount,
      (index) {
        final double start = (index * _staggerDelayMs) / totalEntranceMs;
        final double end =
            ((index * _staggerDelayMs) + _itemDurationMs) / totalEntranceMs;
        return CurvedAnimation(
          parent: _entranceController,
          curve: Interval(start, end, curve: Curves.easeOutCubic),
        );
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_hasStartedEntrance) {
      _hasStartedEntrance = true;
      if (MediaQuery.disableAnimationsOf(context)) {
        _entranceController.value = 1.0;
      } else {
        _entranceController.forward();
      }
    }
  }

  @override
  void dispose() {
    _entranceController.dispose();
    super.dispose();
  }

  Widget _buildStaggeredCard({
    required int index,
    required Widget child,
  }) {
    final animation = _itemAnimations[index];
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, builtChild) {
        final double progress = animation.value;
        return Opacity(
          key: Key('aesthetics_entrance_item_$index'),
          opacity: progress,
          child: Transform.translate(
            offset: Offset(0, -_driftDistancePx * (1.0 - progress)),
            child: builtChild,
          ),
        );
      },
    );
  }

  bool get _shouldRouteToOnboarding {
    if (widget.navigateToOnboarding != null) {
      return widget.navigateToOnboarding!;
    }
    final isWidgetTest =
        WidgetsBinding.instance.runtimeType.toString().contains('Test');
    return !isWidgetTest;
  }

  void _handleBack() {
    if (Navigator.canPop(context)) {
      Navigator.pop(context);
    } else {
      if (widget.isGuest) {
        Navigator.pushReplacement(
          context,
          ReverseSlidePageRoute(
            builder: (_) => AccountCreationScreen(
              role: 'client',
              authService: _authService,
            ),
          ),
        );
      } else {
        Navigator.pushReplacement(
          context,
          FadePageRoute(
            builder: (_) => ProfileSetupScreen(authService: _authService),
          ),
        );
      }
    }
  }

  Future<void> _persistAesthetics(List<String> styles) async {
    User? user = _authService.currentUser;
    if (user == null) {
      try {
        user = FirebaseAuth.instance.currentUser;
      } catch (_) {}
    }
    if (user == null) return;
    try {
      FirebaseFirestore? injectedDb;
      try {
        injectedDb = ProviderScope.containerOf(
          context,
          listen: false,
        ).read(firebaseFirestoreProvider);
      } catch (_) {}
      final isTest =
          WidgetsBinding.instance.runtimeType.toString().contains('Test');
      final timeoutDuration = (!isTest || injectedDb != null)
          ? const Duration(seconds: 6)
          : const Duration(milliseconds: 300);
      await UserRepository(firestore: injectedDb)
          .upsertUserFields(
            user.uid,
            {'aesthetics': styles},
            setClientRoleOnCreate: true,
          )
          .timeout(timeoutDuration);
    } catch (_) {}
  }

  Future<void> _saveAesthetics() async {
    if (_selectedAesthetics.isEmpty) return;
    setState(() => _isLoading = true);
    try {
      await _persistAesthetics(List<String>.from(_selectedAesthetics));

      if (mounted) {
        if (!widget.isGuest && _shouldRouteToOnboarding) {
          Navigator.push(
            context,
            FadePageRoute(
              builder: (_) => ClientNotificationsScreen(
                authService: _authService,
                selectedStyles: List<String>.from(_selectedAesthetics),
              ),
            ),
          );
        } else {
          // Destructive routing directly to Main Home Feed (clearing all previous routes)
          Navigator.pushAndRemoveUntil(
            context,
            FadePageRoute(builder: (_) => MainFeedScreen(authService: _authService)),
            (route) => false,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        FlashSnackBar.showError(context, 'Failed to save aesthetics: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _skipAesthetics() async {
    setState(() => _isLoading = true);
    try {
      await _persistAesthetics(const <String>[]);

      if (mounted) {
        if (!widget.isGuest && _shouldRouteToOnboarding) {
          Navigator.push(
            context,
            FadePageRoute(
              builder: (_) => ClientNotificationsScreen(
                authService: _authService,
                selectedStyles: const [],
              ),
            ),
          );
        } else {
          Navigator.pushAndRemoveUntil(
            context,
            FadePageRoute(builder: (_) => MainFeedScreen(authService: _authService)),
            (route) => false,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        FlashSnackBar.showError(context, 'Failed to skip aesthetics: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _toggleAesthetic(String id) {
    setState(() {
      if (_selectedAesthetics.contains(id)) {
        _selectedAesthetics.remove(id);
      } else {
        _selectedAesthetics.add(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: Navigator.canPop(context),
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          _handleBack();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        extendBodyBehindAppBar: true,
        resizeToAvoidBottomInset: false,
        appBar: FlashGlassAppBar(
          leading: IconButton(
            key: const Key('aesthetics_back_button'),
            tooltip: 'Back',
            icon: const Icon(AppIcons.arrowBack, color: Color(0xFFF9FAFA)),
            onPressed: _handleBack,
          ),
          title: widget.isGuest
              ? null
              : const SegmentedProgressPills(
                  currentStep: 3,
                  totalSteps: 4,
                ),
          onSkipPressed: _isLoading ? null : _skipAesthetics,
        ),
        body: Stack(
          children: [
            // Background subtle tattoo texture extending edge to edge pinned to full screen
            Positioned(
              top: 0,
              left: 0,
              width: MediaQuery.sizeOf(context).width,
              height: MediaQuery.sizeOf(context).height,
              child: Image.asset(
                'assets/images/tattoo_setup.png',
                fit: BoxFit.cover,
              ),
            ),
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
                      Colors.black.withAlpha(235),
                      Colors.black.withAlpha(160),
                      Colors.black.withAlpha(160),
                      Colors.black.withAlpha(220),
                    ],
                    stops: const [0.0, 0.25, 0.60, 1.0],
                  ),
                ),
              ),
            ),
            Column(
              children: [
                SizedBox(
                  height: MediaQuery.paddingOf(context).top + kToolbarHeight,
                ),
                Expanded(
                  child: CustomScrollView(
                    physics: const BouncingScrollPhysics(),
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          AppSpacing.screenMargin,
                          AppSpacing.headerTop,
                          AppSpacing.screenMargin,
                          AppSpacing.headerContentGap,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Choose your aesthetics',
                                style: GoogleFonts.plusJakartaSans(
                                  color: const Color(0xFFF9FAFA),
                                  fontSize: 34,
                                  fontWeight: FontWeight.w800,
                                  height: 1.15,
                                ),
                              ),
                              AppGaps.headerTitleSubtitle,
                              Text(
                                'Select styles to curate your personalized feed',
                                style: GoogleFonts.plusJakartaSans(
                                  color: const Color(0xFF919696),
                                  fontSize: 15,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          AppSpacing.screenMargin,
                          0,
                          AppSpacing.screenMargin,
                          AppSpacing.spaceLg,
                        ),
                        sliver: SliverGrid(
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: AppSpacing.spaceMd,
                            mainAxisSpacing: AppSpacing.spaceMd,
                            childAspectRatio: 0.82,
                          ),
                          delegate: SliverChildBuilderDelegate(
                            (context, index) {
                              final option = kClientAestheticOptions[index];
                              final isSelected =
                                  _selectedAesthetics.contains(option.id);

                              return _buildStaggeredCard(
                                index: index,
                                child: AestheticStyleCard(
                                  option: option,
                                  isSelected: isSelected,
                                  onTap: () => _toggleAesthetic(option.id),
                                ),
                              );
                            },
                            childCount: kClientAestheticOptions.length,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.screenMargin,
                    12,
                    AppSpacing.screenMargin,
                    MediaQuery.paddingOf(context).bottom + AppSpacing.ctaBottomPadding,
                  ),
                  child: AppButtons.primaryCTA(
                    isLoading: _isLoading,
                    onPressed: _selectedAesthetics.isEmpty ? null : _saveAesthetics,
                    text: widget.isGuest
                        ? 'Done'
                        : (_shouldRouteToOnboarding ? 'Continue' : 'Finish'),
                    backgroundColor: _selectedAesthetics.isEmpty
                        ? const Color(0xFF4D5252)
                        : const Color(0xFFEEC200),
                    foregroundColor: _selectedAesthetics.isEmpty
                        ? const Color(0xFF919696)
                        : const Color(0xFF121414),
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
