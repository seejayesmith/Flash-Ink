const test = require('node:test');
const assert = require('node:assert/strict');

const {
  extractUsdBalanceCents,
  aggregateReleasedEarningsCents,
} = require('../lib/earnings');

test('extractUsdBalanceCents: sums only USD entries and ignores other currencies', () => {
  assert.equal(
    extractUsdBalanceCents([
      { currency: 'usd', amount: 12500 },
      { currency: 'eur', amount: 9000 },
      { currency: 'USD', amount: 2500 },
    ]),
    15000
  );
  assert.equal(extractUsdBalanceCents([]), 0);
  assert.equal(extractUsdBalanceCents(undefined), 0);
});

test('aggregateReleasedEarningsCents: computes YTD and MTD from released and forfeited bookings only', () => {
  const now = new Date('2026-12-10T18:00:00.000Z');
  const result = aggregateReleasedEarningsCents(
    [
      // Same month & year -> counts in MTD + YTD
      {
        escrowStatus: 'released',
        artistPayoutCents: 10000,
        releasedAtMs: Date.parse('2026-12-02T12:00:00.000Z'),
      },
      // Forfeited same month -> counts in MTD + YTD
      {
        escrowStatus: 'forfeited_to_artist',
        artistPayoutCents: 5000,
        releasedAtMs: Date.parse('2026-12-05T12:00:00.000Z'),
      },
      // Earlier month same year -> counts in YTD only
      {
        escrowStatus: 'released',
        artistPayoutCents: 20000,
        releasedAtMs: Date.parse('2026-06-15T12:00:00.000Z'),
      },
      // Previous year -> ignored
      {
        escrowStatus: 'released',
        artistPayoutCents: 99900,
        releasedAtMs: Date.parse('2025-11-15T12:00:00.000Z'),
      },
      // Still held or refunded -> ignored
      {
        escrowStatus: 'held',
        artistPayoutCents: 7500,
        releasedAtMs: Date.parse('2026-12-08T12:00:00.000Z'),
      },
      {
        escrowStatus: 'refunded',
        artistPayoutCents: 7500,
        releasedAtMs: Date.parse('2026-12-09T12:00:00.000Z'),
      },
    ],
    now
  );

  assert.equal(result.mtdCents, 15000);
  assert.equal(result.ytdCents, 35000);
  assert.equal(result.ytdYear, '2026');
});
