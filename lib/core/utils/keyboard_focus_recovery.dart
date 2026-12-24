import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Coordinates Flutter focus and native iOS key-window recovery around
/// full-screen or modal native UIKit/Android sheets (such as Stripe
/// PaymentSheet and native Calendar event editors).
///
/// On iOS (especially under UIScene / FlutterSceneDelegate), dismissing a
/// native modal view controller that hosted native text inputs can leave
/// Flutter's underlying window or responder chain out of sync, causing
/// subsequent taps on Flutter [TextField]s to fail to bring up the software
/// keyboard.
class KeyboardFocusRecovery {
  KeyboardFocusRecovery._();

  static const MethodChannel _channel = MethodChannel('flash_ink/window_focus');

  @visibleForTesting
  static Future<void> Function(String method)? debugInvokeChannel;

  @visibleForTesting
  static bool? debugIsIOSOverride;

  @visibleForTesting
  static void resetDebugOverrides() {
    debugInvokeChannel = null;
    debugIsIOSOverride = null;
  }

  static bool get _isIOS =>
      debugIsIOSOverride ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  /// Clears any active Flutter text-input focus right before presenting a
  /// native modal sheet so Flutter's input connection is cleanly detached.
  static void prepareForNativeModal() {
    final primaryFocus = FocusManager.instance.primaryFocus;
    if (primaryFocus != null && primaryFocus.hasPrimaryFocus) {
      primaryFocus.unfocus();
    }
  }

  /// Resets stale focus state and restores key-window readiness on iOS right
  /// after a native modal sheet (e.g. Stripe PaymentSheet or Calendar sheet)
  /// finishes or is dismissed.
  static Future<void> recoverAfterNativeModal() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (!_isIOS) return;
    await _invokeNative('restoreKeyWindow');
  }

  /// Ensures the iOS Flutter window is the active key window before a
  /// [TextField] requests the software keyboard.
  static Future<void> ensureWindowReadyForInput() async {
    if (!_isIOS) return;
    await _invokeNative('ensureKeyWindow');
  }

  static Future<void> _invokeNative(String method) async {
    if (debugInvokeChannel != null) {
      await debugInvokeChannel!(method);
      return;
    }
    try {
      await _channel.invokeMethod<void>(method);
    } on MissingPluginException {
      // Expected in unit/widget tests or platforms without the native handler.
    } catch (_) {
      // Never block UI input flows on platform channel errors.
    }
  }
}
