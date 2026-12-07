import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persisted metadata for an in-flight passwordless Email Link request so the
/// app can complete sign-in, guest upgrade, or re-authentication when the user
/// taps the link in their inbox.
class PendingEmailLinkState {
  final String email;
  final String? role;
  final String intent;

  const PendingEmailLinkState({
    required this.email,
    this.role,
    this.intent = 'signIn',
  });
}

/// Persists pending email-link metadata in [SharedPreferences] with an in-memory
/// fallback for headless unit/widget test environments.
class EmailLinkStorage {
  const EmailLinkStorage._();

  static const String _emailKey = 'flash_ink_pending_email_link_email';
  static const String _roleKey = 'flash_ink_pending_email_link_role';
  static const String _intentKey = 'flash_ink_pending_email_link_intent';

  static final Map<String, String> _memoryFallback = <String, String>{};

  static Future<void> savePendingEmailLink({
    required String email,
    String? role,
    String intent = 'signIn',
  }) async {
    final cleanEmail = email.trim();
    final cleanRole = role?.trim();
    final cleanIntent = intent.trim().isEmpty ? 'signIn' : intent.trim();

    _memoryFallback[_emailKey] = cleanEmail;
    _memoryFallback[_intentKey] = cleanIntent;
    if (cleanRole != null && cleanRole.isNotEmpty) {
      _memoryFallback[_roleKey] = cleanRole;
    } else {
      _memoryFallback.remove(_roleKey);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_emailKey, cleanEmail);
      await prefs.setString(_intentKey, cleanIntent);
      if (cleanRole != null && cleanRole.isNotEmpty) {
        await prefs.setString(_roleKey, cleanRole);
      } else {
        await prefs.remove(_roleKey);
      }
    } catch (_) {
      // Fallback map already updated for test / unsupported environments.
    }
  }

  static Future<PendingEmailLinkState?> readPendingEmailLink() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final email = prefs.getString(_emailKey)?.trim();
      if (email == null || email.isEmpty) {
        return _readFromMemory();
      }
      final role = prefs.getString(_roleKey)?.trim();
      final intent = prefs.getString(_intentKey)?.trim();
      return PendingEmailLinkState(
        email: email,
        role: (role == null || role.isEmpty) ? null : role,
        intent: (intent == null || intent.isEmpty) ? 'signIn' : intent,
      );
    } catch (_) {
      return _readFromMemory();
    }
  }

  static PendingEmailLinkState? _readFromMemory() {
    final email = _memoryFallback[_emailKey]?.trim();
    if (email == null || email.isEmpty) return null;
    final role = _memoryFallback[_roleKey]?.trim();
    final intent = _memoryFallback[_intentKey]?.trim();
    return PendingEmailLinkState(
      email: email,
      role: (role == null || role.isEmpty) ? null : role,
      intent: (intent == null || intent.isEmpty) ? 'signIn' : intent,
    );
  }

  static Future<void> clearPendingEmailLink() async {
    _memoryFallback.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_emailKey);
      await prefs.remove(_roleKey);
      await prefs.remove(_intentKey);
    } catch (_) {}
  }

  @visibleForTesting
  static Future<void> resetForTest() => clearPendingEmailLink();
}
