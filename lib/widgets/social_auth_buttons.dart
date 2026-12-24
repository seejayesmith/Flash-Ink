import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_buttons.dart';
import '../theme/app_spacing.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Pixel-perfect vector painter for the Google "G" logo.
///
/// Renders in a single monochrome [color] when provided, or the official
/// 4-color palette when [color] is null.
class GoogleLogoPainter extends CustomPainter {
  final Color? color;

  const GoogleLogoPainter({this.color});

  @override
  void paint(Canvas canvas, Size size) {
    // Normalization scale from 48x48 viewport to target widget size
    final double scale = size.width / 48.0;
    canvas.scale(scale, scale);

    final Paint paint = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.fill;

    // Red (Top arc)
    paint.color = color ?? const Color(0xFFEA4335);
    final Path redPath = Path()
      ..moveTo(24, 9.5)
      ..cubicTo(27.54, 9.5, 30.71, 10.72, 33.21, 13.1)
      ..lineTo(40.06, 6.25)
      ..cubicTo(35.9, 2.38, 30.47, 0, 24, 0)
      ..cubicTo(14.62, 0, 6.51, 5.38, 2.56, 13.22)
      ..lineTo(10.54, 19.41)
      ..cubicTo(12.43, 13.72, 17.74, 9.5, 24, 9.5)
      ..close();
    canvas.drawPath(redPath, paint);

    // Blue (Horizontal bar and right quadrant)
    paint.color = color ?? const Color(0xFF4285F4);
    final Path bluePath = Path()
      ..moveTo(46.98, 24.55)
      ..cubicTo(46.98, 22.98, 46.83, 21.46, 46.6, 20)
      ..lineTo(24, 20)
      ..lineTo(24, 29.02)
      ..lineTo(36.94, 29.02)
      ..cubicTo(36.36, 31.98, 34.68, 34.5, 32.16, 36.2)
      ..lineTo(39.89, 42.2)
      ..cubicTo(44.4, 38.02, 46.98, 31.84, 46.98, 24.55)
      ..close();
    canvas.drawPath(bluePath, paint);

    // Yellow (Bottom-left curve)
    paint.color = color ?? const Color(0xFFFBBC05);
    final Path yellowPath = Path()
      ..moveTo(10.53, 28.59)
      ..cubicTo(10.05, 27.14, 9.77, 25.6, 9.77, 24)
      ..cubicTo(9.77, 22.4, 10.05, 20.86, 10.53, 19.41)
      ..lineTo(2.56, 13.22)
      ..cubicTo(0.92, 16.46, 0, 20.12, 0, 24)
      ..cubicTo(0, 27.88, 0.92, 31.54, 2.56, 34.78)
      ..lineTo(10.53, 28.59)
      ..close();
    canvas.drawPath(yellowPath, paint);

    // Green (Bottom arc)
    paint.color = color ?? const Color(0xFF34A853);
    final Path greenPath = Path()
      ..moveTo(24, 48)
      ..cubicTo(30.48, 48, 35.93, 45.87, 39.89, 42.19)
      ..lineTo(32.16, 36.19)
      ..cubicTo(30.01, 37.64, 27.24, 38.5, 24, 38.5)
      ..cubicTo(17.74, 38.5, 12.43, 34.28, 10.53, 28.59)
      ..lineTo(2.56, 34.78)
      ..cubicTo(6.51, 42.62, 14.62, 48, 24, 48)
      ..close();
    canvas.drawPath(greenPath, paint);
  }

  @override
  bool shouldRepaint(covariant GoogleLogoPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// A standalone Google Logo widget rendered at the specified size.
class GoogleLogo extends StatelessWidget {
  final double size;
  final Color? color;

  const GoogleLogo({super.key, this.size = 24, this.color});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: GoogleLogoPainter(color: color),
      ),
    );
  }
}

/// Full-width brand-styled pill button base for OAuth providers.
class SocialAuthPillButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final Widget icon;
  final String label;
  final Color backgroundColor;
  final Color foregroundColor;
  final Color borderColor;
  final bool isLoading;
  final Color loadingColor;
  final String semanticsLabel;
  final Key? buttonKey;

  const SocialAuthPillButton({
    super.key,
    required this.onPressed,
    required this.icon,
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
    this.borderColor = Colors.transparent,
    this.isLoading = false,
    required this.loadingColor,
    required this.semanticsLabel,
    this.buttonKey,
  });

  @override
  Widget build(BuildContext context) {
    final bool disabled = onPressed == null || isLoading;

    return Semantics(
      button: true,
      label: semanticsLabel,
      enabled: !disabled,
      child: OutlinedButton(
        key: buttonKey,
        onPressed: disabled ? null : onPressed,
        style: OutlinedButton.styleFrom(
          backgroundColor: backgroundColor,
          foregroundColor: foregroundColor,
          disabledBackgroundColor: backgroundColor,
          disabledForegroundColor: foregroundColor.withAlpha(140),
          overlayColor: const Color(0x14FFFFFF),
          minimumSize: const Size(double.infinity, AppButtons.ctaHeightPrimary),
          maximumSize: const Size(double.infinity, AppButtons.ctaHeightPrimary),
          tapTargetSize: MaterialTapTargetSize.padded,
          side: BorderSide(
            color: disabled ? borderColor.withAlpha(70) : borderColor,
            width: 1.0,
          ),
          shape: const StadiumBorder(),
          elevation: 0,
          padding: const EdgeInsets.symmetric(
            horizontal: AppButtons.ctaHorizontalPadding,
          ),
        ),
        child: isLoading
            ? SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.0,
                  valueColor: AlwaysStoppedAnimation<Color>(loadingColor),
                ),
              )
            : FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    icon,
                    const SizedBox(width: 10),
                    Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: GoogleFonts.plusJakartaSans(
                        color: foregroundColor,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// Full-width transparent outlined Google sign-in pill button.
class GoogleSignInButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final bool isLoading;

  const GoogleSignInButton({
    super.key,
    required this.onPressed,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    return SocialAuthPillButton(
      buttonKey: const Key('google_sign_in_button'),
      onPressed: onPressed,
      isLoading: isLoading,
      backgroundColor: Colors.transparent,
      foregroundColor: const Color(0xFFF9FAFA),
      borderColor: const Color(0x38FFFFFF),
      loadingColor: const Color(0xFFF9FAFA),
      semanticsLabel: 'Continue with Google',
      label: 'Continue with Google',
      icon: const GoogleLogo(size: 18, color: Color(0xFFF9FAFA)),
    );
  }
}

/// Full-width transparent outlined Apple sign-in pill button.
class AppleSignInButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final bool isLoading;

  const AppleSignInButton({
    super.key,
    required this.onPressed,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    return SocialAuthPillButton(
      buttonKey: const Key('apple_sign_in_button'),
      onPressed: onPressed,
      isLoading: isLoading,
      backgroundColor: Colors.transparent,
      foregroundColor: const Color(0xFFF9FAFA),
      borderColor: const Color(0x38FFFFFF),
      loadingColor: const Color(0xFFF9FAFA),
      semanticsLabel: 'Continue with Apple',
      label: 'Continue with Apple',
      icon: const Icon(
        AppIcons.apple,
        color: Color(0xFFF9FAFA),
        size: 20,
      ),
    );
  }
}

/// Stacked full-width Google and Apple sign-in buttons.
class SocialAuthButtons extends StatelessWidget {
  final VoidCallback? onGooglePressed;
  final VoidCallback? onApplePressed;
  final bool isGoogleLoading;
  final bool isAppleLoading;
  final bool isLoading;
  final double gap;

  const SocialAuthButtons({
    super.key,
    required this.onGooglePressed,
    required this.onApplePressed,
    this.isGoogleLoading = false,
    this.isAppleLoading = false,
    this.isLoading = false,
    this.gap = AppSpacing.spaceSm,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GoogleSignInButton(
          onPressed: isLoading ? null : onGooglePressed,
          isLoading: isGoogleLoading,
        ),
        SizedBox(height: gap),
        AppleSignInButton(
          onPressed: isLoading ? null : onApplePressed,
          isLoading: isAppleLoading,
        ),
      ],
    );
  }
}
