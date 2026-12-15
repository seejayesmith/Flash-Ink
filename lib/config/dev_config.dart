import 'package:flutter/foundation.dart';

/// Flag controlling whether developer bypass shortcuts (such as Skip buttons)
/// are rendered during development, QA, and local testing builds.
///
/// Release builds (`kReleaseMode == true`) are fail-closed by default even if
/// `--dart-define=IS_PRODUCTION=true` is omitted.
///
/// For internal QA / TestFlight builds that need the Skip buttons enabled in
/// release mode, explicitly opt in with:
/// `--dart-define=ALLOW_QA_SKIP=true`.
///
/// Production builds (`--dart-define=IS_PRODUCTION=true`) always disable dev
/// bypasses, even if `ALLOW_QA_SKIP=true` is also passed.
const bool kIsProduction = bool.fromEnvironment('IS_PRODUCTION', defaultValue: false);
const bool kAllowQaSkip = bool.fromEnvironment('ALLOW_QA_SKIP', defaultValue: false);
const bool kEnableDevBypass = (!kReleaseMode || kAllowQaSkip) && !kIsProduction;
