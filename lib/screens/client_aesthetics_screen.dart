import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_buttons.dart';
import '../theme/app_spacing.dart';
import '../theme/app_theme.dart';
import '../widgets/aesthetic_style_grid.dart';
import '../widgets/flash_glass_app_bar.dart';
import 'package:flash_ink/theme/app_icons.dart';

class ClientAestheticsScreen extends StatefulWidget {
  final List<String> initialAesthetics;
  final Future<void> Function(List<String> aesthetics)? onSave;

  const ClientAestheticsScreen({
    super.key,
    required this.initialAesthetics,
    this.onSave,
  });

  @override
  State<ClientAestheticsScreen> createState() => _ClientAestheticsScreenState();
}

class _ClientAestheticsScreenState extends State<ClientAestheticsScreen>
    with SingleTickerProviderStateMixin {
  static const int _staggerDelayMs = 110;
  static const int _itemDurationMs = 450;
  static const double _driftDistancePx = 10.0;

  late final AnimationController _entranceController;
  late final List<Animation<double>> _itemAnimations;
  bool _hasStartedEntrance = false;
  late final List<String> _selectedAesthetics;
  bool _isSaving = false;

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

    final validIds = kClientAestheticOptions.map((o) => o.id).toSet();
    final normalized = <String>[];
    for (final raw in widget.initialAesthetics) {
      final id = normalizeAestheticId(raw);
      if (validIds.contains(id) && !normalized.contains(id)) {
        normalized.add(id);
      }
    }
    _selectedAesthetics = normalized;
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
          key: Key('client_aesthetics_entrance_item_$index'),
          opacity: progress,
          child: Transform.translate(
            offset: Offset(0, -_driftDistancePx * (1.0 - progress)),
            child: builtChild,
          ),
        );
      },
    );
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

  Future<void> _handleSave() async {
    if (_selectedAesthetics.isEmpty) return;
    setState(() => _isSaving = true);
    try {
      final result = List<String>.from(_selectedAesthetics);
      if (widget.onSave != null) {
        await widget.onSave!(result);
      }
      if (mounted) {
        Navigator.pop(context, result);
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      resizeToAvoidBottomInset: false,
      appBar: FlashGlassAppBar(
        leading: IconButton(
          key: const Key('client_aesthetics_back_button'),
          tooltip: 'Back',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: const Icon(AppIcons.arrowBack, color: Color(0xFFF9FAFA)),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(
          'Aesthetic Preferences',
          style: GoogleFonts.plusJakartaSans(
            color: AppTheme.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: Stack(
        children: [
          // Background subtle tattoo texture matching onboarding aesthetics selection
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
                              'Select styles to curate your personalized feed and artist recommendations',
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
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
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
                                key: Key('client_aesthetic_card_${option.id}'),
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
                  MediaQuery.paddingOf(context).bottom +
                      AppSpacing.ctaBottomPadding,
                ),
                child: AppButtons.primaryCTA(
                  key: const Key('account_save_aesthetics_button'),
                  isLoading: _isSaving,
                  onPressed:
                      _selectedAesthetics.isEmpty ? null : _handleSave,
                  text: 'Save Aesthetics',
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
    );
  }
}
