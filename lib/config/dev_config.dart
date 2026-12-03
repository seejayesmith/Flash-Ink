import 'package:flutter/foundation.dart';

/// Flag controlling whether developer bypass shortcuts (such as Skip buttons)
/// are rendered during development, QA, and local testing builds.
///
/// Release builds (`kReleaseMode == true`) are fail-closed by default even if
/// `--dart-define=IS_PRODUCTION=true` is omitted.
/// To also disable dev bypasses in debug/profile builds, pass:
/// `--dart-define=IS_PRODUCTION=true`.
const bool kIsProduction = bool.fromEnvironment('IS_PRODUCTION', defaultValue: false);
const bool kEnableDevBypass = !kReleaseMode && !kIsProduction;
