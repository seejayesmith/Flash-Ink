const test = require('node:test');
const assert = require('node:assert/strict');

const {
  resolveArtistMinDepositCents,
  validatePayableCustomRequest,
} = require('../lib/payments');
const { resolveWaitlistEntries } = require('../lib/notifications');
const { deleteUserAccount } = require('../lib/index');
const {
  DELETE_ACCOUNT_MAX_AUTH_AGE_SECONDS,
  buildUserStorageCleanupTargets,
  executeDeleteUserAccount,
  runStorageCleanupForBucket,
} = require('../lib/auth');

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

const createFakeDeleteFirestore = ({
  privateDocs = [],
  usernameDocs = [],
  notificationDocs = [],
  events = [],
} = {}) => {
  const deletedPaths = [];
  const makeRef = (path) => ({
    path,
    collection: (sub) => ({
      doc: (id) => makeRef(`${path}/${sub}/${id}`),
      get: async () => ({
        docs:
          sub === 'private'
            ? privateDocs.map((id) => ({ ref: makeRef(`${path}/${sub}/${id}`) }))
            : [],
      }),
    }),
  });

  const firestore = {
    collection: (name) => ({
      doc: (id) => makeRef(`${name}/${id}`),
      where: () => ({
        get: async () => ({
          docs:
            name === 'usernames'
              ? usernameDocs.map((id) => ({ ref: makeRef(`${name}/${id}`) }))
              : name === 'notifications'
                ? notificationDocs.map((id) => ({
                    ref: makeRef(`${name}/${id}`),
                  }))
                : [],
        }),
      }),
    }),
    batch: () => {
      const staged = [];
      return {
        delete: (ref) => {
          staged.push(ref.path);
        },
        commit: async () => {
          events.push('firestore:commit');
          deletedPaths.push(...staged);
        },
      };
    },
  };

  return { firestore, deletedPaths };
};

test('executeDeleteUserAccount: rejects unauthenticated, anonymous, and stale sessions', async () => {
  const { firestore } = createFakeDeleteFirestore();
  const baseDeps = {
    firestore,
    deleteAuthUser: async () => {
      throw new Error('deleteAuthUser must not run');
    },
    cleanupStorage: async () => {
      throw new Error('cleanupStorage must not run');
    },
    nowSeconds: () => 2000,
  };

  await assert.rejects(
    () => executeDeleteUserAccount(undefined, baseDeps),
    (err) => err.code === 'unauthenticated'
  );

  await assert.rejects(
    () =>
      executeDeleteUserAccount(
        {
          uid: 'guest_1',
          token: {
            auth_time: 1995,
            firebase: { sign_in_provider: 'anonymous' },
          },
        },
        baseDeps
      ),
    (err) =>
      err.code === 'unauthenticated' &&
      /Guest sessions/.test(err.message)
  );

  await assert.rejects(
    () =>
      executeDeleteUserAccount(
        {
          uid: 'stale_user_1',
          token: {
            auth_time: 2000 - DELETE_ACCOUNT_MAX_AUTH_AGE_SECONDS - 1,
            firebase: { sign_in_provider: 'phone' },
          },
        },
        baseDeps
      ),
    (err) =>
      err.code === 'unauthenticated' &&
      err.details?.code === 'requires-recent-login'
  );
});

test('executeDeleteUserAccount: deletes Auth user before Firestore and Storage, and aborts Firestore if Auth fails', async () => {
  const events = [];
  const { firestore, deletedPaths } = createFakeDeleteFirestore({
    privateDocs: ['settings', 'custom_extra'],
    usernameDocs: ['ink_handle'],
    notificationDocs: ['notif_1', 'notif_2'],
    events,
  });

  const result = await executeDeleteUserAccount(
    {
      uid: 'uid_del_1',
      token: {
        auth_time: 1900,
        firebase: { sign_in_provider: 'google.com' },
      },
    },
    {
      firestore,
      nowSeconds: () => 2000,
      deleteAuthUser: async (uid) => {
        events.push(`auth:delete:${uid}`);
      },
      cleanupStorage: async (uid) => {
        events.push(`storage:cleanup:${uid}`);
      },
    }
  );

  assert.deepEqual(result, { deleted: true, uid: 'uid_del_1' });
  assert.deepEqual(events, [
    'auth:delete:uid_del_1',
    'firestore:commit',
    'storage:cleanup:uid_del_1',
  ]);
  assert.ok(deletedPaths.includes('users/uid_del_1'));
  assert.ok(deletedPaths.includes('artists/uid_del_1'));
  assert.ok(deletedPaths.includes('artists/uid_del_1/private/settings'));
  assert.ok(deletedPaths.includes('artists/uid_del_1/private/waitlist'));
  assert.ok(deletedPaths.includes('artists/uid_del_1/private/financials'));
  assert.ok(deletedPaths.includes('artists/uid_del_1/private/custom_extra'));
  assert.ok(deletedPaths.includes('artist_schedules/uid_del_1'));
  assert.ok(deletedPaths.includes('usernames/ink_handle'));
  assert.ok(deletedPaths.includes('notifications/notif_1'));
  assert.ok(deletedPaths.includes('notifications/notif_2'));

  // Auth deletion failure must prevent Firestore and Storage cleanup
  const failEvents = [];
  const failStore = createFakeDeleteFirestore({ events: failEvents });
  await assert.rejects(
    () =>
      executeDeleteUserAccount(
        {
          uid: 'uid_auth_fail',
          token: {
            auth_time: 1990,
            firebase: { sign_in_provider: 'phone' },
          },
        },
        {
          firestore: failStore.firestore,
          nowSeconds: () => 2000,
          deleteAuthUser: async () => {
            const err = new Error('transient auth outage');
            err.code = 'auth/internal-error';
            throw err;
          },
          cleanupStorage: async () => {
            failEvents.push('storage:cleanup');
          },
        }
      ),
    /transient auth outage/
  );
  assert.deepEqual(failEvents, []);
  assert.deepEqual(failStore.deletedPaths, []);
});

test('executeDeleteUserAccount: ignores auth/user-not-found and still cleans up Firestore and Storage', async () => {
  const events = [];
  const { firestore, deletedPaths } = createFakeDeleteFirestore({ events });

  const result = await executeDeleteUserAccount(
    {
      uid: 'uid_missing_auth',
      token: {
        auth_time: 1995,
        firebase: { sign_in_provider: 'emailLink' },
      },
    },
    {
      firestore,
      nowSeconds: () => 2000,
      deleteAuthUser: async () => {
        const err = new Error('not found');
        err.code = 'auth/user-not-found';
        throw err;
      },
      cleanupStorage: async () => {
        events.push('storage:cleanup');
      },
    }
  );

  assert.deepEqual(result, { deleted: true, uid: 'uid_missing_auth' });
  assert.deepEqual(events, ['firestore:commit', 'storage:cleanup']);
  assert.ok(deletedPaths.includes('users/uid_missing_auth'));
});

test('runStorageCleanupForBucket: logs each rejected file or prefix deletion instead of failing silently', async () => {
  const warnings = [];
  const fakeBucket = {
    name: 'flash-ink-app.firebasestorage.app',
    file: (filePath) => ({
      delete: async () => {
        if (filePath.endsWith('.png')) {
          throw new Error(`permission denied on ${filePath}`);
        }
      },
    }),
    deleteFiles: async ({ prefix }) => {
      if (prefix.includes('/flash/')) {
        throw new Error(`bucket error on ${prefix}`);
      }
    },
  };

  const { failedTargets } = await runStorageCleanupForBucket('uid_99', fakeBucket, {
    warn: (...args) => warnings.push(args.join(' ')),
  });

  assert.equal(failedTargets.length, 3);
  assert.ok(failedTargets.includes('file:user_profiles/uid_99.png'));
  assert.ok(failedTargets.includes('file:artist_profiles/uid_99.png'));
  assert.ok(failedTargets.includes('prefix:artists/uid_99/flash/'));
  assert.equal(warnings.length, 3);
});
