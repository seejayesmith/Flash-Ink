const test = require('node:test');
const assert = require('node:assert/strict');

const {
  resolveAppointmentStartMs,
  resolveCancellationWindowHours,
  evaluateCancellationPolicy,
  DEFAULT_CANCELLATION_WINDOW_HOURS,
} = require('../lib/refunds');

test('resolveAppointmentStartMs: parses YYYY-MM-DD + startMinutes and ISO strings', () => {
  const ms = resolveAppointmentStartMs('2026-12-20', 14 * 60 + 30);
  assert.equal(ms, Date.UTC(2026, 11, 20, 14, 30, 0, 0));

  const isoMs = resolveAppointmentStartMs('2026-12-20T18:00:00.000Z');
  assert.equal(isoMs, Date.parse('2026-12-20T18:00:00.000Z'));

  assert.equal(resolveAppointmentStartMs(''), null);
});

test('resolveCancellationWindowHours: uses artist setting or defaults to 48h', () => {
  assert.equal(resolveCancellationWindowHours({}), DEFAULT_CANCELLATION_WINDOW_HOURS);
  assert.equal(resolveCancellationWindowHours({ cancellationWindowHours: 72 }), 72);
  assert.equal(resolveCancellationWindowHours({ cancellationWindowHours: -5 }), 48);
});

test('evaluateCancellationPolicy: artist cancel always issues full refund', () => {
  const now = Date.UTC(2026, 11, 20, 12, 0, 0);
  const start = now + 2 * 60 * 60 * 1000; // 2 hours away
  const decision = evaluateCancellationPolicy({
    action: 'artist_cancel',
    escrowStatus: 'held',
    appointmentStartMs: start,
    nowMs: now,
  });
  assert.equal(decision.outcome, 'full_refund_to_client');
  assert.equal(decision.escrowStatusTarget, 'refunded');
  assert.equal(decision.bookingStatus, 'cancelled');
});

test('evaluateCancellationPolicy: client cancel >= 48h issues full refund', () => {
  const now = Date.UTC(2026, 11, 18, 12, 0, 0);
  const start = now + 50 * 60 * 60 * 1000; // 50 hours away
  const decision = evaluateCancellationPolicy({
    action: 'client_cancel',
    escrowStatus: 'held',
    appointmentStartMs: start,
    nowMs: now,
    cancellationWindowHours: 48,
  });
  assert.equal(decision.outcome, 'full_refund_to_client');
  assert.equal(decision.escrowStatusTarget, 'refunded');
});

test('evaluateCancellationPolicy: client cancel < 48h forfeits deposit to artist', () => {
  const now = Date.UTC(2026, 11, 19, 12, 0, 0);
  const start = now + 24 * 60 * 60 * 1000; // 24 hours away
  const decision = evaluateCancellationPolicy({
    action: 'client_cancel',
    escrowStatus: 'held',
    appointmentStartMs: start,
    nowMs: now,
    cancellationWindowHours: 48,
  });
  assert.equal(decision.outcome, 'forfeit_to_artist');
  assert.equal(decision.escrowStatusTarget, 'forfeited_to_artist');
  assert.equal(decision.bookingStatus, 'cancelled');
});

test('evaluateCancellationPolicy: no-show forfeits deposit to artist', () => {
  const now = Date.UTC(2026, 11, 20, 15, 0, 0);
  const start = Date.UTC(2026, 11, 20, 14, 0, 0);
  const decision = evaluateCancellationPolicy({
    action: 'no_show',
    escrowStatus: 'held',
    appointmentStartMs: start,
    nowMs: now,
  });
  assert.equal(decision.outcome, 'forfeit_to_artist');
  assert.equal(decision.escrowStatusTarget, 'forfeited_to_artist');
  assert.equal(decision.bookingStatus, 'no_show');
});

test('evaluateCancellationPolicy: non-held escrow cancels without Stripe action', () => {
  const decision = evaluateCancellationPolicy({
    action: 'client_cancel',
    escrowStatus: 'not_applicable',
    appointmentStartMs: null,
  });
  assert.equal(decision.outcome, 'no_escrow_cancel');
  assert.equal(decision.escrowStatusTarget, 'canceled');
});
