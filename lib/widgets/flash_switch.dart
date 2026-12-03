import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import '../theme/app_theme.dart';

/// Standardized toggle switch for Flash.Ink reflecting the iOS Cupertino design
/// with a vibrant green active track ([AppTheme.switchActive], #34C759), dark charcoal
/// inactive track ([AppTheme.switchInactive], #39393D), and a smooth white thumb.
class FlashSwitch extends StatelessWidget {
  /// Whether this switch is turned on or off.
  final bool value;

  /// Called when the user toggles the switch.
  final ValueChanged<bool>? onChanged;

  /// Optional active track color override; defaults to [AppTheme.switchActive].
  final Color? activeColor;

  /// Optional inactive track color override; defaults to [AppTheme.switchInactive].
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
              child: CupertinoSwitch(
                value: value,
                onChanged: onChanged,
                activeTrackColor: activeColor ?? AppTheme.switchActive,
                inactiveTrackColor: trackColor ?? AppTheme.switchInactive,
                dragStartBehavior: dragStartBehavior,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
