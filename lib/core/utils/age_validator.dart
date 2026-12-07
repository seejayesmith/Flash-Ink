/// Pure date-of-birth parsing, calendar validation, and 18+ age calculation.
///
/// Kept free of Flutter/Firebase dependencies so both UI screens and unit tests
/// can validate dates deterministically against any reference clock.
class AgeValidator {
  AgeValidator._();

  /// Minimum legal age required to use Flash.Ink.
  static const int minimumAgeYears = 18;

  /// Maximum plausible age accepted to catch obvious year typos (e.g., 1800).
  static const int maximumAgeYears = 120;

  /// Validates raw `MM`, `DD`, and `YYYY` inputs from the segmented DOB fields.
  ///
  /// Returns a [DobValidationResult] indicating whether the date is a valid
  /// calendar date, whether the person is at least [minimumAgeYears] old,
  /// and any user-facing validation error message.
  static DobValidationResult validateSegments({
    required String monthText,
    required String dayText,
    required String yearText,
    DateTime? now,
  }) {
    final trimmedMonth = monthText.trim();
    final trimmedDay = dayText.trim();
    final trimmedYear = yearText.trim();

    if (trimmedMonth.isEmpty || trimmedDay.isEmpty || trimmedYear.isEmpty) {
      return const DobValidationResult.invalid(
        'Enter your full date of birth (MM / DD / YYYY).',
      );
    }

    if (trimmedYear.length != 4) {
      return const DobValidationResult.invalid(
        'Enter a 4-digit birth year (for example, 1998).',
      );
    }

    final month = int.tryParse(trimmedMonth);
    final day = int.tryParse(trimmedDay);
    final year = int.tryParse(trimmedYear);

    if (month == null || day == null || year == null) {
      return const DobValidationResult.invalid(
        'Date of birth must contain numbers only.',
      );
    }

    if (month < 1 || month > 12) {
      return const DobValidationResult.invalid(
        'Enter a valid month between 01 and 12.',
      );
    }

    if (day < 1 || day > 31) {
      return const DobValidationResult.invalid(
        'Enter a valid day between 01 and 31.',
      );
    }

    // Construct DateTime and verify Dart did not roll over an invalid calendar
    // date (such as Feb 30 -> Mar 2 or Apr 31 -> May 1).
    final candidate = DateTime(year, month, day);
    if (candidate.year != year ||
        candidate.month != month ||
        candidate.day != day) {
      return const DobValidationResult.invalid(
        'That calendar date does not exist. Check the month and day.',
      );
    }

    final reference = _dateOnly(now ?? DateTime.now());
    final birthDate = _dateOnly(candidate);

    if (birthDate.isAfter(reference)) {
      return const DobValidationResult.invalid(
        'Date of birth cannot be in the future.',
      );
    }

    final age = calculateAge(birthDate, now: reference);
    if (age > maximumAgeYears) {
      return const DobValidationResult.invalid(
        'Enter a valid birth year.',
      );
    }

    return DobValidationResult.valid(
      birthDate: birthDate,
      ageYears: age,
      isAdult: age >= minimumAgeYears,
    );
  }

  /// Calculates exact chronological age in completed years as of [now].
  static int calculateAge(DateTime birthDate, {DateTime? now}) {
    final reference = _dateOnly(now ?? DateTime.now());
    final birth = _dateOnly(birthDate);

    int age = reference.year - birth.year;
    final hasHadBirthdayThisYear = reference.month > birth.month ||
        (reference.month == birth.month && reference.day >= birth.day);
    if (!hasHadBirthdayThisYear) {
      age -= 1;
    }
    return age;
  }

  /// Formats a [DateTime] into canonical ISO-8601 date format (`YYYY-MM-DD`).
  static String formatIsoDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Formats a [DateTime] into an unmistakable human-readable date
  /// (for example, `April 19, 2016`) for confirmation prompts.
  static String formatReadableDate(DateTime date) {
    const months = <String>[
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return '${months[date.month - 1]} ${date.day}, ${date.year}';
  }

  /// Parses an ISO `YYYY-MM-DD` string strictly into a local date-only [DateTime].
  static DateTime? parseIsoDate(String? raw) {
    if (raw == null) return null;
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(raw.trim());
    if (match == null) return null;
    final year = int.tryParse(match.group(1)!);
    final month = int.tryParse(match.group(2)!);
    final day = int.tryParse(match.group(3)!);
    if (year == null || month == null || day == null) return null;
    final dt = DateTime(year, month, day);
    if (dt.year != year || dt.month != month || dt.day != day) return null;
    return dt;
  }

  static DateTime _dateOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);
}

/// Result of validating a user's entered date of birth.
class DobValidationResult {
  final bool isValidFormat;
  final bool isAdult;
  final DateTime? birthDate;
  final int? ageYears;
  final String? errorMessage;

  const DobValidationResult._({
    required this.isValidFormat,
    required this.isAdult,
    this.birthDate,
    this.ageYears,
    this.errorMessage,
  });

  const DobValidationResult.invalid(String message)
      : this._(
          isValidFormat: false,
          isAdult: false,
          errorMessage: message,
        );

  const DobValidationResult.valid({
    required DateTime birthDate,
    required int ageYears,
    required bool isAdult,
  }) : this._(
          isValidFormat: true,
          isAdult: isAdult,
          birthDate: birthDate,
          ageYears: ageYears,
        );

  String? get isoDate =>
      birthDate != null ? AgeValidator.formatIsoDate(birthDate!) : null;
}
