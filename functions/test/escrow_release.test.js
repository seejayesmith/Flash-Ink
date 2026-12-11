const test = require('node:test');
const assert = require('node:assert/strict');

const {
  normalizeBookingId,
  generateSixDigitCheckInCode,
  hashCheckInCode,
  verifyCheckInCodeHash,
  isCheckInCodeExpired,
  canReleaseEscrowFromState,
} = require('../lib/escrow');

test('normalizeBookingId: strips cal_ prefix and trims whitespace', () => {
  assert.equal(normalizeBookingId('cal_INK-12345'), 'INK-12345');
  assert.equal(normalizeBookingId('  INK-12345  '), 'INK-12345');
  assert.equal(normalizeBookingId(''), '');
  assert.equal(normalizeBookingId(null), '');
});

test('generateSixDigitCheckInCode: generates 6-digit numeric strings', () => {
  for (let i = 0; i < 20; i++) {
    const code = generateSixDigitCheckInCode();
    assert.match(code, /^\d{6}$/);
  }
});

test('hashCheckInCode & verifyCheckInCodeHash: validates matching code and rejects wrong code or bookingId', () => {
  const bookingId = 'INK-987654';
  const code = '482910';
  const hash = hashCheckInCode(bookingId, code);

  assert.equal(hash.length, 64);
  assert.equal(verifyCheckInCodeHash(bookingId, code, hash), true);
  assert.equal(verifyCheckInCodeHash(`cal_${bookingId}`, code, hash), true);
  assert.equal(verifyCheckInCodeHash(bookingId, '482911', hash), false);
  assert.equal(verifyCheckInCodeHash('INK-OTHER', code, hash), false);
  assert.equal(verifyCheckInCodeHash(bookingId, '12345', hash), false);
  assert.equal(verifyCheckInCodeHash(bookingId, code, 'badhash'), false);
});

test('isCheckInCodeExpired: accurately detects expired and active timestamps', () => {
  const now = 1_700_000_000_000;
  assert.equal(isCheckInCodeExpired(now + 60_000, now), false);
  assert.equal(isCheckInCodeExpired(now, now), true);
  assert.equal(isCheckInCodeExpired(now - 1, now), true);
  assert.equal(isCheckInCodeExpired(undefined, now), true);
});

test('canReleaseEscrowFromState: enforces valid escrow state transitions', () => {
  assert.equal(
    canReleaseEscrowFromState({
      escrowStatus: 'held',
      bookingStatus: 'deposit_confirmed',
      artistPayoutCents: 5000,
    }),
    'release'
  );
  assert.equal(
    canReleaseEscrowFromState({
      escrowStatus: 'released',
      bookingStatus: 'completed',
      artistPayoutCents: 5000,
    }),
    'already_released'
  );
  assert.equal(
    canReleaseEscrowFromState({
      escrowStatus: 'releasing',
      bookingStatus: 'deposit_confirmed',
      artistPayoutCents: 5000,
    }),
    'releasing_in_progress'
  );
  assert.equal(
    canReleaseEscrowFromState({
      escrowStatus: 'pending',
      bookingStatus: 'pending_payment',
      artistPayoutCents: 5000,
    }),
    'not_held'
  );
  assert.equal(
    canReleaseEscrowFromState({
      escrowStatus: 'held',
      bookingStatus: 'refunded',
      artistPayoutCents: 5000,
    }),
    'not_held'
  );
  assert.equal(
    canReleaseEscrowFromState({
      escrowStatus: 'held',
      bookingStatus: 'deposit_confirmed',
      artistPayoutCents: 0,
    }),
    'no_payout'
  );
});
