import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Builds [ActionCodeSettings] for passwordless Firebase Email Link sign-in
/// and re-authentication across iOS and Android.
class EmailLinkAuthConfig {
  const EmailLinkAuthConfig._();

  static const String defaultAuthDomain = 'flash-ink-app.firebaseapp.com';
  static const String defaultContinueUrl =
      'https://flash-ink-app.firebaseapp.com/finishSignIn';
  static const String iosBundleId = 'com.seejaye.flashInk';
  static const String androidPackageName = 'com.seejaye.flash_ink';
  static const String androidMinimumVersion = '1';

  static String? _readEnv(String key) {
    try {
      if (!dotenv.isInitialized) return null;
      final value = dotenv.env[key]?.trim();
      return (value == null || value.isEmpty) ? null : value;
    } catch (_) {
      return null;
    }
  }

  /// Resolves the continue/state URL from `.env` or falls back to
  /// [defaultContinueUrl].
  static String get continueUrl =>
      _readEnv('EMAIL_LINK_CONTINUE_URL') ?? defaultContinueUrl;

  /// Resolves an optional custom Firebase Hosting link domain from `.env`.
  ///
  /// Returns `null` when unset so Firebase automatically uses the project's
  /// default domain (`flash-ink-app.firebaseapp.com`).
  static String? get customLinkDomain => _readEnv('EMAIL_LINK_DOMAIN');

  /// Hostnames trusted to originate or wrap Flash.Ink email sign-in links.
  static Set<String> get allowedHosts {
    final hosts = <String>{
      defaultAuthDomain,
      'flash-ink-app.web.app',
    };
    final continueHost = Uri.tryParse(continueUrl)?.host.trim().toLowerCase();
    if (continueHost != null && continueHost.isNotEmpty) {
      hosts.add(continueHost);
    }
    final customDomain = customLinkDomain?.trim().toLowerCase();
    if (customDomain != null && customDomain.isNotEmpty) {
      hosts.add(customDomain);
    }
    return hosts;
  }

  /// Returns whether [uri] is an HTTPS URL pointing to a trusted project host.
  static bool isTrustedEmailLinkUri(Uri uri) {
    return uri.scheme == 'https' &&
        allowedHosts.contains(uri.host.trim().toLowerCase());
  }

  /// Constructs [ActionCodeSettings] with `handleCodeInApp: true`, platform app
  /// identifiers, and optional role state encoded in [continueUrl].
  static ActionCodeSettings buildActionCodeSettings({String? role}) {
    final baseUri = Uri.parse(continueUrl);
    final cleanRole = role?.trim();
    final urlWithState = (cleanRole != null && cleanRole.isNotEmpty)
        ? baseUri.replace(
            queryParameters: {
              ...baseUri.queryParameters,
              'role': cleanRole,
            },
          ).toString()
        : baseUri.toString();

    return ActionCodeSettings(
      url: urlWithState,
      handleCodeInApp: true,
      iOSBundleId: iosBundleId,
      androidPackageName: androidPackageName,
      androidInstallApp: true,
      androidMinimumVersion: androidMinimumVersion,
      linkDomain: customLinkDomain,
    );
  }
}
