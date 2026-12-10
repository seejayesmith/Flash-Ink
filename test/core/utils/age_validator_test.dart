import 'package:flutter_test/flutter_test.dart';
import 'package:flash_ink/core/utils/age_validator.dart';

void main() {
  final fixedToday = DateTime(2026, 12, 5);

  group('AgeValidator.validateSegments', () {
    test('accepts adult born well over 18 years ago', () {
      final result = AgeValidator.validateSegments(
        monthText: '04',
        dayText: '19',
        yearText: '1998',
        now: fixedToday,
      );

      expect(result.isValidFormat, isTrue);
      expect(result.isAdult, isTrue);
      expect(result.ageYears, 28);
      expect(result.isoDate, '1998-04-19');
      expect(result.errorMessage, isNull);
    });

    test('accepts user turning exactly 18 today', () {
      final result = AgeValidator.validateSegments(
        monthText: '12',
        dayText: '05',
        yearText: '2008',
        now: fixedToday,
      );

      expect(result.isValidFormat, isTrue);
      expect(result.isAdult, isTrue);
      expect(result.ageYears, 18);
    });

    test('denies user turning 18 tomorrow (17 years old today)', () {
      final result = AgeValidator.validateSegments(
        monthText: '12',
        dayText: '06',
        yearText: '2008',
        now: fixedToday,
      );

      expect(result.isValidFormat, isTrue);
      expect(result.isAdult, isFalse);
      expect(result.ageYears, 17);
    });

    test('handles leap-day birthday (Feb 29) accurately', () {
      final feb28 = AgeValidator.validateSegments(
        monthText: '02',
        dayText: '29',
        yearText: '2008',
        now: DateTime(2026, 2, 28),
      );
      expect(feb28.isValidFormat, isTrue);
      expect(feb28.isAdult, isFalse);
      expect(feb28.ageYears, 17);

      final mar1 = AgeValidator.validateSegments(
        monthText: '02',
        dayText: '29',
        yearText: '2008',
        now: DateTime(2026, 3, 1),
      );
      expect(mar1.isValidFormat, isTrue);
      expect(mar1.isAdult, isTrue);
      expect(mar1.ageYears, 18);
    });

    test('rejects nonexistent calendar dates like Feb 30 or non-leap Feb 29', () {
      final feb30 = AgeValidator.validateSegments(
        monthText: '02',
        dayText: '30',
        yearText: '1998',
        now: fixedToday,
      );
      expect(feb30.isValidFormat, isFalse);
      expect(feb30.errorMessage, contains('does not exist'));

      final nonLeapFeb29 = AgeValidator.validateSegments(
        monthText: '02',
        dayText: '29',
        yearText: '2001',
        now: fixedToday,
      );
      expect(nonLeapFeb29.isValidFormat, isFalse);

      final apr31 = AgeValidator.validateSegments(
        monthText: '04',
        dayText: '31',
        yearText: '1995',
        now: fixedToday,
      );
      expect(apr31.isValidFormat, isFalse);
    });

    test('rejects empty, incomplete, future, and implausible dates', () {
      expect(
        AgeValidator.validateSegments(
          monthText: '',
          dayText: '10',
          yearText: '1995',
          now: fixedToday,
        ).isValidFormat,
        isFalse,
      );

      expect(
        AgeValidator.validateSegments(
          monthText: '05',
          dayText: '10',
          yearText: '95',
          now: fixedToday,
        ).isValidFormat,
        isFalse,
      );

      expect(
        AgeValidator.validateSegments(
          monthText: '12',
          dayText: '06',
          yearText: '2026',
          now: fixedToday,
        ).isValidFormat,
        isFalse,
      );

      expect(
        AgeValidator.validateSegments(
          monthText: '01',
          dayText: '01',
          yearText: '1890',
          now: fixedToday,
        ).isValidFormat,
        isFalse,
      );

      // Out-of-range month/day and non-numeric values
      for (final bad in [
        ('00', '10', '1995'),
        ('13', '10', '1995'),
        ('05', '00', '1995'),
        ('05', '32', '1995'),
        ('ab', '10', '1995'),
      ]) {
        expect(
          AgeValidator.validateSegments(
            monthText: bad.$1,
            dayText: bad.$2,
            yearText: bad.$3,
            now: fixedToday,
          ).isValidFormat,
          isFalse,
          reason: 'Expected ${bad.$1}/${bad.$2}/${bad.$3} to be rejected',
        );
      }
    });

    test('enforces exact upper age boundary (120 valid, 121 invalid) and leap-day on leap-day', () {
      final age120 = AgeValidator.validateSegments(
        monthText: '12',
        dayText: '05',
        yearText: '1906',
        now: fixedToday,
      );
      expect(age120.isValidFormat, isTrue);
      expect(age120.isAdult, isTrue);
      expect(age120.ageYears, 120);

      final age121 = AgeValidator.validateSegments(
        monthText: '12',
        dayText: '05',
        yearText: '1905',
        now: fixedToday,
      );
      expect(age121.isValidFormat, isFalse);

      final leapDayOnLeapDay = AgeValidator.validateSegments(
        monthText: '02',
        dayText: '29',
        yearText: '2008',
        now: DateTime(2028, 2, 29),
      );
      expect(leapDayOnLeapDay.isValidFormat, isTrue);
      expect(leapDayOnLeapDay.isAdult, isTrue);
      expect(leapDayOnLeapDay.ageYears, 20);
    });

    test('parses and formats ISO dates strictly', () {
      final parsed = AgeValidator.parseIsoDate('1998-04-19');
      expect(parsed, DateTime(1998, 4, 19));
      expect(AgeValidator.formatIsoDate(parsed!), '1998-04-19');
      expect(AgeValidator.parseIsoDate('1998-02-30'), isNull);
      expect(AgeValidator.parseIsoDate('04/19/1998'), isNull);
    });
  });
}
