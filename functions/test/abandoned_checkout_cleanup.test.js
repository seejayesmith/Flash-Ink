'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');

const { admin } = require('../lib/firebase');
const indexMod = require('../lib/index');
const { setupAuditEnv } = require('./stripe_audit/harness');

function makeAuth(uid) {
  return {
    uid,
    token: {
      email: `${uid}@example.com`,
      firebase: { sign_in_provider: 'password' },
      ageVerified: true,
    },
  };
}

test('cleanupAbandonedCheckouts is exported from functions entrypoint', () => {
  assert.equal(typeof indexMod.cleanupAbandonedCheckouts, 'function');
});

test('executeCleanupAbandonedCheckouts: cancels expired pending_payment checkout, releases locks, and restores reserved promo credit once', async () => {
  const env = setupAuditEnv();
  try {
    env.seedStandardMarketplace({
      artistId: 'artist_1',
      clientId: 'client_1',
      flashId: 'flash_1',
      depositDollars: 75,
      freeBookingsRemaining: 2,
    });

    const piRes = await env.paymentsMod.createPaymentIntent.run({
      auth: makeAuth('client_1'),
      data: {
        currency: 'usd',
        artistId: 'artist_1',
        flashId: 'flash_1',
        selectedDate: '2027-03-10',
        selectedTimeSlot: '11:00 AM',
        startMinutes: 660,
      },
    });
    const bookingId = piRes.bookingId;

    // Promo credit was reserved down from 2 -> 1 at createPaymentIntent.
    assert.equal(env.db.readRaw('users/client_1').free_bookings_remaining, 1);

    // 1. Running cleanup BEFORE 10m + 2m grace leaves active checkout untouched.
    const activeSummary =
      await env.paymentsMod.executeCleanupAbandonedCheckouts({
        nowMs: Date.now() + 5 * 60 * 1000,
      });
    assert.equal(activeSummary.scanned, 1);
    assert.equal(activeSummary.skippedActive, 1);
    assert.equal(activeSummary.expiredCount, 0);
    assert.equal(env.stripe.calls.paymentIntentsCancel.length, 0);
    assert.equal(env.db.readRaw(`bookings/${bookingId}`).status, 'pending_payment');
    assert.equal(env.db.readRaw('users/client_1').free_bookings_remaining, 1);

    // 2. Running cleanup AFTER 10m + 2m grace cancels PaymentIntent, expires booking, clears locks, and restores promo credit.
    const expiredSummary =
      await env.paymentsMod.executeCleanupAbandonedCheckouts({
        nowMs: Date.now() + 15 * 60 * 1000,
      });
    assert.equal(expiredSummary.scanned, 1);
    assert.equal(expiredSummary.expiredCount, 1);
    assert.equal(expiredSummary.errors, 0);
    assert.equal(env.stripe.calls.paymentIntentsCancel.length, 1);
    assert.equal(env.stripe.calls.paymentIntentsCancel[0].id, piRes.id);

    const updatedBooking = env.db.readRaw(`bookings/${bookingId}`);
    assert.equal(updatedBooking.status, 'expired');
    assert.equal(updatedBooking.escrowStatus, 'canceled');
    assert.equal(updatedBooking.promoRestored, true);
    assert.equal(env.db.readRaw('users/client_1').free_bookings_remaining, 2);
    assert.equal(env.db.readRaw('checkout_locks/day_ARTIST_1_2027-03-10'), null);
    assert.equal(env.db.readRaw('checkout_locks/flash_ARTIST_1_FLASH_1'), null);

    // 3. Running cleanup again is idempotent and does NOT double-restore promo credits.
    const secondRun = await env.paymentsMod.executeCleanupAbandonedCheckouts({
      nowMs: Date.now() + 30 * 60 * 1000,
    });
    assert.equal(secondRun.scanned, 0);
    assert.equal(secondRun.expiredCount, 0);
    assert.equal(env.db.readRaw('users/client_1').free_bookings_remaining, 2);
  } finally {
    env.restore();
  }
});

test('executeCleanupAbandonedCheckouts: skips booking when Stripe reports PaymentIntent already succeeded', async () => {
  const env = setupAuditEnv();
  try {
    env.seedStandardMarketplace({
      artistId: 'artist_1',
      clientId: 'client_1',
      flashId: 'flash_1',
      freeBookingsRemaining: 2,
    });

    const pastMs = Date.now() - 20 * 60 * 1000;
    env.db.seed('users/client_1', {
      uid: 'client_1',
      free_bookings_remaining: 1,
    });
    env.db.seed('bookings/INK-ALREADY-PAID', {
      id: 'INK-ALREADY-PAID',
      bookingId: 'INK-ALREADY-PAID',
      clientId: 'client_1',
      artistId: 'artist_1',
      status: 'pending_payment',
      escrowStatus: 'pending',
      stripePaymentIntentId: 'pi_already_succeeded_1',
      promoReserved: true,
      promoRestored: false,
      lockExpiresAt: admin.firestore.Timestamp.fromMillis(pastMs),
    });

    const stubStripe = {
      paymentIntents: {
        cancel: async () => {
          const err = new Error('You cannot cancel this PaymentIntent because it has a status of succeeded.');
          err.code = 'payment_intent_unexpected_state';
          throw err;
        },
        retrieve: async () => ({
          id: 'pi_already_succeeded_1',
          status: 'succeeded',
        }),
      },
    };

    const summary = await env.paymentsMod.executeCleanupAbandonedCheckouts({
      nowMs: Date.now(),
      stripeClient: stubStripe,
    });

    assert.equal(summary.scanned, 1);
    assert.equal(summary.expiredCount, 0);
    assert.equal(summary.skippedAlreadyPaid, 1);
    assert.equal(summary.errors, 0);
    assert.equal(env.db.readRaw('bookings/INK-ALREADY-PAID').status, 'pending_payment');
    assert.equal(env.db.readRaw('users/client_1').free_bookings_remaining, 1);
  } finally {
    env.restore();
  }
});
