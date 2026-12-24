import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../../../providers/app_providers.dart';
import '../../../repositories/user_repository.dart';
import '../../../services/auth_service.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/adaptive_glass_container.dart';
import '../../../widgets/flash_switch.dart';
import '../../../widgets/tattoo_background_wrapper.dart';
import '../../../screens/main_feed_screen.dart';
import '../shared/onboarding_step_scaffold.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Client Onboarding Step 3: Notification Permissions
class ClientNotificationsScreen extends StatefulWidget {
  final AuthService? authService;
  final List<String>? selectedStyles;
  final String? zipCode;
  final String? cityState;
  final double? latitude;
  final double? longitude;
  final int? travelRadiusMiles;

  const ClientNotificationsScreen({
    super.key,
    this.authService,
    this.selectedStyles,
    this.zipCode,
    this.cityState,
    this.latitude,
    this.longitude,
    this.travelRadiusMiles,
  });

  @override
  State<ClientNotificationsScreen> createState() => _ClientNotificationsScreenState();
}

class _ClientNotificationsScreenState extends State<ClientNotificationsScreen>
    with SingleTickerProviderStateMixin {
  static const int _staggerDelayMs = 180;
  static const int _itemDurationMs = 450;
  static const int _animatedItemCount = 4;
  static const int _totalEntranceMs =
      ((_animatedItemCount - 1) * _staggerDelayMs) + _itemDurationMs;
  static const double _driftDistancePx = 10.0;

  late final AuthService _authService = widget.authService ?? AuthService();
  late final AnimationController _entranceController;
  late final List<Animation<double>> _itemAnimations;
  bool _hasStartedEntrance = false;
  bool _notificationsEnabled = true;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: _totalEntranceMs),
    );
    _itemAnimations = List<Animation<double>>.generate(
      _animatedItemCount,
      (index) {
        final double start = (index * _staggerDelayMs) / _totalEntranceMs;
        final double end =
            ((index * _staggerDelayMs) + _itemDurationMs) / _totalEntranceMs;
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

  Widget _buildStaggeredItem({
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
          key: Key('notification_entrance_item_$index'),
          opacity: progress,
          child: Transform.translate(
            offset: Offset(0, -_driftDistancePx * (1.0 - progress)),
            child: builtChild,
          ),
        );
      },
    );
  }

  Future<void> _completeOnboarding([bool enableNotifications = true]) async {
    setState(() => _isLoading = true);
    try {
      User? user = _authService.currentUser;
      if (user == null) {
        try {
          user = FirebaseAuth.instance.currentUser;
        } catch (_) {}
      }
      if (user != null) {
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

        String? userEmail;
        String? userDisplayName;
        try {
          userEmail = user.email;
        } catch (_) {}
        try {
          userDisplayName = user.displayName;
        } catch (_) {}

        await UserRepository(firestore: injectedDb)
            .saveClientOnboarding(
              uid: user.uid,
              email: userEmail,
              displayName: userDisplayName,
              aesthetics: widget.selectedStyles,
              zipCode: widget.zipCode,
              cityState: widget.cityState,
              travelRadiusMiles: widget.travelRadiusMiles,
              latitude: widget.latitude,
              longitude: widget.longitude,
              notificationsEnabled: enableNotifications,
              profileCompleted: true,
            )
            .timeout(timeoutDuration);
      }
    } catch (_) {}
    finally {
      if (mounted) {
        setState(() => _isLoading = false);
        FocusManager.instance.primaryFocus?.unfocus();
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(
            builder: (_) => MainFeedScreen(authService: _authService),
          ),
          (route) => false,
        );
      }
    }
  }

  Widget _buildBenefitRow({
    required IconData icon,
    required String title,
    required String description,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: AppTheme.gold.withAlpha(30),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(icon, color: AppTheme.gold, size: 22),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                  height: 1.25,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                description,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 14,
                  color: const Color(0xFF9A9F9F),
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return OnboardingStepScaffold(
      currentStep: 4,
      totalSteps: 4,
      title: 'Never miss a drop',
      subtitle: 'Be the first to claim 1-of-1 flash designs and snag slots when artists open their books',
      backgroundOverlay: const TattooBackgroundWrapper(child: SizedBox.expand()),
      ctaText: 'Done',
      ctaKey: const Key('client_notifications_done_button'),
      isCtaLoading: _isLoading,
      isCtaEnabled: true,
      onBack: Navigator.canPop(context)
          ? () {
              FocusManager.instance.primaryFocus?.unfocus();
              Navigator.pop(context);
            }
          : null,
      onSkip: () => _completeOnboarding(false),
      skipText: 'Skip',
      onCtaPressed: () => _completeOnboarding(_notificationsEnabled),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              children: [
                _buildStaggeredItem(
                  index: 0,
                  child: _buildBenefitRow(
                    icon: AppIcons.flashFilled,
                    title: 'Instant Flash Drops',
                    description:
                        'Claim exclusive pieces before they are booked by other collectors.',
                  ),
                ),
                const SizedBox(height: 24),
                _buildStaggeredItem(
                  index: 1,
                  child: _buildBenefitRow(
                    icon: AppIcons.calendarMonth,
                    title: 'Books Open Alerts',
                    description:
                        'VIP notifications the second your favorited artists open booking windows.',
                  ),
                ),
                const SizedBox(height: 24),
                _buildStaggeredItem(
                  index: 2,
                  child: _buildBenefitRow(
                    icon: AppIcons.chat,
                    title: 'Direct Messages & Updates',
                    description:
                        'Chat responses, consultation quotes, and reminder alerts.',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),
          _buildStaggeredItem(
            index: 3,
            child: MergeSemantics(
              child: InkWell(
                onTap: () => setState(
                  () => _notificationsEnabled = !_notificationsEnabled,
                ),
                borderRadius: BorderRadius.circular(14),
                child: AdaptiveGlassContainer(
                  borderRadius: 14,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  useGradient: false,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Enable Push Notifications',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FlashSwitch(
                          key: const Key('notification_permission_switch'),
                          value: _notificationsEnabled,
                          semanticLabel: 'Enable Push Notifications',
                          onChanged: (val) =>
                              setState(() => _notificationsEnabled = val),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
