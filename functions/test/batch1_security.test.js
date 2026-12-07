const test = require('node:test');
const assert = require('node:assert/strict');

const {
  resolveArtistMinDepositCents,
  validatePayableCustomRequest,
} = require('../lib/payments');
const { resolveWaitlistEntries } = require('../lib/notifications');
const { deleteUserAccount } = require('../lib/index');
const { buildUserStorageCleanupTargets } = require('../lib/auth');

const UNPAYABLE_MESSAGE =
  'This custom request has not been quoted by the artist yet or is no longer payable.';

test('resolveArtistMinDepositCents: respects valid minDeposit, $20 floor, and $50 default', () => {
  assert.equal(resolveArtistMinDepositCents({ minDeposit: 75 }), 7500);
  assert.equal(resolveArtistMinDepositCents({ minDeposit: 25 }), 2500);
  assert.equal(resolveArtistMinDepositCents({ minDeposit: 20 }), 2000);
  assert.equal(resolveArtistMinDepositCents({ minDeposit: 5 }), 2000);
  assert.equal(resolveArtistMinDepositCents({ minDeposit: 0 }), 5000);
  assert.equal(resolveArtistMinDepositCents({ minDeposit: -10 }), 5000);
  assert.equal(resolveArtistMinDepositCents({}), 5000);
});

test('validatePayableCustomRequest: accepts quoted and accepted requests meeting minDeposit', () => {
  const quoted = validatePayableCustomRequest({
    reqData: {
      clientId: 'client_1',
      artistId: 'artist_1',
      status: 'quoted',
      deposit: 100,
      estimatedPrice: 350,
    },
    artistData: { minDeposit: 75 },
    clientUid: 'client_1',
    targetArtistId: 'artist_1',
  });
  assert.deepEqual(quoted, {
    depositCents: 10000,
    totalPriceCents: 35000,
    minDepositCents: 7500,
    status: 'quoted',
  });

  const accepted = validatePayableCustomRequest({
    reqData: {
      clientId: 'client_1',
      artistId: 'artist_1',
      status: ' Accepted ',
      deposit: 25,
    },
    artistData: { minDeposit: 25 },
    clientUid: 'client_1',
    targetArtistId: 'artist_1',
  });
  assert.deepEqual(accepted, {
    depositCents: 2500,
    totalPriceCents: 7500,
    minDepositCents: 2500,
    status: 'accepted',
  });

  const defaultedDeposit = validatePayableCustomRequest({
    reqData: {
      clientId: 'client_1',
      artistId: 'artist_1',
      status: 'quoted',
    },
    artistData: { minDeposit: 60 },
    clientUid: 'client_1',
    targetArtistId: 'artist_1',
  });
  assert.deepEqual(defaultedDeposit, {
    depositCents: 6000,
    totalPriceCents: 18000,
    minDepositCents: 6000,
    status: 'quoted',
  });
});

test('validatePayableCustomRequest: rejects unquoted or non-payable statuses', () => {
  for (const status of [
    'pending',
    'declined',
    'booked',
    'paid',
    'completed',
    'cancelled',
    '',
    undefined,
  ]) {
    assert.throws(
      () =>
        validatePayableCustomRequest({
          reqData: {
            clientId: 'client_1',
            artistId: 'artist_1',
            status,
            deposit: 100,
          },
          artistData: { minDeposit: 50 },
          clientUid: 'client_1',
          targetArtistId: 'artist_1',
        }),
      (err) => {
        assert.equal(err.code, 'failed-precondition');
        assert.equal(err.message, UNPAYABLE_MESSAGE);
        return true;
      },
      `Expected status=${String(status)} to be rejected`
    );
  }
});

test('validatePayableCustomRequest: rejects mismatched clientId or artistId', () => {
  assert.throws(
    () =>
      validatePayableCustomRequest({
        reqData: {
          clientId: 'other_client',
          artistId: 'artist_1',
          status: 'quoted',
          deposit: 100,
        },
        artistData: { minDeposit: 50 },
        clientUid: 'client_1',
        targetArtistId: 'artist_1',
      }),
    (err) => {
      assert.equal(err.code, 'permission-denied');
      return true;
    }
  );

  assert.throws(
    () =>
      validatePayableCustomRequest({
        reqData: {
          clientId: 'client_1',
          artistId: 'other_artist',
          status: 'quoted',
          deposit: 100,
        },
        artistData: { minDeposit: 50 },
        clientUid: 'client_1',
        targetArtistId: 'artist_1',
      }),
    (err) => {
      assert.equal(err.code, 'permission-denied');
      return true;
    }
  );
});

test('validatePayableCustomRequest: rejects deposits below artist minDeposit or $20 floor', () => {
  assert.throws(
    () =>
      validatePayableCustomRequest({
        reqData: {
          clientId: 'client_1',
          artistId: 'artist_1',
          status: 'quoted',
          deposit: 49,
        },
        artistData: { minDeposit: 50 },
        clientUid: 'client_1',
        targetArtistId: 'artist_1',
      }),
    (err) => {
      assert.equal(err.code, 'failed-precondition');
      assert.match(err.message, /\$50\.00/);
      return true;
    }
  );

  assert.throws(
    () =>
      validatePayableCustomRequest({
        reqData: {
          clientId: 'client_1',
          artistId: 'artist_1',
          status: 'quoted',
          deposit: 15,
        },
        artistData: { minDeposit: 5 },
        clientUid: 'client_1',
        targetArtistId: 'artist_1',
      }),
    (err) => {
      assert.equal(err.code, 'failed-precondition');
      assert.match(err.message, /\$20\.00/);
      return true;
    }
  );

  assert.throws(
    () =>
      validatePayableCustomRequest({
        reqData: {
          clientId: 'client_1',
          artistId: 'artist_1',
          status: 'accepted',
          deposit: 0,
        },
        artistData: { minDeposit: 50 },
        clientUid: 'client_1',
        targetArtistId: 'artist_1',
      }),
    (err) => {
      assert.equal(err.code, 'failed-precondition');
      return true;
    }
  );

  assert.throws(
    () =>
      validatePayableCustomRequest({
        reqData: {
          clientId: 'client_1',
          artistId: 'artist_1',
          status: 'quoted',
          deposit: Number.NaN,
        },
        artistData: { minDeposit: 50 },
        clientUid: 'client_1',
        targetArtistId: 'artist_1',
      }),
    (err) => {
      assert.equal(err.code, 'failed-precondition');
      return true;
    }
  );
});

test('resolveWaitlistEntries: prefers private waitlist doc over legacy artist doc', () => {
  const privateEntries = [{ flashUserId: 'vip_1', status: 'waiting' }];
  const legacyEntries = [{ flashUserId: 'stale_1', status: 'waiting' }];

  assert.deepEqual(
    resolveWaitlistEntries(
      { waitlistEntries: privateEntries },
      { waitlistEntries: legacyEntries }
    ),
    privateEntries
  );
});

test('resolveWaitlistEntries: empty private waitlist doc does not fall back to stale legacy entries', () => {
  const legacyEntries = [{ flashUserId: 'stale_1', status: 'waiting' }];

  assert.deepEqual(
    resolveWaitlistEntries(
      { waitlistEntries: [] },
      { waitlistEntries: legacyEntries }
    ),
    []
  );
  assert.deepEqual(
    resolveWaitlistEntries({}, { waitlistEntries: legacyEntries }),
    []
  );
});

test('resolveWaitlistEntries: falls back to legacy artistData.waitlistEntries only when private doc is absent', () => {
  const legacyEntries = [{ flashUserId: 'legacy_1', status: 'waiting' }];

  assert.deepEqual(
    resolveWaitlistEntries(null, { waitlistEntries: legacyEntries }),
    legacyEntries
  );
  assert.deepEqual(
    resolveWaitlistEntries(undefined, { waitlistEntries: legacyEntries }),
    legacyEntries
  );
  assert.deepEqual(resolveWaitlistEntries(null, {}), []);
});

test('deleteUserAccount: exported from functions entrypoint', () => {
  assert.equal(typeof deleteUserAccount, 'function');
});

test('buildUserStorageCleanupTargets: covers flat profile files and user/artist storage folders', () => {
  const targets = buildUserStorageCleanupTargets('uid_123');
  assert.ok(targets.filePaths.includes('user_profiles/uid_123.jpg'));
  assert.ok(targets.filePaths.includes('user_profiles/uid_123.png'));
  assert.ok(targets.filePaths.includes('artist_profiles/uid_123.jpg'));
  assert.ok(targets.filePaths.includes('artist_profiles/uid_123.png'));
  assert.ok(targets.prefixes.includes('artists/uid_123/flash/'));
  assert.ok(targets.prefixes.includes('artist_portfolios/uid_123/'));
  assert.ok(targets.prefixes.includes('user_profiles/uid_123/'));
  assert.ok(targets.prefixes.includes('artist_profiles/uid_123/'));
});
