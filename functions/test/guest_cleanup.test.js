const test = require('node:test');
const assert = require('node:assert/strict');

const {
  deleteGuestSession,
  cleanupStaleGuestSessions,
} = require('../lib/index');
const {
  GUEST_SESSION_TTL_MS,
  executeDeleteGuestSession,
  executeCleanupStaleGuestSessions,
} = require('../lib/auth');

const createFakeGuestFirestore = (initialDocs = {}) => {
  const store = new Map(
    Object.entries(initialDocs).map(([id, data]) => [id, { ...data }])
  );
  const deletedIds = [];
  const healedWrites = [];

  const makeDocRef = (id) => ({
    id,
    path: `users/${id}`,
    get: async () => ({
      exists: store.has(id),
      data: () => (store.has(id) ? store.get(id) : undefined),
    }),
    delete: async () => {
      store.delete(id);
      deletedIds.push(id);
    },
    set: async (payload, options) => {
      healedWrites.push({ id, payload, options });
      const current = store.get(id) || {};
      const next = { ...current, ...payload };
      if (payload.expiresAt && typeof payload.expiresAt === 'object') {
        delete next.expiresAt;
      }
      store.set(id, next);
    },
  });

  const firestore = {
    collection: (name) => {
      assert.equal(name, 'users');
      return {
        doc: (id) => makeDocRef(id),
        where: (field, op, value) => {
          assert.equal(field, 'isAnonymous');
          assert.equal(op, '==');
          assert.equal(value, true);
          return {
            get: async () => ({
              docs: Array.from(store.entries())
                .filter(([, data]) => data.isAnonymous === true)
                .map(([id, data]) => ({
                  id,
                  ref: makeDocRef(id),
                  data: () => data,
                })),
            }),
          };
        },
      };
    },
    batch: () => {
      const staged = [];
      return {
        delete: (ref) => staged.push(ref),
        commit: async () => {
          for (const ref of staged) {
            await ref.delete();
          }
        },
      };
    },
  };

  return { firestore, store, deletedIds, healedWrites };
};

test('guest cleanup functions are exported from entrypoint', () => {
  assert.equal(typeof deleteGuestSession, 'function');
  assert.equal(typeof cleanupStaleGuestSessions, 'function');
});

test('executeDeleteGuestSession: rejects unauthenticated, permanent, and upgraded callers', async () => {
  const { firestore } = createFakeGuestFirestore({
    upgraded_1: { isAnonymous: false },
  });
  const baseDeps = {
    firestore,
    deleteAuthUser: async () => {
      throw new Error('deleteAuthUser must not run');
    },
    cleanupStorage: async () => {
      throw new Error('cleanupStorage must not run');
    },
  };

  await assert.rejects(
    () => executeDeleteGuestSession(undefined, baseDeps),
    (err) => err.code === 'unauthenticated'
  );

  await assert.rejects(
    () =>
      executeDeleteGuestSession(
        {
          uid: 'perm_1',
          token: { firebase: { sign_in_provider: 'google.com' } },
        },
        baseDeps
      ),
    (err) => err.code === 'permission-denied'
  );

  await assert.rejects(
    () =>
      executeDeleteGuestSession(
        {
          uid: 'upgraded_1',
          token: { firebase: { sign_in_provider: 'anonymous' } },
        },
        baseDeps
      ),
    (err) => err.code === 'failed-precondition'
  );
});

test('executeDeleteGuestSession: deletes Auth user, Firestore user doc, and runs storage cleanup', async () => {
  const events = [];
  const { firestore, store } = createFakeGuestFirestore({
    guest_abc: { uid: 'guest_abc', isAnonymous: true },
  });

  const result = await executeDeleteGuestSession(
    {
      uid: 'guest_abc',
      token: { firebase: { sign_in_provider: 'anonymous' } },
    },
    {
      firestore,
      deleteAuthUser: async (uid) => {
        events.push(`auth:delete:${uid}`);
      },
      cleanupStorage: async (uid) => {
        events.push(`storage:cleanup:${uid}`);
      },
    }
  );

  assert.deepEqual(result, { deleted: true, uid: 'guest_abc' });
  assert.equal(store.has('guest_abc'), false);
  assert.deepEqual(events, [
    'auth:delete:guest_abc',
    'storage:cleanup:guest_abc',
  ]);
});

test('executeCleanupStaleGuestSessions: purges expired/old guests, skips active guests, and heals upgraded accounts', async () => {
  const nowMs = Date.UTC(2026, 11, 10, 0, 0, 0);
  const { firestore, store, deletedIds, healedWrites } =
    createFakeGuestFirestore({
      guest_expired_ttl: {
        isAnonymous: true,
        expiresAt: { toMillis: () => nowMs - 1000 },
      },
      guest_old_no_ttl: {
        isAnonymous: true,
        createdAt: { toMillis: () => nowMs - GUEST_SESSION_TTL_MS - 1000 },
      },
      guest_orphan_no_auth: {
        isAnonymous: true,
        expiresAt: { toMillis: () => nowMs - 5000 },
      },
      guest_active: {
        isAnonymous: true,
        expiresAt: { toMillis: () => nowMs + 60_000 },
      },
      guest_upgraded_stale_flag: {
        isAnonymous: true,
        expiresAt: { toMillis: () => nowMs - 5000 },
      },
    });

  const deletedAuthUids = [];
  const cleanedStorageUids = [];

  const summary = await executeCleanupStaleGuestSessions({
    firestore,
    nowMs: () => nowMs,
    getAuthUser: async (uid) => {
      if (uid === 'guest_orphan_no_auth') {
        const err = new Error('not found');
        err.code = 'auth/user-not-found';
        throw err;
      }
      if (uid === 'guest_upgraded_stale_flag') {
        return { providerData: [{ providerId: 'google.com' }] };
      }
      return { providerData: [] };
    },
    deleteAuthUser: async (uid) => {
      deletedAuthUids.push(uid);
    },
    cleanupStorage: async (uid) => {
      cleanedStorageUids.push(uid);
    },
  });

  assert.deepEqual(summary, {
    scanned: 5,
    deleted: 3,
    healedPermanent: 1,
    skippedActive: 1,
    errors: 0,
  });

  assert.deepEqual(deletedAuthUids.sort(), [
    'guest_expired_ttl',
    'guest_old_no_ttl',
  ]);
  assert.deepEqual(deletedIds.sort(), [
    'guest_expired_ttl',
    'guest_old_no_ttl',
    'guest_orphan_no_auth',
  ]);
  assert.deepEqual(cleanedStorageUids.sort(), [
    'guest_expired_ttl',
    'guest_old_no_ttl',
    'guest_orphan_no_auth',
  ]);
  assert.equal(store.has('guest_active'), true);
  assert.equal(store.has('guest_upgraded_stale_flag'), true);
  assert.equal(store.get('guest_upgraded_stale_flag').isAnonymous, false);
  assert.equal(healedWrites.length, 1);
  assert.equal(healedWrites[0].id, 'guest_upgraded_stale_flag');
});
