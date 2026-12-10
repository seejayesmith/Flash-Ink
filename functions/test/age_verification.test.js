const test = require('node:test');
const assert = require('node:assert/strict');

const {
  MINIMUM_AGE_YEARS,
  MAXIMUM_AGE_YEARS,
  evaluateDateOfBirth,
  assertAgeVerifiedUserData,
} = require('../lib/onboarding');
const { verifyDateOfBirth } = require('../lib/index');

test('verifyDateOfBirth: exported from functions entrypoint with expected age bounds', () => {
  assert.equal(typeof verifyDateOfBirth, 'function');
  assert.equal(MINIMUM_AGE_YEARS, 18);
  assert.equal(MAXIMUM_AGE_YEARS, 120);
});

test('evaluateDateOfBirth: accepts exact 18th birthday today and denies turning 18 tomorrow', () => {
  const fixedUtc = new Date(Date.UTC(2026, 11, 5, 12, 0, 0)); // 2026-12-05T12:00:00Z

  const turns18Today = evaluateDateOfBirth('2008-12-05', fixedUtc);
  assert.deepEqual(turns18Today, {
    isoDate: '2008-12-05',
    ageYears: 18,
    isAdult: true,
  });

  const turns18Tomorrow = evaluateDateOfBirth('2008-12-06', fixedUtc);
  assert.deepEqual(turns18Tomorrow, {
    isoDate: '2008-12-06',
    ageYears: 17,
    isAdult: false,
  });
});

test('evaluateDateOfBirth: handles leap-day birthday (Feb 29) across non-leap and leap years', () => {
  const feb28 = evaluateDateOfBirth(
    '2008-02-29',
    new Date(Date.UTC(2026, 1, 28, 12, 0, 0))
  );
  assert.equal(feb28.ageYears, 17);
  assert.equal(feb28.isAdult, false);

  const mar1 = evaluateDateOfBirth(
    '2008-02-29',
    new Date(Date.UTC(2026, 2, 1, 12, 0, 0))
  );
  assert.equal(mar1.ageYears, 18);
  assert.equal(mar1.isAdult, true);

  const leapDay20 = evaluateDateOfBirth(
    '2008-02-29',
    new Date(Date.UTC(2028, 1, 29, 12, 0, 0))
  );
  assert.equal(leapDay20.ageYears, 20);
  assert.equal(leapDay20.isAdult, true);
});

test('evaluateDateOfBirth: respects bounded timezone offset on 18th birthday morning and clamps extreme offsets', () => {
  // Server UTC is Dec 5 at 23:00Z. In Tokyo (UTC+9, +540 min) it is Dec 6 at 08:00.
  const utcLateEvening = new Date(Date.UTC(2026, 11, 5, 23, 0, 0));

  const tokyoAdult = evaluateDateOfBirth('2008-12-06', utcLateEvening, 540);
  assert.equal(tokyoAdult.ageYears, 18);
  assert.equal(tokyoAdult.isAdult, true);

  // Attempting to spoof a +10 day timezone offset is clamped to UTC+14 (+840 min),
  // so someone turning 18 two days from now (Dec 7) still evaluates as 17.
  const spoofedOffset = evaluateDateOfBirth(
    '2008-12-07',
    utcLateEvening,
    10 * 24 * 60
  );
  assert.equal(spoofedOffset.ageYears, 17);
  assert.equal(spoofedOffset.isAdult, false);
});

test('evaluateDateOfBirth: rejects invalid formats, nonexistent calendar dates, future dates, and >120 years', () => {
  const fixedUtc = new Date(Date.UTC(2026, 11, 5, 12, 0, 0));

  for (const badFormat of ['', null, undefined, '04/19/1998', '1998-4-19', 'abcd-ef-gh']) {
    assert.throws(
      () => evaluateDateOfBirth(badFormat, fixedUtc),
      (err) => err.code === 'invalid-argument',
      `Expected bad format ${String(badFormat)} to throw invalid-argument`
    );
  }

  for (const nonexistent of ['1998-02-30', '2001-02-29', '1995-04-31', '1995-13-01', '1995-00-10']) {
    assert.throws(
      () => evaluateDateOfBirth(nonexistent, fixedUtc),
      (err) => err.code === 'invalid-argument',
      `Expected nonexistent date ${nonexistent} to throw invalid-argument`
    );
  }

  // Future date
  assert.throws(
    () => evaluateDateOfBirth('2026-12-06', fixedUtc),
    (err) => err.code === 'invalid-argument' && /future/i.test(err.message)
  );

  // Upper age boundary: 120 accepted, 121 rejected
  const age120 = evaluateDateOfBirth('1906-12-05', fixedUtc);
  assert.equal(age120.ageYears, 120);
  assert.equal(age120.isAdult, true);

  assert.throws(
    () => evaluateDateOfBirth('1905-12-05', fixedUtc),
    (err) => err.code === 'invalid-argument'
  );
});

test('assertAgeVerifiedUserData: permits verified adults and rejects unverified or blocked users', () => {
  assert.doesNotThrow(() =>
    assertAgeVerifiedUserData(
      { ageVerified: true, ageBlocked: false },
      'booking an appointment'
    )
  );

  assert.throws(
    () =>
      assertAgeVerifiedUserData(
        { ageBlocked: true, ageVerified: false },
        'booking an appointment'
      ),
    (err) => err.code === 'permission-denied'
  );

  // ageBlocked always takes precedence even if ageVerified were somehow true
  assert.throws(
    () =>
      assertAgeVerifiedUserData(
        { ageBlocked: true, ageVerified: true },
        'booking an appointment'
      ),
    (err) => err.code === 'permission-denied'
  );

  for (const unverified of [null, undefined, {}, { ageVerified: false }]) {
    assert.throws(
      () => assertAgeVerifiedUserData(unverified, 'booking an appointment'),
      (err) =>
        err.code === 'failed-precondition' &&
        /18 or older/i.test(err.message)
    );
  }
});
