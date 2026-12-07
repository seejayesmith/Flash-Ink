import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Platform-adaptive toggle switch for Flash.Ink.
///
/// Renders a native iOS [CupertinoSwitch] on Apple platforms (using iOS system
/// green [AppTheme.switchActive] and charcoal [AppTheme.switchInactive]) and a
/// standard Material 3 [Switch] styled by the active [ColorScheme] on Android
/// and other platforms.
class FlashSwitch extends StatelessWidget {
  /// Whether this switch is turned on or off.
  final bool value;

  /// Called when the user toggles the switch.
  final ValueChanged<bool>? onChanged;

  /// Optional active track color override.
  /// Defaults to [AppTheme.switchActive] on Apple platforms and the Material 3
  /// theme's active track color on Android/other platforms.
  final Color? activeColor;

  /// Optional inactive track color override.
  /// Defaults to [AppTheme.switchInactive] on Apple platforms and the Material 3
  /// theme's inactive track color on Android/other platforms.
  final Color? trackColor;

  /// Optional drag start behavior.
  final DragStartBehavior dragStartBehavior;

  /// Optional accessibility label for screen readers.
  final String? semanticLabel;

  const FlashSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor,
    this.trackColor,
    this.dragStartBehavior = DragStartBehavior.start,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    final isApple =
        platform == TargetPlatform.iOS || platform == TargetPlatform.macOS;

    final Widget nativeSwitch = isApple
        ? CupertinoSwitch(
            value: value,
            onChanged: onChanged,
            activeTrackColor: activeColor ?? AppTheme.switchActive,
            inactiveTrackColor: trackColor ?? AppTheme.switchInactive,
            dragStartBehavior: dragStartBehavior,
          )
        : Switch(
            value: value,
            onChanged: onChanged,
            activeTrackColor: activeColor,
            inactiveTrackColor: trackColor,
            dragStartBehavior: dragStartBehavior,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          );

    return MergeSemantics(
      child: Semantics(
        label: semanticLabel,
        toggled: value,
        enabled: onChanged != null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onChanged != null ? () => onChanged!(!value) : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: 48.0,
              minHeight: 48.0,
            ),
            child: Center(
              widthFactor: 1.0,
              heightFactor: 1.0,
              child: nativeSwitch,
            ),
          ),
        ),
      ),
    );
  }
}
