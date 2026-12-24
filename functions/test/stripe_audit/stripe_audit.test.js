'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');

const {
  TEST_CONNECT_WEBHOOK_SECRET,
  buildSignedWebhookRequest,
  createMockResponse,
  setupAuditEnv,
  buildEmulatorJwt,
  toFirestoreFields,
} = require('./harness');

function makeAuth(uid, extraToken = {}) {
  return {
    uid,
    token: {
      email: `${uid}@example.com`,
      firebase: { sign_in_provider: 'password' },
      ageVerified: true,
      ...extraToken,
    },
  };
}

// ============================================================================
// SCENARIO 1: Double-tap checkout & Idempotency
// ============================================================================
test('Scenario 1a: Concurrent double-tap createPaymentIntent blocks duplicate charges, duplicate bookings, and 1-hour cleanup buffer overlap', async () => {
  const env = setupAuditEnv();
  try {
    env.seedStandardMarketplace({
      artistId: 'artist_1',
      clientId: 'client_1',
      flashId: 'flash_1',
      depositDollars: 75,
      fullPriceDollars: 250,
      artistStripeAccountId: 'acct_artist_verified_01',
      freeBookingsRemaining: 2,
      platformFeePercent: 5, // Must be waived to 0 via promo; artist STILL gets 100% of deposit!
      platformFeeFlatCents: 100,
    });
    // Introduce slight commit yield so both concurrent transactions genuinely race on dayLockRef.
    env.db.delayBeforeCommitMs = 10;

    const reqPayload = {
      auth: makeAuth('client_1'),
      data: {
        currency: 'usd',
        artistId: 'artist_1',
        flashId: 'flash_1',
        selectedDate: '2027-01-15',
        selectedTimeSlot: '11:00 AM',
        startMinutes: 660,
        placement: 'Forearm',
      },
    };

    const results = await Promise.allSettled([
      env.paymentsMod.createPaymentIntent.run(reqPayload),
      env.paymentsMod.createPaymentIntent.run(reqPayload),
    ]);

    const fulfilled = results.filter((r) => r.status === 'fulfilled');
    const rejected = results.filter((r) => r.status === 'rejected');

    assert.equal(fulfilled.length, 1, 'Exactly one concurrent checkout must succeed');
    assert.equal(rejected.length, 1, 'Second concurrent checkout must be rejected');
    assert.equal(rejected[0].reason.code, 'already-exists');
    assert.equal(rejected[0].reason.details?.code, 'TIME_SLOT_CONFLICT');

    // Exact money & zero-commission payout math assertions.
    const winner = fulfilled[0].value;
    assert.equal(winner.depositCents, 7500);
    assert.equal(winner.platformFeeCents, 0, 'Promo booking allowance must waive platform fee');
    assert.equal(winner.totalChargeCents, 7500);
    assert.equal(winner.promoFeeWaived, true);
    assert.equal(winner.freeBookingsRemaining, 1, 'Promo credit decremented exactly once');

    // Exact Stripe PaymentIntent & idempotencyKey assertions.
    assert.equal(env.stripe.calls.paymentIntentsCreate.length, 1, 'Only 1 Stripe PaymentIntent created');
    const piCall = env.stripe.calls.paymentIntentsCreate[0];
    assert.equal(piCall.params.amount, 7500);
    assert.equal(piCall.params.currency, 'usd');
    assert.equal(piCall.params.transfer_group, `booking_${winner.bookingId}`);
    assert.equal(piCall.params.metadata.artist_stripe_account_id, 'acct_artist_verified_01');
    assert.equal(piCall.params.metadata.deposit_cents, '7500');
    assert.equal(piCall.opts.idempotencyKey, `pi_create_${winner.bookingId}`);

    // Exactly 1 booking doc in Firestore with exact artistPayoutCents (zero commission).
    const bookings = env.db.listCollection('bookings');
    assert.equal(bookings.length, 1, 'Only 1 booking document must exist');
    assert.equal(bookings[0].data.artistPayoutCents, 7500);
    assert.equal(bookings[0].data.depositAmountCents, 7500);
    assert.equal(bookings[0].data.bufferMinutes, 60, '1-hour cleanup buffer persisted');
    assert.equal(bookings[0].data.endMinutes, 840, '11:00 AM + 2h + 1h cleanup buffer = 840');

    // Verify 1-hour cleanup buffer blocks overlapping slot (1:30 PM = 810 < 840).
    env.db.seed('users/client_2', {
      uid: 'client_2',
      displayName: 'Jordan',
      ageVerified: true,
      ageBlocked: false,
      free_bookings_remaining: 0,
    });
    // Add a second repeatable flash so flash lock doesn't interfere with buffer test.
    const artistDoc = env.db.readRaw('artists/artist_1');
    artistDoc.flashArtworks.push({
      id: 'flash_repeatable',
      title: 'Repeatable Star',
      deposit: 60,
      price: 180,
      estimatedTime: '2.0 hrs',
      isExclusive: false,
      status: 'repeatable',
    });
    env.db.seed('artists/artist_1', artistDoc);

    await assert.rejects(
      () =>
        env.paymentsMod.createPaymentIntent.run({
          auth: makeAuth('client_2'),
          data: {
            currency: 'usd',
            artistId: 'artist_1',
            flashId: 'flash_repeatable',
            selectedDate: '2027-01-15',
            selectedTimeSlot: '1:30 PM',
            startMinutes: 810,
          },
        }),
      (err) => err.code === 'already-exists' && err.details?.code === 'TIME_SLOT_CONFLICT',
      'Slot overlapping 1-hour cleanup buffer [660, 840) must be rejected'
    );

    // Adjacent post-buffer slot (2:00 PM = 840) succeeds and keeps zero-commission artist payout even with non-zero platform fee!
    const adjacent = await env.paymentsMod.createPaymentIntent.run({
      auth: makeAuth('client_2'),
      data: {
        currency: 'usd',
        artistId: 'artist_1',
        flashId: 'flash_repeatable',
        selectedDate: '2027-01-15',
        selectedTimeSlot: '2:00 PM',
        startMinutes: 840,
      },
    });
    assert.equal(adjacent.depositCents, 6000);
    // 5% of 6000 = 300 + 100 flat = 400 platform fee added ON TOP of deposit.
    assert.equal(adjacent.platformFeeCents, 400);
    assert.equal(adjacent.totalChargeCents, 6400);
    const adjBooking = env.db.readRaw(`bookings/${adjacent.bookingId}`);
    assert.equal(adjBooking.artistPayoutCents, 6000, 'Artist payout stays 100% of deposit (zero commission)');
  } finally {
    env.restore();
  }
});

test('Scenario 1b: Mutating Stripe Connect payout call (createArtistInstantPayout) enforces idempotencyKey against double-tap', async () => {
  const env = setupAuditEnv();
  try {
    env.seedStandardMarketplace({
      artistId: 'artist_1',
      artistStripeAccountId: 'acct_artist_verified_01',
    });
    env.stripe.balances.set('acct_artist_verified_01', 15000);

    await env.earningsMod.createArtistInstantPayout.run({
      auth: makeAuth('artist_1', { isArtist: true }),
      data: { amountCents: 10000, method: 'instant' },
    });

    assert.equal(env.stripe.calls.payoutsCreate.length, 1);
    const payoutCall = env.stripe.calls.payoutsCreate[0];
    assert.equal(payoutCall.params.amount, 10000);
    assert.equal(payoutCall.opts.stripeAccount, 'acct_artist_verified_01');
    assert.ok(
      typeof payoutCall.opts.idempotencyKey === 'string' &&
        payoutCall.opts.idempotencyKey.trim().length > 0,
      'createArtistInstantPayout MUST pass a Stripe idempotencyKey to prevent duplicate payouts on double-tap/retry (F-06)'
    );
  } finally {
    env.restore();
  }
});

// ============================================================================
// SCENARIO 2: Concurrent webhook replay & signature verification
// ============================================================================
test('Scenario 2a: Webhook rejects forged/tampered signatures and deduplicates 3 concurrent signed payment_intent.succeeded replays atomically', async () => {
  const env = setupAuditEnv();
  try {
    env.seedStandardMarketplace({
      artistId: 'artist_1',
      clientId: 'client_1',
      flashId: 'flash_1',
      depositDollars: 75,
      fullPriceDollars: 250,
    });

    const piRes = await env.paymentsMod.createPaymentIntent.run({
      auth: makeAuth('client_1'),
      data: {
        currency: 'usd',
        artistId: 'artist_1',
        flashId: 'flash_1',
        selectedDate: '2027-01-20',
        selectedTimeSlot: '11:00 AM',
        startMinutes: 660,
        placement: 'Forearm',
      },
    });
    const bookingId = piRes.bookingId;
    const piCall = env.stripe.calls.paymentIntentsCreate[0];

    const eventObj = {
      id: 'evt_audit_replay_pi_succeeded_001',
      object: 'event',
      type: 'payment_intent.succeeded',
      created: Math.floor(Date.now() / 1000),
      data: {
        object: {
          id: piRes.id,
          object: 'payment_intent',
          amount: 7500,
          amount_received: 7500,
          currency: 'usd',
          transfer_group: `booking_${bookingId}`,
          latest_charge: 'ch_test_audit_001',
          metadata: piCall.params.metadata,
        },
      },
    };

    // 1. Real signature verification MUST reject invalid signature AND tampered rawBody.
    const badSigRes = createMockResponse();
    await env.paymentsMod.stripeConnectWebhook(
      buildSignedWebhookRequest(eventObj, { badSignature: 't=12345,v1=deadbeef' }),
      badSigRes
    );
    assert.equal(badSigRes.statusCode, 400, 'Invalid Stripe signature must be rejected with HTTP 400');

    const tamperedRes = createMockResponse();
    await env.paymentsMod.stripeConnectWebhook(
      buildSignedWebhookRequest(eventObj, {
        tamperBody: JSON.stringify({ ...eventObj, id: 'evt_tampered' }),
      }),
      tamperedRes
    );
    assert.equal(tamperedRes.statusCode, 400, 'Tampered rawBody must fail constructEvent with HTTP 400');

    // 2. Send the EXACT same signed event.id 3 times concurrently!
    env.db.delayBeforeCommitMs = 15;
    const responses = [createMockResponse(), createMockResponse(), createMockResponse()];
    await Promise.all(
      responses.map((res) =>
        env.paymentsMod.stripeConnectWebhook(buildSignedWebhookRequest(eventObj), res)
      )
    );

    for (const res of responses) {
      assert.equal(res.statusCode, 200);
      assert.equal(res.body?.received, true);
    }
    const duplicateResponses = responses.filter((r) => r.body?.duplicate === true);
    assert.equal(duplicateResponses.length, 2, 'Exactly 2 of 3 concurrent replays must short-circuit as duplicates');

    // Verify booking confirmation, escrow state, slot+buffer, exclusive flash, and messaging unlock executed ONCE.
    const booking = env.db.readRaw(`bookings/${bookingId}`);
    assert.equal(booking.status, 'deposit_confirmed');
    assert.equal(booking.escrowStatus, 'held');
    assert.equal(booking.artistPayoutCents, 7500);
    assert.equal(booking.depositPaidCents, 7500);
    assert.equal(booking.chargeId, 'ch_test_audit_001');

    const schedule = env.db.readRaw('artist_schedules/artist_1');
    assert.equal(schedule.bookedSlots.length, 1, 'Booked slot written exactly once');
    assert.equal(schedule.bookedSlots[0].startMinutes, 660);
    assert.equal(schedule.bookedSlots[0].durationMinutes, 120);
    assert.equal(schedule.bookedSlots[0].bufferMinutes, 60);
    assert.equal(schedule.bookedSlots[0].endMinutes, 840);

    const thread = env.db.readRaw('chats/dm_client_1_artist_1');
    assert.equal(thread.depositConfirmed, true);
    const receiptMessages = thread.messages.filter((m) => m.type === 'receipt');
    assert.equal(receiptMessages.length, 1, 'Receipt message must be posted exactly once');

    const eventDoc = env.db.readRaw(`stripe_webhook_events/${eventObj.id}`);
    assert.equal(eventDoc.status, 'processed');
    assert.equal(eventDoc.outcome, 'confirmed');

    // Also verify escrow payout release transfers exact 7500 cents with zero commission and idempotencyKey.
    const releaseRes = await env.escrowMod.releaseEscrowPayout.run({
      auth: makeAuth('client_1'),
      data: { bookingId },
    });
    assert.equal(releaseRes.released, true);
    assert.equal(releaseRes.amountCents, 7500);
    assert.equal(env.stripe.calls.transfersCreate.length, 1);
    const trCall = env.stripe.calls.transfersCreate[0];
    assert.equal(trCall.params.amount, 7500);
    assert.equal(trCall.params.destination, 'acct_artist_verified_01');
    assert.equal(trCall.params.source_transaction, 'ch_test_audit_001');
    assert.equal(trCall.opts.idempotencyKey, `escrow_release_${bookingId}`);
  } finally {
    env.restore();
  }
});

test('Scenario 2b: Concurrent replay of signed account.updated event deduplicates atomically (only 1 executes)', async () => {
  const env = setupAuditEnv();
  try {
    env.seedStandardMarketplace({ artistId: 'artist_1' });
    env.db.delayBeforeCommitMs = 15;

    const acctEvent = {
      id: 'evt_audit_account_updated_001',
      object: 'event',
      type: 'account.updated',
      created: Math.floor(Date.now() / 1000),
      data: {
        object: {
          id: 'acct_artist_verified_01',
          object: 'account',
          details_submitted: true,
          charges_enabled: true,
          payouts_enabled: true,
          metadata: { firebaseUid: 'artist_1' },
          requirements: { currently_due: [] },
          external_accounts: { data: [] },
        },
      },
    };

    const responses = [createMockResponse(), createMockResponse(), createMockResponse()];
    await Promise.all(
      responses.map((res) =>
        env.paymentsMod.stripeConnectWebhook(buildSignedWebhookRequest(acctEvent), res)
      )
    );

    const dupCount = responses.filter((r) => r.body?.duplicate === true).length;
    assert.equal(
      dupCount,
      2,
      'account.updated must atomically deduplicate concurrent replays so 2 of 3 return duplicate:true (F-08)'
    );
    assert.equal(
      env.authClaimsUpdates.length,
      1,
      'Auth custom claims update must run only once across concurrent replays (F-08)'
    );
  } finally {
    env.restore();
  }
});

test('Scenario 2c: Connected-accounts webhook verifies STRIPE_CONNECT_WEBHOOK_SECRET, enforces scope isolation, and prevents cross-account overwrite', async () => {
  const env = setupAuditEnv();
  try {
    env.seedStandardMarketplace({
      artistId: 'artist_1',
      clientId: 'client_1',
      flashId: 'flash_1',
      depositDollars: 75,
      artistStripeAccountId: 'acct_artist_verified_01',
    });

    // Create a pending_payment checkout while artist payouts are still active.
    const piRes = await env.paymentsMod.createPaymentIntent.run({
      auth: makeAuth('client_1'),
      data: {
        currency: 'usd',
        artistId: 'artist_1',
        flashId: 'flash_1',
        selectedDate: '2027-01-26',
        selectedTimeSlot: '11:00 AM',
        startMinutes: 660,
      },
    });
    const bookingId = piRes.bookingId;

    // 1. Connected-accounts account.updated disables payouts & closes books when requirements become due.
    const pausedConnectEvent = {
      id: 'evt_audit_connect_paused_001',
      object: 'event',
      type: 'account.updated',
      account: 'acct_artist_verified_01',
      created: Math.floor(Date.now() / 1000),
      data: {
        object: {
          id: 'acct_artist_verified_01',
          object: 'account',
          details_submitted: true,
          charges_enabled: true,
          payouts_enabled: false,
          metadata: { firebaseUid: 'artist_1' },
          requirements: { currently_due: ['individual.verification.document'] },
          external_accounts: { data: [] },
        },
      },
    };
    const pauseRes = createMockResponse();
    await env.paymentsMod.stripeConnectWebhook(
      buildSignedWebhookRequest(pausedConnectEvent, {
        secret: TEST_CONNECT_WEBHOOK_SECRET,
      }),
      pauseRes
    );
    assert.equal(pauseRes.statusCode, 200);
    assert.equal(env.db.readRaw('artists/artist_1')?.stripePayoutsReady, false);
    assert.equal(env.db.readRaw('artists/artist_1')?.isBooksOpen, false);
    assert.deepEqual(
      env.db.readRaw('artists/artist_1/private/financials')?.requirementsCurrentlyDue,
      ['individual.verification.document']
    );

    // 2. Non-account.updated event signed with Connect secret is ignored safely and cannot confirm bookings.
    const spoofedPiEvent = {
      id: 'evt_audit_connect_spoof_pi_001',
      object: 'event',
      type: 'payment_intent.succeeded',
      account: 'acct_artist_verified_01',
      created: Math.floor(Date.now() / 1000) + 1,
      data: {
        object: {
          id: piRes.id,
          object: 'payment_intent',
          currency: 'usd',
          amount: 7500,
          metadata: {
            booking_id: bookingId,
            client_id: 'client_1',
            artist_id: 'artist_1',
          },
        },
      },
    };
    const spoofRes = createMockResponse();
    await env.paymentsMod.stripeConnectWebhook(
      buildSignedWebhookRequest(spoofedPiEvent, {
        secret: TEST_CONNECT_WEBHOOK_SECRET,
      }),
      spoofRes
    );
    assert.equal(spoofRes.statusCode, 200);
    assert.equal(spoofRes.body?.ignoredConnectedEvent, true);
    assert.equal(
      env.db.readRaw(`bookings/${bookingId}`)?.status,
      'pending_payment',
      'Connected-account webhooks must never confirm platform bookings'
    );

    // 3. Account mismatch on account.updated must NOT overwrite an already-linked Stripe account ID.
    const mismatchedAccountEvent = {
      id: 'evt_audit_connect_mismatch_001',
      object: 'event',
      type: 'account.updated',
      account: 'acct_impostor_99',
      created: Math.floor(Date.now() / 1000) + 2,
      data: {
        object: {
          id: 'acct_impostor_99',
          object: 'account',
          details_submitted: true,
          charges_enabled: true,
          payouts_enabled: true,
          metadata: { firebaseUid: 'artist_1' },
          requirements: { currently_due: [] },
          external_accounts: { data: [] },
        },
      },
    };
    const mismatchRes = createMockResponse();
    await env.paymentsMod.stripeConnectWebhook(
      buildSignedWebhookRequest(mismatchedAccountEvent, {
        secret: TEST_CONNECT_WEBHOOK_SECRET,
      }),
      mismatchRes
    );
    assert.equal(mismatchRes.statusCode, 200);
    assert.equal(
      env.db.readRaw('artists/artist_1/private/financials')?.stripeAccountId,
      'acct_artist_verified_01',
      'Mismatched account.updated must not overwrite linked stripeAccountId'
    );
    assert.equal(
      env.db.readRaw('artists/artist_1')?.stripePayoutsReady,
      false,
      'Mismatched account.updated must not re-enable artist payouts'
    );
  } finally {
    env.restore();
  }
});

// ============================================================================
// SCENARIO 3: Out-of-order / refund race
// ============================================================================
test('Scenario 3a: charge.refunded delivered BEFORE payment_intent.succeeded must keep booking refunded and block confirmation/escrow release', async () => {
  const env = setupAuditEnv();
  try {
    env.seedStandardMarketplace({
      artistId: 'artist_1',
      clientId: 'client_1',
      flashId: 'flash_1',
      depositDollars: 75,
    });

    const piRes = await env.paymentsMod.createPaymentIntent.run({
      auth: makeAuth('client_1'),
      data: {
        currency: 'usd',
        artistId: 'artist_1',
        flashId: 'flash_1',
        selectedDate: '2027-01-25',
        selectedTimeSlot: '11:00 AM',
        startMinutes: 660,
      },
    });
    const bookingId = piRes.bookingId;
    const piMetadata = env.stripe.calls.paymentIntentsCreate[0].params.metadata;

    // 1. Out-of-order charge.refunded arrives FIRST!
    const refundEvent = {
      id: 'evt_audit_charge_refunded_001',
      object: 'event',
      type: 'charge.refunded',
      created: Math.floor(Date.now() / 1000),
      data: {
        object: {
          id: 'ch_test_audit_refund_001',
          object: 'charge',
          amount: 7500,
          amount_refunded: 7500,
          refunded: true,
          payment_intent: piRes.id,
          metadata: piMetadata,
        },
      },
    };
    const refundRes = createMockResponse();
    await env.paymentsMod.stripeConnectWebhook(buildSignedWebhookRequest(refundEvent), refundRes);
    assert.equal(refundRes.statusCode, 200);

    // 2. Late payment_intent.succeeded arrives AFTER charge.refunded!
    const succeededEvent = {
      id: 'evt_audit_pi_succeeded_late_001',
      object: 'event',
      type: 'payment_intent.succeeded',
      created: Math.floor(Date.now() / 1000) - 5,
      data: {
        object: {
          id: piRes.id,
          object: 'payment_intent',
          amount: 7500,
          amount_received: 7500,
          currency: 'usd',
          transfer_group: `booking_${bookingId}`,
          latest_charge: 'ch_test_audit_refund_001',
          metadata: piMetadata,
        },
      },
    };
    const succRes = createMockResponse();
    await env.paymentsMod.stripeConnectWebhook(buildSignedWebhookRequest(succeededEvent), succRes);
    assert.equal(succRes.statusCode, 200);

    // Booking MUST stay refunded and MUST NOT be re-confirmed or unlocked!
    const booking = env.db.readRaw(`bookings/${bookingId}`);
    assert.equal(
      booking.status,
      'refunded',
      'Booking must remain refunded when charge.refunded arrives before payment_intent.succeeded (F-02)'
    );
    assert.equal(
      booking.escrowStatus,
      'refunded',
      'Escrow status must remain refunded and never become held (F-02)'
    );
    assert.equal(
      env.db.readRaw(`appointments/cal_${bookingId}`),
      null,
      'Confirmed appointment must NOT be created for a refunded booking (F-02)'
    );
    assert.equal(
      env.db.readRaw('chats/dm_client_1_artist_1'),
      null,
      'Deposit-gated chat must NOT be unlocked for a refunded booking (F-02)'
    );
  } finally {
    env.restore();
  }
});

test('Scenario 3b: Late payment_intent.succeeded on an ALREADY refunded or completed booking must NOT corrupt status or issue duplicate Stripe refund', async () => {
  const env = setupAuditEnv();
  try {
    env.seedStandardMarketplace({
      artistId: 'artist_1',
      clientId: 'client_1',
      flashId: 'flash_1',
      depositDollars: 75,
    });

    // Seed a booking that was already completed and its escrow ALREADY released to artist!
    const bookingId = 'INK-COMPLETED-001';
    env.db.seed(`bookings/${bookingId}`, {
      id: bookingId,
      bookingId,
      clientId: 'client_1',
      artistId: 'artist_1',
      status: 'completed',
      escrowStatus: 'released',
      depositAmountCents: 7500,
      platformFeeCents: 0,
      totalChargeCents: 7500,
      artistPayoutCents: 7500,
      stripePaymentIntentId: 'pi_completed_001',
      stripeTransferId: 'tr_completed_001',
      selectedDate: '2027-01-26',
      selectedDateKey: '2027-01-26',
      selectedTimeSlot: '11:00 AM',
      startMinutes: 660,
      durationMinutes: 120,
      bufferMinutes: 60,
      endMinutes: 840,
    });

    const lateEvent = {
      id: 'evt_audit_late_pi_completed_001',
      object: 'event',
      type: 'payment_intent.succeeded',
      created: Math.floor(Date.now() / 1000),
      data: {
        object: {
          id: 'pi_completed_001',
          object: 'payment_intent',
          amount: 7500,
          amount_received: 7500,
          currency: 'usd',
          transfer_group: `booking_${bookingId}`,
          latest_charge: 'ch_completed_001',
          metadata: {
            booking_id: bookingId,
            client_id: 'client_1',
            artist_id: 'artist_1',
            deposit_cents: '7500',
            platform_fee_cents: '0',
            total_price_cents: '25000',
            selected_date: '2027-01-26',
            selected_time_slot: '11:00 AM',
          },
        },
      },
    };

    const res = createMockResponse();
    await env.paymentsMod.stripeConnectWebhook(buildSignedWebhookRequest(lateEvent), res);

    const booking = env.db.readRaw(`bookings/${bookingId}`);
    assert.equal(
      env.stripe.calls.refundsCreate.length,
      0,
      'Late payment_intent.succeeded on a COMPLETED booking must NEVER issue a refund after artist payout (F-02)'
    );
    assert.equal(
      booking.status,
      'completed',
      'Completed booking must not be downgraded to overbooked_refund_pending or refunded (F-02)'
    );
    assert.equal(booking.escrowStatus, 'released');
  } finally {
    env.restore();
  }
});

// ============================================================================
// SCENARIO 4: Split-brain failure (Stripe succeeds, Firestore transaction fails)
// ============================================================================
test('Scenario 4a: Split-brain in releaseEscrowPayout (Stripe transfer succeeds, Firestore finalize tx fails) logs transferId and allows safe recovery instead of permanent releasing deadlock', async () => {
  const env = setupAuditEnv();
  const errorLogs = [];
  const origConsoleError = console.error;
  console.error = (...args) => errorLogs.push(args.map(String).join(' '));
  try {
    env.seedStandardMarketplace({
      artistId: 'artist_1',
      clientId: 'client_1',
      artistStripeAccountId: 'acct_artist_verified_01',
    });

    const bookingId = 'INK-SPLIT-ESCROW-001';
    env.db.seed(`bookings/${bookingId}`, {
      id: bookingId,
      bookingId,
      clientId: 'client_1',
      artistId: 'artist_1',
      status: 'deposit_confirmed',
      escrowStatus: 'held',
      artistPayoutCents: 7500,
      depositPaidCents: 7500,
      chargeId: 'ch_split_001',
      transferGroup: `booking_${bookingId}`,
      flashTitle: 'Sacred Dagger',
      clientName: 'Alex',
      artistName: 'Maya',
    });

    // Fail ONLY the second transaction (after stripe.transfers.create has succeeded).
    env.db.txFailRule = () => env.stripe.calls.transfersCreate.length > 0;

    await assert.rejects(
      () =>
        env.escrowMod.releaseEscrowPayout.run({
          auth: makeAuth('client_1'),
          data: { bookingId },
        }),
      /Firestore transaction failure|reconciliation|released/i
    );

    assert.equal(env.stripe.calls.transfersCreate.length, 1, 'Stripe transfer did succeed');
    const createdTransferId = 'tr_test_audit_1';

    // 1. Failure MUST be explicitly logged with the transferId & bookingId for recovery.
    assert.ok(
      errorLogs.some((line) => line.includes(createdTransferId) && line.includes(bookingId)),
      `Split-brain transfer failure MUST log transferId (${createdTransferId}) and bookingId for recovery (F-03)`
    );

    // 2. Clear Firestore outage and retry releaseEscrowPayout: must NOT stay permanently deadlocked in `releasing`!
    env.db.txFailRule = null;
    const retryRes = await env.escrowMod.releaseEscrowPayout.run({
      auth: makeAuth('client_1'),
      data: { bookingId },
    });
    assert.equal(
      retryRes.released,
      true,
      'Retry after Firestore recovery must reconcile cleanly using idempotent Stripe transfer instead of aborting forever in releasing lock (F-03)'
    );
    const finalized = env.db.readRaw(`bookings/${bookingId}`);
    assert.equal(finalized.escrowStatus, 'released');
    assert.equal(finalized.stripeTransferId, createdTransferId);
  } finally {
    console.error = origConsoleError;
    env.restore();
  }
});

test('Scenario 4b: Split-brain in stripeConnectWebhook (paid deposit with Firestore tx failure or missing metadata) surfaces error for recovery instead of silently dropping', async () => {
  const env = setupAuditEnv();
  const errorLogs = [];
  const origConsoleError = console.error;
  console.error = (...args) => errorLogs.push(args.map(String).join(' '));
  try {
    env.seedStandardMarketplace({ artistId: 'artist_1', clientId: 'client_1' });

    // Case 1: Paid PaymentIntent with missing booking_id metadata must NOT silently return 200 with zero logs!
    const orphanEvent = {
      id: 'evt_audit_orphan_pi_001',
      object: 'event',
      type: 'payment_intent.succeeded',
      created: Math.floor(Date.now() / 1000),
      data: {
        object: {
          id: 'pi_paid_orphan_001',
          object: 'payment_intent',
          amount: 7500,
          amount_received: 7500,
          currency: 'usd',
          metadata: {}, // missing booking_id / client_id / artist_id
        },
      },
    };
    const orphanRes = createMockResponse();
    await env.paymentsMod.stripeConnectWebhook(buildSignedWebhookRequest(orphanEvent), orphanRes);

    assert.ok(
      errorLogs.some((line) => line.includes('pi_paid_orphan_001')),
      'Paid PaymentIntent with missing metadata must be explicitly logged/surfaced instead of silently dropped with HTTP 200 (F-03)'
    );

    // Case 2: Overbooked refund where Stripe refund succeeds but post-refund Firestore tx fails -> retry MUST NOT return 200 duplicate leaving booking stuck!
    const bookingId = 'INK-OVERBOOK-SPLIT';
    env.db.seed(`bookings/${bookingId}`, {
      id: bookingId,
      bookingId,
      clientId: 'client_1',
      artistId: 'artist_1',
      status: 'canceled', // forces reject_stale -> overbooked_refund
      escrowStatus: 'canceled',
      depositAmountCents: 7500,
      platformFeeCents: 0,
      promoReserved: true,
      promoRestored: false,
    });

    const overbookEvent = {
      id: 'evt_audit_overbook_split_001',
      object: 'event',
      type: 'payment_intent.succeeded',
      created: Math.floor(Date.now() / 1000),
      data: {
        object: {
          id: 'pi_overbook_split_001',
          object: 'payment_intent',
          amount: 7500,
          amount_received: 7500,
          currency: 'usd',
          metadata: {
            booking_id: bookingId,
            client_id: 'client_1',
            artist_id: 'artist_1',
            deposit_cents: '7500',
            platform_fee_cents: '0',
          },
        },
      },
    };

    // Fail the second Firestore transaction (post-refund update).
    env.db.txFailRule = () => env.stripe.calls.refundsCreate.length > 0;
    const splitRes = createMockResponse();
    await assert.rejects(
      () =>
        env.paymentsMod.stripeConnectWebhook(
          buildSignedWebhookRequest(overbookEvent),
          splitRes
        ),
      /Firestore transaction failure/i
    );
    assert.equal(env.stripe.calls.refundsCreate.length, 1);

    // Clear Firestore failure and simulate Stripe retrying the same webhook event.id!
    env.db.txFailRule = null;
    const retryRes = createMockResponse();
    await env.paymentsMod.stripeConnectWebhook(
      buildSignedWebhookRequest(overbookEvent),
      retryRes
    );
    const finalBooking = env.db.readRaw(`bookings/${bookingId}`);
    assert.equal(
      finalBooking.status,
      'refunded',
      'Stripe webhook retry after post-refund Firestore failure must finish updating booking to refunded instead of short-circuiting on premature processed marker (F-03)'
    );
    assert.equal(finalBooking.promoRestored, true);
  } finally {
    console.error = origConsoleError;
    env.restore();
  }
});

// ============================================================================
// SCENARIO 5: Client tamper rejection (Server math + REAL firestore.rules)
// ============================================================================
test('Scenario 5a: createPaymentIntent ignores tampered client deposit/amount/Stripe destination and clamps/ignores tampered durationMinutes', async () => {
  const env = setupAuditEnv();
  try {
    env.seedStandardMarketplace({
      artistId: 'artist_1',
      clientId: 'client_1',
      flashId: 'flash_1',
      depositDollars: 75,
      fullPriceDollars: 250,
      artistStripeAccountId: 'acct_artist_verified_01',
      estimatedTime: '', // empty estimatedTime exposes fallback to client durationMinutes!
    });

    const res = await env.paymentsMod.createPaymentIntent.run({
      auth: makeAuth('client_1'),
      data: {
        currency: 'usd',
        artistId: 'artist_1',
        flashId: 'flash_1',
        selectedDate: '2027-02-01',
        selectedTimeSlot: '11:00 AM',
        startMinutes: 660,
        // Tampered attacker fields:
        amount: 1,
        deposit: 1,
        depositCents: 1,
        totalChargeCents: 1,
        platformFeeCents: 0,
        artistStripeAccountId: 'acct_attacker_999',
        durationMinutes: 1, // Attempt to shrink 2-hour slot to 1 minute!
        bufferMinutes: 0, // Attempt to remove 1-hour cleanup buffer!
      },
    });

    assert.equal(res.depositCents, 7500, 'Server must compute $75.00 deposit from Firestore, never client payload');
    assert.equal(res.totalChargeCents, 7500);
    const piCall = env.stripe.calls.paymentIntentsCreate[0];
    assert.equal(piCall.params.amount, 7500);
    assert.equal(piCall.params.metadata.artist_stripe_account_id, 'acct_artist_verified_01');
    const booking = env.db.readRaw(`bookings/${res.bookingId}`);
    assert.equal(booking.artistPayoutCents, 7500);
    assert.equal(booking.bufferMinutes, 60, 'Server must preserve artist 1-hour cleanup buffer despite client bufferMinutes=0');
    assert.equal(
      booking.durationMinutes,
      120,
      'Server must fall back to artist schedule slotDurationMinutes (120), never trusting client-tampered durationMinutes=1 (F-10)'
    );
  } finally {
    env.restore();
  }
});

test('Scenario 5b: REAL firebase/firestore.rules rejects direct client writes to booking status, escrow, scheduling/promo fields, and deposit-gated chat fields', async () => {
  const emulatorHost = process.env.FIRESTORE_EMULATOR_HOST;
  assert.ok(
    emulatorHost,
    'FIRESTORE_EMULATOR_HOST must be set (run via firebase emulators:exec --only firestore --project demo-flash-ink-audit --config functions/test/stripe_audit/firebase.audit.json)'
  );

  const baseUrl = `http://${emulatorHost}/v1/projects/demo-flash-ink-audit/databases/(default)/documents`;
  const adminHeaders = {
    Authorization: 'Bearer owner',
    'Content-Type': 'application/json',
  };

  const clientJwt = buildEmulatorJwt({ uid: 'client_tamper_1', isArtist: false, ageVerified: true });
  const artistJwt = buildEmulatorJwt({ uid: 'artist_tamper_1', isArtist: true, ageVerified: true });
  const clientHeaders = {
    Authorization: `Bearer ${clientJwt}`,
    'Content-Type': 'application/json',
  };
  const artistHeaders = {
    Authorization: `Bearer ${artistJwt}`,
    'Content-Type': 'application/json',
  };

  // Seed user, pending booking, appointment, and artist-initiated unconfirmed chat via Admin bypass.
  const seedDoc = async (docPath, obj) => {
    const r = await fetch(`${baseUrl}/${docPath}`, {
      method: 'PATCH',
      headers: adminHeaders,
      body: JSON.stringify(toFirestoreFields(obj)),
    });
    assert.equal(r.status, 200, `Admin seed failed for ${docPath}: ${await r.text()}`);
  };

  await seedDoc('users/client_tamper_1', {
    uid: 'client_tamper_1',
    ageVerified: true,
    ageBlocked: false,
    free_bookings_remaining: 0,
  });
  await seedDoc('bookings/INK-TAMPER-1', {
    id: 'INK-TAMPER-1',
    clientId: 'client_tamper_1',
    artistId: 'artist_tamper_1',
    status: 'pending_payment',
    escrowStatus: 'pending',
    depositAmount: 75,
    depositAmountCents: 7500,
    depositPaidCents: 0,
    artistPayoutCents: 7500,
    selectedDate: '2026-12-17',
    startMinutes: 660,
    durationMinutes: 120,
    bufferMinutes: 60,
    endMinutes: 840,
    promoReserved: false,
    promoRestored: false,
    chargeId: 'ch_real_1',
    paymentIntentId: 'pi_real_1',
    stripePaymentIntentId: 'pi_real_1',
  });
  await seedDoc('appointments/cal_INK-TAMPER-1', {
    id: 'cal_INK-TAMPER-1',
    bookingId: 'INK-TAMPER-1',
    clientId: 'client_tamper_1',
    artistId: 'artist_tamper_1',
    status: 'confirmed',
    escrowStatus: 'held',
    depositPaid: 75,
  });
  await seedDoc('chats/dm_client_tamper_1_artist_tamper_1', {
    id: 'dm_client_tamper_1_artist_tamper_1',
    clientId: 'client_tamper_1',
    artistId: 'artist_tamper_1',
    participants: ['client_tamper_1', 'artist_tamper_1'],
    depositConfirmed: false,
    status: 'pending',
  });

  const patchAs = async (docPath, fieldsObj, headers) => {
    const mask = Object.keys(fieldsObj)
      .map((k) => `updateMask.fieldPaths=${encodeURIComponent(k)}`)
      .join('&');
    return fetch(`${baseUrl}/${docPath}?${mask}`, {
      method: 'PATCH',
      headers,
      body: JSON.stringify(toFirestoreFields(fieldsObj)),
    });
  };

  // 1. Direct client booking CREATE must be denied (403).
  const createBookingRes = await fetch(
    `${baseUrl}/bookings?documentId=INK-FORGED-CREATE`,
    {
      method: 'POST',
      headers: clientHeaders,
      body: JSON.stringify(
        toFirestoreFields({
          clientId: 'client_tamper_1',
          artistId: 'artist_tamper_1',
          status: 'deposit_confirmed',
          escrowStatus: 'held',
        })
      ),
    }
  );
  assert.equal(createBookingRes.status, 403, 'Client create on bookings must be denied');

  // 2. Direct client self-confirmation of booking status / escrowStatus must be denied (403).
  assert.equal(
    (await patchAs('bookings/INK-TAMPER-1', { status: 'deposit_confirmed' }, clientHeaders)).status,
    403,
    'Client mutating bookings.status must be denied'
  );
  assert.equal(
    (await patchAs('bookings/INK-TAMPER-1', { escrowStatus: 'released' }, clientHeaders)).status,
    403,
    'Client mutating bookings.escrowStatus must be denied'
  );
  assert.equal(
    (await patchAs('bookings/INK-TAMPER-1', { artistPayoutCents: 1 }, clientHeaders)).status,
    403,
    'Client mutating bookings.artistPayoutCents must be denied'
  );

  // 3. Direct client chat create with unconfirmed booking must be denied (403).
  const createChatRes = await fetch(
    `${baseUrl}/chats?documentId=dm_client_tamper_1_artist_other`,
    {
      method: 'POST',
      headers: clientHeaders,
      body: JSON.stringify(
        toFirestoreFields({
          clientId: 'client_tamper_1',
          artistId: 'artist_other',
          participants: ['client_tamper_1', 'artist_other'],
          bookingId: 'INK-TAMPER-1',
          depositConfirmed: true,
        })
      ),
    }
  );
  assert.equal(createChatRes.status, 403, 'Client creating chat for pending_payment booking must be denied');

  // 4. Direct client writes to scheduling, promo, and payment-link fields on bookings/{id} MUST be denied (F-01)!
  const tamperChecks = [
    ['bookings.selectedDate (48h refund policy bypass)', 'bookings/INK-TAMPER-1', { selectedDate: '2030-01-01' }, clientHeaders],
    ['bookings.bufferMinutes (1-hour cleanup buffer bypass)', 'bookings/INK-TAMPER-1', { bufferMinutes: 0 }, clientHeaders],
    ['bookings.promoReserved (infinite promo credit mint)', 'bookings/INK-TAMPER-1', { promoReserved: true }, clientHeaders],
    ['bookings.depositPaidCents (payment amount tamper)', 'bookings/INK-TAMPER-1', { depositPaidCents: 999999 }, clientHeaders],
    ['bookings.chargeId (Stripe transfer source_transaction tamper)', 'bookings/INK-TAMPER-1', { chargeId: 'ch_forged' }, clientHeaders],
    ['bookings.paymentIntentId (refund target tamper)', 'bookings/INK-TAMPER-1', { paymentIntentId: 'pi_forged' }, clientHeaders],
    ['chats.depositConfirmed (unlock deposit-gated messaging flag)', 'chats/dm_client_tamper_1_artist_tamper_1', { depositConfirmed: true }, clientHeaders],
    ['appointments.escrowStatus (artist self-releasing escrow UI)', 'appointments/cal_INK-TAMPER-1', { escrowStatus: 'released' }, artistHeaders],
  ];

  const bypassed = [];
  for (const [label, path, patch, headers] of tamperChecks) {
    const r = await patchAs(path, patch, headers);
    if (r.status !== 403) {
      bypassed.push(`${label} -> HTTP ${r.status}`);
    }
  }
  assert.deepEqual(
    bypassed,
    [],
    `CRITICAL/HIGH Firestore Rules bypasses detected (F-01 / F-09): ${bypassed.join('; ')}`
  );
});
