import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../theme/app_radius.dart';
import '../theme/app_theme.dart';

/// A custom [PageRouteBuilder] that implements a true container-transform
/// transition: the tapped card ([sourceChild]) physically expands from its
/// exact on-screen [sourceRect] into the full-screen destination [page],
/// cross-morphing its contents, corner radius, surface color, and border.
///
/// On pop, the destination screen smoothly collapses and cross-fades back into
/// the exact card position on the underlying feed.
///
/// Respects system Reduced Motion preferences ([MediaQuery.disableAnimationsOf])
/// by falling back to a simple fade transition when animations are disabled.
class CardExpandPageRoute<T> extends PageRouteBuilder<T> {
  final Widget page;
  final Rect? sourceRect;

  /// Optional non-interactive copy of the tapped card rendered inside the
  /// expanding container so the card itself visibly stretches open and
  /// cross-fades into [page].
  final Widget? sourceChild;
  final double sourceBorderRadius;
  final Color sourceColor;
  final Color destinationColor;
  final Color sourceBorderColor;
  final double sourceBorderWidth;

  CardExpandPageRoute({
    required this.page,
    this.sourceRect,
    this.sourceChild,
    this.sourceBorderRadius = AppRadius.radiusLg,
    this.sourceColor = const Color(0xFF171A1A),
    this.destinationColor = AppTheme.onyxBackground,
    this.sourceBorderColor = const Color(0xFF38352A),
    this.sourceBorderWidth = 1.5,
    super.settings,
    super.transitionDuration = const Duration(milliseconds: 480),
    super.reverseTransitionDuration = const Duration(milliseconds: 380),
  }) : super(
          pageBuilder: (context, animation, secondaryAnimation) => page,
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            if (MediaQuery.disableAnimationsOf(context)) {
              return FadeTransition(
                opacity: animation,
                child: child,
              );
            }

            // Emphasized deceleration: crisp initial pop off the feed,
            // then a silky glide into full screen.
            final containerCurve = CurvedAnimation(
              parent: animation,
              curve: const Cubic(0.20, 0.90, 0.28, 1.0),
              reverseCurve: const Cubic(0.40, 0.0, 0.20, 1.0),
            );

            // Source card stays 100% opaque at t=0 for a pixel-identical
            // handoff, then dissolves smoothly during the first ~40% of expansion.
            final sourceFadeOut = CurvedAnimation(
              parent: animation,
              curve: const Interval(0.04, 0.40, curve: Curves.easeOut),
              reverseCurve: const Interval(0.55, 0.94, curve: Curves.easeIn),
            );

            // Destination profile cross-fades in cleanly as the card opens.
            final destinationFadeIn = CurvedAnimation(
              parent: animation,
              curve: const Interval(0.18, 0.68, curve: Curves.easeOut),
              reverseCurve: const Interval(0.28, 0.80, curve: Curves.easeIn),
            );

            // Soft backdrop scrim dims the underlying feed as the card lifts.
            final scrimFade = CurvedAnimation(
              parent: animation,
              curve: const Interval(0.0, 0.60, curve: Curves.easeOut),
              reverseCurve: const Interval(0.35, 1.0, curve: Curves.easeIn),
            );

            return LayoutBuilder(
              builder: (context, constraints) {
                final screenSize = constraints.biggest;
                final targetRect = Offset.zero & screenSize;
                final effectiveSourceRect = _resolveSourceRect(
                  sourceRect,
                  screenSize,
                );

                final rectTween = RectTween(
                  begin: effectiveSourceRect,
                  end: targetRect,
                );

                return AnimatedBuilder(
                  animation: animation,
                  builder: (context, destinationChild) {
                    final progress = containerCurve.value.clamp(0.0, 1.0);
                    final currentRect =
                        rectTween.evaluate(containerCurve) ?? targetRect;
                    final currentRadius =
                        lerpDouble(sourceBorderRadius, 0.0, progress) ?? 0.0;
                    final surfaceColor = Color.lerp(
                          sourceColor,
                          destinationColor,
                          progress,
                        ) ??
                        destinationColor;

                    final borderOpacity = (1.0 - progress * 1.35).clamp(0.0, 1.0);
                    final borderAlpha = (borderOpacity * 255).round();

                    // Lift shadow slightly early in the expansion, then flatten
                    // to zero as the card fills the full screen.
                    final shadowFade = (1.0 - progress).clamp(0.0, 1.0);
                    final destScale = screenSize.width > 0
                        ? (currentRect.width / screenSize.width).clamp(0.5, 1.0)
                        : 1.0;
                    final sourceScale = effectiveSourceRect.width > 0
                        ? (currentRect.width / effectiveSourceRect.width)
                            .clamp(0.85, 1.35)
                        : 1.0;

                    final sourceOpacity =
                        (1.0 - sourceFadeOut.value).clamp(0.0, 1.0);
                    final destOpacity =
                        destinationFadeIn.value.clamp(0.0, 1.0);

                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        // Subtle dimming scrim over the feed as the card expands
                        IgnorePointer(
                          child: ColoredBox(
                            color: Colors.black.withAlpha(
                              (scrimFade.value * 165).round().clamp(0, 255),
                            ),
                          ),
                        ),
                        // Expanding rounded card container morphing into full screen
                        Positioned.fromRect(
                          rect: currentRect,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: surfaceColor,
                              borderRadius:
                                  BorderRadius.circular(currentRadius),
                              boxShadow: shadowFade > 0.01
                                  ? [
                                      BoxShadow(
                                        color: Colors.black.withAlpha(
                                          (shadowFade * 185)
                                              .round()
                                              .clamp(0, 255),
                                        ),
                                        blurRadius:
                                            lerpDouble(24.0, 0.0, progress) ??
                                                0.0,
                                        spreadRadius:
                                            lerpDouble(2.0, 0.0, progress) ??
                                                0.0,
                                        offset: Offset(
                                          0,
                                          lerpDouble(10.0, 0.0, progress) ??
                                              0.0,
                                        ),
                                      ),
                                    ]
                                  : null,
                            ),
                            child: ClipRRect(
                              borderRadius:
                                  BorderRadius.circular(currentRadius),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  // 1. Destination profile scaled to match the expanding card width
                                  if (destOpacity > 0.001)
                                    OverflowBox(
                                      minWidth: screenSize.width,
                                      maxWidth: screenSize.width,
                                      minHeight: screenSize.height,
                                      maxHeight: screenSize.height,
                                      alignment: Alignment.topCenter,
                                      child: Transform.scale(
                                        scale: destScale,
                                        alignment: Alignment.topCenter,
                                        child: Opacity(
                                          opacity: destOpacity,
                                          child: destinationChild,
                                        ),
                                      ),
                                    ),

                                  // 2. Live card snapshot stretching smoothly and fading out
                                  if (sourceChild != null &&
                                      sourceOpacity > 0.001)
                                    IgnorePointer(
                                      child: OverflowBox(
                                        minWidth: effectiveSourceRect.width,
                                        maxWidth: effectiveSourceRect.width,
                                        minHeight: effectiveSourceRect.height,
                                        maxHeight: effectiveSourceRect.height,
                                        alignment: Alignment.topCenter,
                                        child: Transform.scale(
                                          scale: sourceScale,
                                          alignment: Alignment.topCenter,
                                          child: Opacity(
                                            opacity: sourceOpacity,
                                            child: sourceChild,
                                          ),
                                        ),
                                      ),
                                    ),

                                  // 3. Single crisp brass border that dissolves as the card reaches full screen
                                  if (borderAlpha > 0 && sourceBorderWidth > 0)
                                    IgnorePointer(
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(
                                            currentRadius,
                                          ),
                                          border: Border.all(
                                            color: sourceBorderColor
                                                .withAlpha(borderAlpha),
                                            width: sourceBorderWidth,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                  child: child,
                );
              },
            );
          },
        );

  /// Safely measures the global screen-space [Rect] of the widget associated
  /// with [context], returning `null` if it is not yet laid out.
  static Rect? rectFromContext(BuildContext? context) {
    if (context == null) return null;
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    final size = renderObject.size;
    if (size.isEmpty) return null;
    final topLeft = renderObject.localToGlobal(Offset.zero);
    return topLeft & size;
  }

  static Rect _resolveSourceRect(Rect? rect, Size screenSize) {
    if (rect != null &&
        rect.width > 0 &&
        rect.height > 0 &&
        rect.isFinite) {
      return rect;
    }
    // Graceful centered fallback if a source rect couldn't be measured
    final fallbackWidth = (screenSize.width - 32).clamp(0.0, screenSize.width);
    final fallbackHeight =
        (screenSize.height * 0.65).clamp(0.0, screenSize.height);
    return Rect.fromCenter(
      center: Offset(screenSize.width / 2, screenSize.height / 2),
      width: fallbackWidth,
      height: fallbackHeight,
    );
  }
}
