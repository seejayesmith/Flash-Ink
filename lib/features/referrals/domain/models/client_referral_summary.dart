import '../../../../models/user.dart';

/// Represents a single referred friend invite in the client referral ledger.
class ClientReferralInvite {
  final String id;
  final String inviteeLabel;
  final String initials;
  final String subtitle;
  final bool earnedCredit;
  final DateTime? createdAt;

  const ClientReferralInvite({
    required this.id,
    required this.inviteeLabel,
    required this.initials,
    required this.subtitle,
    required this.earnedCredit,
    this.createdAt,
  });

  ClientReferralInvite copyWith({
    String? id,
    String? inviteeLabel,
    String? initials,
    String? subtitle,
    bool? earnedCredit,
    DateTime? createdAt,
  }) {
    return ClientReferralInvite(
      id: id ?? this.id,
      inviteeLabel: inviteeLabel ?? this.inviteeLabel,
      initials: initials ?? this.initials,
      subtitle: subtitle ?? this.subtitle,
      earnedCredit: earnedCredit ?? this.earnedCredit,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}

/// Summary of a client's referral link, credit allowance, and invite history.
class ClientReferralSummary {
  final String referralCode;
  final String inviteUrl;
  final int freeBookingsRemaining;
  final List<ClientReferralInvite> invites;

  const ClientReferralSummary({
    required this.referralCode,
    required this.inviteUrl,
    required this.freeBookingsRemaining,
    this.invites = const [],
  });

  static final RegExp _referralCodePattern = RegExp(
    r'^[A-Z0-9][A-Z0-9_-]{3,23}$',
  );

  /// Derives a clean uppercase referral code such as `MAYA-84` from user identity fields.
  static String buildReferralCode({
    String? username,
    String? displayName,
    String? uid,
  }) {
    String cleanAlphaNum(String? value) {
      if (value == null) return '';
      return value
          .replaceAll('@', '')
          .replaceAll(RegExp(r'[^a-zA-Z0-9]'), '')
          .toUpperCase();
    }

    var prefix = cleanAlphaNum(username);
    if (prefix.isEmpty) {
      prefix = cleanAlphaNum(displayName);
    }
    if (prefix.isEmpty) {
      prefix = 'FLASH';
    }
    if (prefix.length > 8) {
      prefix = prefix.substring(0, 8);
    }

    final cleanUid = cleanAlphaNum(uid);
    final suffix = cleanUid.length >= 2
        ? cleanUid.substring(cleanUid.length - 2)
        : '84';

    return '$prefix-$suffix';
  }

  /// Builds the canonical shareable invite link for [code].
  static String buildInviteUrl(String code) {
    final normalized = code.trim().toLowerCase();
    return 'https://flash.ink/i/$normalized';
  }

  /// Validates and normalizes a user-entered referral code.
  ///
  /// Returns the normalized uppercase code when valid, or `null` if invalid.
  static String? validateReferralCodeFormat(String raw) {
    final normalized = raw.trim().toUpperCase();
    if (normalized.length < 4 || normalized.length > 24) {
      return null;
    }
    if (!_referralCodePattern.hasMatch(normalized)) {
      return null;
    }
    return normalized;
  }

  /// Computes the standard client platform fee in whole dollars, matching
  /// `functions/src/payments.ts` (`Math.round(depositCents * feePercent / 100) + feeFlatCents`).
  static int computeStandardPlatformFeeDollars({
    required int depositDollars,
    required double feePercent,
    required int feeFlatCents,
  }) {
    if (depositDollars <= 0) return 0;
    final safePercent = feePercent < 0 ? 0.0 : feePercent;
    final safeFlatCents = feeFlatCents < 0 ? 0 : feeFlatCents;
    final depositCents = depositDollars * 100;
    final totalFeeCents =
        (depositCents * (safePercent / 100)).round() + safeFlatCents;
    if (totalFeeCents <= 0) return 0;
    return (totalFeeCents / 100).round();
  }

  /// Builds a [ClientReferralSummary] from an optional [UserProfile] and invite ledger.
  factory ClientReferralSummary.fromUserProfile(
    UserProfile? profile, {
    List<ClientReferralInvite> invites = const [],
  }) {
    final code = buildReferralCode(
      username: profile?.username,
      displayName: profile?.displayName,
      uid: profile?.uid,
    );
    final rawCredits = profile?.freeBookingsRemaining ?? 2;
    return ClientReferralSummary(
      referralCode: code,
      inviteUrl: buildInviteUrl(code),
      freeBookingsRemaining: rawCredits < 0 ? 0 : rawCredits,
      invites: invites,
    );
  }

  ClientReferralSummary copyWith({
    String? referralCode,
    String? inviteUrl,
    int? freeBookingsRemaining,
    List<ClientReferralInvite>? invites,
  }) {
    return ClientReferralSummary(
      referralCode: referralCode ?? this.referralCode,
      inviteUrl: inviteUrl ?? this.inviteUrl,
      freeBookingsRemaining:
          freeBookingsRemaining ?? this.freeBookingsRemaining,
      invites: invites ?? this.invites,
    );
  }
}
