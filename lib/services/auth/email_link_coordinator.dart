import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../screens/auth_routing.dart';
import '../../theme/app_buttons.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_underlined_field.dart';
import '../../widgets/flash_snack_bar.dart';
import '../auth_service.dart';
import 'auth_formatters.dart';
import 'email_link_auth_config.dart';
import 'email_link_storage.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Coordinates incoming Firebase Passwordless Email Links from cold-start and
/// foreground deep links across sign-in, guest upgrade, and re-authentication.
class EmailLinkCoordinator {
  static final EmailLinkCoordinator instance = EmailLinkCoordinator();

  EmailLinkCoordinator({this._authService});

  final StreamController<String> _reauthLinkController =
      StreamController<String>.broadcast();
  final StreamController<bool> _guestLinkController =
      StreamController<bool>.broadcast();

  /// Emits `true` while an incoming email link is actively being validated or
  /// completed so `SplashScreen` waits and the root app can display progress.
  final ValueNotifier<bool> isHandlingLink = ValueNotifier<bool>(false);

  GlobalKey<NavigatorState>? _navigatorKey;
  AuthService? _authService;
  StreamSubscription<Uri>? _linkSubscription;
  Completer<void>? _initialLinkCheckCompleter;
  bool _started = false;
  String? _lastHandledLink;
  int _activeReauthListeners = 0;
  int _activeGuestListeners = 0;

  /// Broadcasts incoming email links intended for an active re-authentication sheet.
  Stream<String> get onReauthLinkReceived => _reauthLinkController.stream;

  /// Broadcasts `true` when an active guest prompt's email-link upgrade finishes.
  Stream<bool> get onGuestLinkCompleted => _guestLinkController.stream;

  void registerReauthListener() {
    _activeReauthListeners++;
  }

  void unregisterReauthListener() {
    if (_activeReauthListeners > 0) {
      _activeReauthListeners--;
    }
  }

  void registerGuestListener() {
    _activeGuestListeners++;
  }

  void unregisterGuestListener() {
    if (_activeGuestListeners > 0) {
      _activeGuestListeners--;
    }
  }

  /// Waits for any in-flight cold-start initial link check to complete.
  Future<void> waitForInitialLinkIfPending() async {
    final completer = _initialLinkCheckCompleter;
    if (completer == null || completer.isCompleted) return;
    await completer.future;
  }

  /// Starts listening for initial and live incoming deep links.
  Future<void> start({
    required GlobalKey<NavigatorState> navigatorKey,
    AuthService? authService,
    AppLinks? appLinks,
  }) async {
    if (_started && identical(_navigatorKey, navigatorKey)) {
      return;
    }
    await _linkSubscription?.cancel();
    _linkSubscription = null;

    _navigatorKey = navigatorKey;
    _authService = authService ?? _authService;
    _started = true;

    final links = appLinks ?? AppLinks();
    final completer = Completer<void>();
    _initialLinkCheckCompleter = completer;

    try {
      final initialUri = await links.getInitialLink();
      if (initialUri != null) {
        await handleIncomingUri(initialUri);
      }
    } catch (_) {
      // Ignore platform channel failures in unsupported/test environments.
    } finally {
      if (!completer.isCompleted) {
        completer.complete();
      }
    }

    try {
      _linkSubscription = links.uriLinkStream.listen(
        (uri) {
          unawaited(handleIncomingUri(uri));
        },
        onError: (_) {},
      );
    } catch (_) {}
  }

  /// Stops active stream subscriptions without closing broadcast controllers.
  Future<void> stop() async {
    await _linkSubscription?.cancel();
    _linkSubscription = null;
    _started = false;
  }

  String? _sanitizeRole(String? rawRole) {
    final normalized = rawRole?.trim().toLowerCase();
    if (normalized == 'client' || normalized == 'artist') {
      return normalized;
    }
    return null;
  }

  /// Extracts a validated `role` (`'client'` or `'artist'`) from [pending],
  /// direct query params, or Firebase's nested `continueUrl` query parameter.
  String? _resolveRole(Uri uri, PendingEmailLinkState? pending) {
    final pendingRole = _sanitizeRole(pending?.role);
    if (pendingRole != null) {
      return pendingRole;
    }
    final directRole = _sanitizeRole(uri.queryParameters['role']);
    if (directRole != null) {
      return directRole;
    }
    final continueUrlRaw = uri.queryParameters['continueUrl'];
    if (continueUrlRaw != null && continueUrlRaw.isNotEmpty) {
      final continueUri = Uri.tryParse(continueUrlRaw);
      final nestedRole = _sanitizeRole(continueUri?.queryParameters['role']);
      if (nestedRole != null) {
        return nestedRole;
      }
    }
    return null;
  }

  /// Unwraps browser-handoff `flashapp://auth-link?link=...` deep links back
  /// into the underlying Firebase Email Link HTTPS URL if and only if the target
  /// URL points to an allowlisted project host.
  String _unwrapEmailLink(Uri uri) {
    if (uri.scheme == 'flashapp' && uri.host == 'auth-link') {
      final wrappedLink = uri.queryParameters['link']?.trim();
      if (wrappedLink == null || wrappedLink.isEmpty) return '';
      final wrappedUri = Uri.tryParse(wrappedLink);
      if (wrappedUri == null ||
          !EmailLinkAuthConfig.isTrustedEmailLinkUri(wrappedUri)) {
        return '';
      }
      return wrappedLink;
    }
    if (!EmailLinkAuthConfig.isTrustedEmailLinkUri(uri)) {
      return '';
    }
    return uri.toString().trim();
  }

  Future<BuildContext?> _resolveNavigatorContext() async {
    final navKey = _navigatorKey;
    if (navKey == null) return null;
    if (navKey.currentContext == null) {
      try {
        await WidgetsBinding.instance.endOfFrame
            .timeout(const Duration(milliseconds: 300), onTimeout: () {});
      } catch (_) {}
    }
    return navKey.currentContext;
  }

  /// Processes an incoming [uri]. Returns `true` if it was recognized and
  /// handled as a Firebase Email Link.
  Future<bool> handleIncomingUri(
    Uri uri, {
    AuthService? authServiceOverride,
  }) async {
    final link = _unwrapEmailLink(uri);
    if (link.isEmpty || _lastHandledLink == link) {
      return false;
    }

    final auth = authServiceOverride ?? _authService ?? AuthService();
    if (!auth.isSignInWithEmailLink(link)) {
      return false;
    }

    _lastHandledLink = link;
    isHandlingLink.value = true;

    try {
      final effectiveUri = Uri.tryParse(link) ?? uri;
      final pending = await EmailLinkStorage.readPendingEmailLink();
      final role = _resolveRole(effectiveUri, pending);

      if (_activeReauthListeners > 0 ||
          (pending?.intent == 'reauth' && _reauthLinkController.hasListener)) {
        if (!_reauthLinkController.isClosed) {
          _reauthLinkController.add(link);
        }
        return true;
      }

      if (pending?.intent == 'reauth') {
        final currentUser = auth.currentUser;
        final reauthEmail =
            currentUser?.email?.trim().isNotEmpty == true
                ? currentUser!.email!.trim()
                : pending?.email.trim();
        if (currentUser != null &&
            reauthEmail != null &&
            reauthEmail.isNotEmpty) {
          await auth.reauthenticateWithEmailLink(
            email: reauthEmail,
            emailLink: link,
          );
          await EmailLinkStorage.clearPendingEmailLink();
          final ctx = await _resolveNavigatorContext();
          if (ctx != null && ctx.mounted) {
            FlashSnackBar.showSuccess(
              ctx,
              'Identity verified! Please retry your account action.',
            );
          }
          return true;
        }
        await EmailLinkStorage.clearPendingEmailLink();
        _lastHandledLink = null;
        return false;
      }

      String? email = pending?.email.trim();
      if (email == null || email.isEmpty) {
        email = await _promptForEmailIfNeeded();
      }

      if (email == null || email.trim().isEmpty) {
        _lastHandledLink = null;
        return false;
      }

      final credential = await auth.completeSignInWithEmailLink(
        email: email.trim(),
        emailLink: link,
        role: role,
      );

      if (_activeGuestListeners > 0) {
        if (!_guestLinkController.isClosed) {
          _guestLinkController.add(true);
        }
        return true;
      }

      final ctx = await _resolveNavigatorContext();
      if (ctx != null && ctx.mounted && credential.user != null) {
        await AuthRouting.routeUserAfterAuth(
          ctx,
          credential.user!,
          defaultRole: role,
          authService: auth,
          bypassEmailVerification: true,
        );
      }
      return true;
    } catch (e) {
      _lastHandledLink = null;
      final ctx = await _resolveNavigatorContext();
      if (ctx != null && ctx.mounted) {
        FlashSnackBar.showError(
          ctx,
          e.toString().replaceFirst('Exception: ', ''),
        );
      }
      return false;
    } finally {
      isHandlingLink.value = false;
    }
  }

  Future<String?> _promptForEmailIfNeeded() async {
    final ctx = await _resolveNavigatorContext();
    if (ctx == null || !ctx.mounted) return null;

    return showDialog<String>(
      context: ctx,
      barrierDismissible: true,
      builder: (_) => const _CrossDeviceEmailPromptDialog(),
    );
  }

  @visibleForTesting
  void emitTestReauthLink(String link) {
    if (!_reauthLinkController.isClosed) {
      _reauthLinkController.add(link);
    }
  }

  @visibleForTesting
  Future<void> resetForTest() async {
    await stop();
    if (_initialLinkCheckCompleter != null &&
        !_initialLinkCheckCompleter!.isCompleted) {
      _initialLinkCheckCompleter!.complete();
    }
    _initialLinkCheckCompleter = null;
    _navigatorKey = null;
    _authService = null;
    _lastHandledLink = null;
    _activeReauthListeners = 0;
    _activeGuestListeners = 0;
    isHandlingLink.value = false;
    await EmailLinkStorage.clearPendingEmailLink();
  }
}

class _CrossDeviceEmailPromptDialog extends StatefulWidget {
  const _CrossDeviceEmailPromptDialog();

  @override
  State<_CrossDeviceEmailPromptDialog> createState() =>
      _CrossDeviceEmailPromptDialogState();
}

class _CrossDeviceEmailPromptDialogState
    extends State<_CrossDeviceEmailPromptDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _emailController = TextEditingController();

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(_emailController.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppTheme.onyxSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.radiusLg),
        side: const BorderSide(color: AppTheme.goldBorder, width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.spaceLg),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Confirm Your Email',
                style: GoogleFonts.plusJakartaSans(
                  color: AppTheme.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              AppGaps.gapXs,
              Text(
                'Enter the email address that received this sign-in link to finish signing in.',
                style: GoogleFonts.plusJakartaSans(
                  color: AppTheme.navInactive,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
              AppGaps.gapMd,
              AppUnderlinedTextField(
                key: const Key('cross_device_email_prompt_field'),
                label: 'Email Address',
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                hintText: 'you@example.com',
                prefixIcon: AppIcons.email,
                validator: (value) {
                  final trimmed = value?.trim() ?? '';
                  if (trimmed.isEmpty ||
                      !AuthFormatters.recoveryEmailPattern.hasMatch(trimmed)) {
                    return 'Enter a valid email address';
                  }
                  return null;
                },
              ),
              AppGaps.gapLg,
              AppButtons.primaryCTA(
                key: const Key('cross_device_email_confirm_button'),
                text: 'Complete Sign In',
                onPressed: _submit,
              ),
              AppGaps.gapXs,
              Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(
                    'Cancel',
                    style: GoogleFonts.plusJakartaSans(
                      color: AppTheme.navInactive,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
