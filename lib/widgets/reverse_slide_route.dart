import 'package:flutter/material.dart';

/// A custom [PageRouteBuilder] that animates an incoming route from the left
/// (`Offset(-1.0, 0.0)` to `Offset.zero`).
///
/// Used when a back button must replace or reset the navigation stack (via
/// `pushReplacement` or `pushAndRemoveUntil`) so returning to an earlier
/// screen plays a reverse horizontal slide animation instead of sliding in
/// from the right like a forward push.
class ReverseSlidePageRoute<T> extends PageRouteBuilder<T> {
  final WidgetBuilder builder;

  ReverseSlidePageRoute({
    required this.builder,
    super.settings,
    super.transitionDuration = const Duration(milliseconds: 300),
    super.reverseTransitionDuration = const Duration(milliseconds: 300),
  }) : super(
          pageBuilder: (context, animation, secondaryAnimation) =>
              builder(context),
          transitionsBuilder:
              (context, animation, secondaryAnimation, child) {
            final primaryCurve = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            final secondaryCurve = CurvedAnimation(
              parent: secondaryAnimation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );

            return SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(-1.0, 0.0),
                end: Offset.zero,
              ).animate(primaryCurve),
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: Offset.zero,
                  end: const Offset(-0.33, 0.0),
                ).animate(secondaryCurve),
                child: child,
              ),
            );
          },
        );
}
