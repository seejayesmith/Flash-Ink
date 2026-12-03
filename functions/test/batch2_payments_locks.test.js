const test = require('node:test');
const assert = require('node:assert/strict');

const {
  appendBookedSlotIfAbsent,
  assertNoDayLockOverlap,
  buildDayLockId,
  generateServerBookingId,
  pruneExpiredDayLocks,
} = require('../lib/schedule');
const {
  canConfirmBookingFromStatus,
  canTransitionBookingToFailure,
  formatUsdFromCents,
  resolveStripeConnectRedirectBaseUrl,
  shouldApplyAccountUpdateEvent,
} = require('../lib/payments');

test('generateServerBookingId: produces unique server IDs with expected prefix', () => {
  const seen = new Set();
  for (let i = 0; i < 200; i += 1) {
    const id = generateServerBookingId('INK');
    assert.match(id, /^INK-[A-F0-9]{12}$/);
    assert.equal(seen.has(id), false, `Duplicate generated ID: ${id}`);
    seen.add(id);
  }
  const touchUpId = generateServerBookingId('TU');
  assert.match(touchUpId, /^TU-[A-F0-9]{12}$/);
});

test('buildDayLockId: formats sanitized per-artist-per-day lock document ID', () => {
  assert.equal(
    buildDayLockId('artist_abc-1', '2026-10-15'),
    'day_ARTIST_ABC-1_2026-10-15'
  );
});

test('pruneExpiredDayLocks: drops expired locks and keeps active locks', () => {
  const nowMs = 1_700_000_000_000;
  const locksMap = {
    'INK-EXPIRED-EQ': {
      bookingId: 'INK-EXPIRED-EQ',
      holderClientId: 'client_1',
      timeSlot: '11:00 AM',
      startMinutes: 660,
      durationMinutes: 120,
      bufferMinutes: 60,
      endMinutes: 840,
      expiresAtMs: nowMs,
      createdAtMs: nowMs - 600_000,
    },
    'INK-EXPIRED-OLD': {
      bookingId: 'INK-EXPIRED-OLD',
      holderClientId: 'client_2',
      timeSlot: '1:00 PM',
      startMinutes: 780,
      durationMinutes: 120,
      bufferMinutes: 60,
      endMinutes: 960,
      expiresAtMs: nowMs - 1000,
      createdAtMs: nowMs - 601_000,
    },
    'INK-ACTIVE': {
      bookingId: 'INK-ACTIVE',
      holderClientId: 'client_3',
      timeSlot: '11:00 AM',
      startMinutes: 660,
      durationMinutes: 120,
      bufferMinutes: 60,
      endMinutes: 840,
      expiresAtMs: nowMs + 60_000,
      createdAtMs: nowMs - 60_000,
    },
  };

  const pruned = pruneExpiredDayLocks(locksMap, nowMs);
  assert.deepEqual(Object.keys(pruned), ['INK-ACTIVE']);
  assert.equal(pruned['INK-ACTIVE'].holderClientId, 'client_3');
  assert.equal(pruned['INK-ACTIVE'].startMinutes, 660);
  assert.equal(pruned['INK-ACTIVE'].endMinutes, 840);
  assert.deepEqual(pruneExpiredDayLocks(undefined, nowMs), {});
});

test('assertNoDayLockOverlap: catches exact and partial overlaps while allowing adjacent or self-same bookingId', () => {
  const activeLocks = {
    'INK-11AM': {
      bookingId: 'INK-11AM',
      holderClientId: 'client_a',
      timeSlot: '11:00 AM',
      startMinutes: 660,
      durationMinutes: 120,
      bufferMinutes: 60,
      endMinutes: 840,
      expiresAtMs: Date.now() + 300_000,
      createdAtMs: Date.now(),
    },
  };

  // Exact overlap (11:00 AM [660, 840))
  assert.throws(
    () =>
      assertNoDayLockOverlap({
        activeLocks,
        candidateStart: 660,
        candidateEnd: 840,
        currentBookingId: 'INK-NEW-1',
      }),
    (err) => {
      assert.equal(err.code, 'already-exists');
      assert.equal(err.details?.code, 'TIME_SLOT_CONFLICT');
      return true;
    }
  );

  // Partial overlap (12:00 PM [720, 900) overlaps 11:00 AM [660, 840))
  assert.throws(
    () =>
      assertNoDayLockOverlap({
        activeLocks,
        candidateStart: 720,
        candidateEnd: 900,
        currentBookingId: 'INK-NEW-2',
      }),
    (err) => {
      assert.equal(err.code, 'already-exists');
      assert.equal(err.details?.code, 'TIME_SLOT_CONFLICT');
      return true;
    }
  );

  // Adjacent back-to-back slot (2:00 PM [840, 1020)) does NOT overlap [660, 840)
  assert.doesNotThrow(() =>
    assertNoDayLockOverlap({
      activeLocks,
      candidateStart: 840,
      candidateEnd: 1020,
      currentBookingId: 'INK-NEW-3',
    })
  );

  // Same bookingId is skipped
  assert.doesNotThrow(() =>
    assertNoDayLockOverlap({
      activeLocks,
      candidateStart: 660,
      candidateEnd: 840,
      currentBookingId: 'INK-11AM',
    })
  );
});

test('appendBookedSlotIfAbsent: appends new slot and deduplicates matching intervals', () => {
  const first = {
    date: '2026-10-15',
    time: '11:00 AM',
    startMinutes: 660,
    durationMinutes: 120,
    bufferMinutes: 60,
    endMinutes: 840,
  };
  const second = {
    date: '2026-10-15',
    time: '2:00 PM',
    startMinutes: 840,
    durationMinutes: 120,
    bufferMinutes: 60,
    endMinutes: 1020,
  };

  const afterFirst = appendBookedSlotIfAbsent(undefined, first);
  assert.equal(afterFirst.length, 1);

  const afterDup = appendBookedSlotIfAbsent(afterFirst, { ...first });
  assert.equal(afterDup.length, 1);

  const afterSecond = appendBookedSlotIfAbsent(afterDup, second);
  assert.equal(afterSecond.length, 2);
});

test('canTransitionBookingToFailure: prevents failure events from overwriting confirmed or terminal bookings', () => {
  assert.equal(canTransitionBookingToFailure('pending_payment'), true);
  assert.equal(canTransitionBookingToFailure('pending'), true);
  assert.equal(canTransitionBookingToFailure(''), true);

  for (const protectedStatus of [
    'deposit_confirmed',
    'confirmed',
    'completed',
    'refunded',
    'overbooked_refund_pending',
  ]) {
    assert.equal(
      canTransitionBookingToFailure(protectedStatus),
      false,
      `Expected ${protectedStatus} to resist failure downgrade`
    );
  }
});

test('canConfirmBookingFromStatus: distinguishes confirm, already_confirmed, and stale terminal statuses', () => {
  assert.equal(canConfirmBookingFromStatus('pending_payment'), 'confirm');
  assert.equal(canConfirmBookingFromStatus('pending'), 'confirm');
  assert.equal(canConfirmBookingFromStatus(undefined), 'confirm');

  assert.equal(canConfirmBookingFromStatus('deposit_confirmed'), 'already_confirmed');
  assert.equal(canConfirmBookingFromStatus('confirmed'), 'already_confirmed');

  for (const stale of [
    'canceled',
    'cancelled',
    'payment_failed',
    'expired',
    'completed',
    'refunded',
    'overbooked_refund_pending',
  ]) {
    assert.equal(
      canConfirmBookingFromStatus(stale),
      'reject_stale',
      `Expected ${stale} to return reject_stale`
    );
  }
});

test('shouldApplyAccountUpdateEvent: blocks out-of-order older Stripe events', () => {
  assert.equal(shouldApplyAccountUpdateEvent(2000, 1999), false);
  assert.equal(shouldApplyAccountUpdateEvent(2000, 2000), true);
  assert.equal(shouldApplyAccountUpdateEvent(2000, 2001), true);
  assert.equal(shouldApplyAccountUpdateEvent(undefined, 1500), true);
  assert.equal(shouldApplyAccountUpdateEvent(2000, undefined), true);
});

test('resolveStripeConnectRedirectBaseUrl: ignores malicious client-supplied origins', () => {
  const prevUrl = process.env.STRIPE_CONNECT_REDIRECT_URL;
  delete process.env.STRIPE_CONNECT_REDIRECT_URL;
  try {
    const resolved = resolveStripeConnectRedirectBaseUrl('https://evil.example');
    assert.equal(resolved.includes('evil.example'), false);
    assert.match(resolved, /stripeConnectRedirect$/);
  } finally {
    if (prevUrl !== undefined) {
      process.env.STRIPE_CONNECT_REDIRECT_URL = prevUrl;
    }
  }
});

test('formatUsdFromCents: preserves fractional cents without rounding drift', () => {
  assert.equal(formatUsdFromCents(5000), '50');
  assert.equal(formatUsdFromCents(5050), '50.50');
  assert.equal(formatUsdFromCents(5005), '50.05');
  assert.equal(formatUsdFromCents(0), '0');
});
