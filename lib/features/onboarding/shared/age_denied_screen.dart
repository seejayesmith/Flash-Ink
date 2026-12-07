import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../screens/role_selection_screen.dart';
import '../../../services/auth_service.dart';
import '../../../theme/app_buttons.dart';
import '../../../theme/app_radius.dart';
import '../../../theme/app_spacing.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/adaptive_glass_container.dart';
import '../../../widgets/fade_page_route.dart';
import '../../../widgets/tattoo_background_wrapper.dart';
import '../../auth/presentation/screens/support_escalation_screen.dart';

/// Terminal screen displayed when a user fails the 18+ age verification check
/// or signs into an account previously flagged as underage (`ageBlocked: true`).
class AgeDeniedScreen extends StatelessWidget {
  final AuthService? authService;
  final String? initialEmail;

  const AgeDeniedScreen({
    super.key,
    this.authService,
    this.initialEmail,
  });

  void _returnToStart(BuildContext context) {
    Navigator.pushAndRemoveUntil(
      context,
      FadePageRoute(
        builder: (_) => RoleSelectionScreen(authService: authService),
      ),
      (route) => false,
    );
  }

  void _openSupport(BuildContext context) {
    Navigator.push(
      context,
      FadePageRoute(
        builder: (_) => SupportEscalationScreen(initialEmail: initialEmail),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppTheme.onyxBackground,
        body: TattooBackgroundWrapper(
          child: SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.screenMargin,
                      48,
                      AppSpacing.screenMargin,
                      AppSpacing.spaceLg,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 72,
                            height: 72,
                            decoration: BoxDecoration(
                              color: AppTheme.inputError.withAlpha(28),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: AppTheme.inputError.withAlpha(180),
                                width: 1.5,
                              ),
                            ),
                            child: const Icon(
                              Icons.block_rounded,
                              color: AppTheme.inputError,
                              size: 34,
                            ),
                          ),
                        ),
                        AppGaps.gapLg,
                        Text(
                          'You must be 18 or older',
                          key: const Key('age_denied_title'),
                          textAlign: TextAlign.center,
                          style: GoogleFonts.plusJakartaSans(
                            color: AppTheme.textPrimary,
                            fontSize: 30,
                            fontWeight: FontWeight.w800,
                            height: 1.15,
                            letterSpacing: -0.4,
                          ),
                        ),
                        AppGaps.gapSm,
                        Text(
                          'Flash.Ink is restricted to adults 18 and older. Because the date of birth entered does not meet this requirement, access to this account has been denied.',
                          key: const Key('age_denied_message'),
                          textAlign: TextAlign.center,
                          style: GoogleFonts.plusJakartaSans(
                            color: const Color(0xFFD8DDDD),
                            fontSize: 15,
                            height: 1.45,
                          ),
                        ),
                        AppGaps.gapLg,
                        AdaptiveGlassContainer(
                          useGradient: false,
                          borderRadius: AppRadius.radiusLg,
                          blurSigma: 16,
                          unselectedBorderColor: AppTheme.darkBorder,
                          unselectedBorderWidth: 1.0,
                          padding: AppPadding.card,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Why is this required?',
                                style: GoogleFonts.plusJakartaSans(
                                  color: AppTheme.textPrimary,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              AppGaps.gapXs,
                              Text(
                                'Tattoo bookings and studio services require legal adult eligibility and a valid 18+ government photo ID at every appointment.',
                                style: GoogleFonts.plusJakartaSans(
                                  color: const Color(0xFFB0B5B5),
                                  fontSize: 14,
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.screenMargin,
                    12,
                    AppSpacing.screenMargin,
                    bottomInset > 0 ? 12 : AppSpacing.ctaBottomPadding,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppButtons.primaryCTA(
                        key: const Key('age_denied_return_button'),
                        text: 'Return to start',
                        onPressed: () => _returnToStart(context),
                      ),
                      AppGaps.gapSm,
                      Center(
                        child: TextButton(
                          key: const Key('age_denied_support_button'),
                          onPressed: () => _openSupport(context),
                          child: Text(
                            'Entered your birthday by mistake? Contact support',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.plusJakartaSans(
                              color: AppTheme.navInactive,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              decoration: TextDecoration.underline,
                              decorationColor: AppTheme.navInactive,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
