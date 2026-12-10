import 'dart:ui';
import 'package:flutter/material.dart';
import '../theme/app_radius.dart';
import '../theme/app_theme.dart';

/// Floating liquid-glass capsule pill for dismissing the iOS software keyboard.
class KeyboardDonePill extends StatelessWidget {
  /// Explicit key for the tappable pill hit target.
  final Key? buttonKey;

  /// Optional callback invoked after the keyboard focus is cleared.
  final VoidCallback? onPressed;

  /// Label displayed inside the pill. Defaults to `'Done'`.
  final String label;

  const KeyboardDonePill({
    super.key,
    this.buttonKey = const Key('scaffold_collapse_keyboard_button'),
    this.onPressed,
    this.label = 'Done',
  });

  void _handleTap(BuildContext context) {
    FocusManager.instance.primaryFocus?.unfocus();
    FocusScope.of(context).unfocus();
    onPressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final pillSurface = Container(
      decoration: BoxDecoration(
        borderRadius: AppBorderRadius.pill,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(90),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: AppBorderRadius.pill,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16.0, sigmaY: 16.0),
          child: Container(
            height: 40.0,
            padding: const EdgeInsets.symmetric(horizontal: 18.0),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xD91E2121),
              borderRadius: AppBorderRadius.pill,
              border: Border.all(
                color: AppTheme.glassBorderColor.withAlpha(140),
                width: 1.0,
              ),
            ),
            child: Text(
              label,
              style: const TextStyle(
                color: AppTheme.gold,
                fontSize: 15.0,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        key: buttonKey,
        behavior: HitTestBehavior.opaque,
        onTap: () => _handleTap(context),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48.0, minHeight: 48.0),
          child: Center(
            widthFactor: 1.0,
            heightFactor: 1.0,
            child: pillSurface,
          ),
        ),
      ),
    );
  }
}
