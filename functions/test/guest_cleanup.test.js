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

  const buildQuery = ({ limitCount = null, afterId = null } = {}) => ({
    orderBy: () => buildQuery({ limitCount, afterId }),
    limit: (n) => buildQuery({ limitCount: n, afterId }),
    startAfter: (cursorDoc) =>
      buildQuery({ limitCount, afterId: cursorDoc.id }),
    get: async () => {
      let entries = Array.from(store.entries())
        .filter(([, data]) => data.isAnonymous === true)
        .sort(([a], [b]) => a.localeCompare(b));

      if (afterId !== null) {
        entries = entries.filter(([id]) => id.localeCompare(afterId) > 0);
      }
      if (limitCount !== null) {
        entries = entries.slice(0, limitCount);
      }

      return {
        docs: entries.map(([id, data]) => ({
          id,
          ref: makeDocRef(id),
          data: () => data,
        })),
      };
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
          return buildQuery();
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

test('executeDeleteGuestSession: rejects unauthenticated, permanent, and Firestore-upgraded callers', async () => {
  const { firestore } = createFakeGuestFirestore({
    upgraded_1: { isAnonymous: false },
  });
  const baseDeps = {
    firestore,
    getAuthUser: async () => {
      throw new Error('getAuthUser must not run when rejected early');
    },
    deleteAuthUser: async () => {
      throw new Error('deleteAuthUser must not run');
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

test('executeDeleteGuestSession: rejects stale anonymous JWT when Firebase Auth shows linked provider and heals Firestore doc', async () => {
  const { firestore, store, healedWrites } = createFakeGuestFirestore({
    stale_token_uid: {
      uid: 'stale_token_uid',
      isAnonymous: true,
      expiresAt: { toMillis: () => 999999 },
    },
  });

  let deleteAuthCalled = false;

  await assert.rejects(
    () =>
      executeDeleteGuestSession(
        {
          uid: 'stale_token_uid',
          token: { firebase: { sign_in_provider: 'anonymous' } },
        },
        {
          firestore,
          getAuthUser: async () => ({
            providerData: [{ providerId: 'google.com' }],
          }),
          deleteAuthUser: async () => {
            deleteAuthCalled = true;
          },
        }
      ),
    (err) => err.code === 'failed-precondition'
  );

  assert.equal(deleteAuthCalled, false);
  assert.equal(store.has('stale_token_uid'), true);
  assert.equal(store.get('stale_token_uid').isAnonymous, false);
  assert.equal('expiresAt' in store.get('stale_token_uid'), false);
  assert.equal(healedWrites.length, 1);
});

test('executeDeleteGuestSession: deletes Auth user and Firestore doc for true anonymous session (and handles missing Auth user)', async () => {
  const events = [];
  const { firestore, store } = createFakeGuestFirestore({
    guest_abc: { uid: 'guest_abc', isAnonymous: true },
    guest_orphan: { uid: 'guest_orphan', isAnonymous: true },
  });

  const result = await executeDeleteGuestSession(
    {
      uid: 'guest_abc',
      token: { firebase: { sign_in_provider: 'anonymous' } },
    },
    {
      firestore,
      getAuthUser: async (uid) => {
        events.push(`auth:get:${uid}`);
        return { providerData: [] };
      },
      deleteAuthUser: async (uid) => {
        events.push(`auth:delete:${uid}`);
      },
    }
  );

  assert.deepEqual(result, { deleted: true, uid: 'guest_abc' });
  assert.equal(store.has('guest_abc'), false);
  assert.deepEqual(events, ['auth:get:guest_abc', 'auth:delete:guest_abc']);

  const orphanResult = await executeDeleteGuestSession(
    {
      uid: 'guest_orphan',
      token: { firebase: { sign_in_provider: 'anonymous' } },
    },
    {
      firestore,
      getAuthUser: async () => {
        const err = new Error('not found');
        err.code = 'auth/user-not-found';
        throw err;
      },
      deleteAuthUser: async () => {
        throw new Error('deleteAuthUser should be skipped when already missing');
      },
    }
  );

  assert.deepEqual(orphanResult, { deleted: true, uid: 'guest_orphan' });
  assert.equal(store.has('guest_orphan'), false);
});

test('executeCleanupStaleGuestSessions: paginates across pages, respects sliding Auth activity, cleans legacy docs, and heals upgraded accounts', async () => {
  const nowMs = Date.UTC(2026, 11, 10, 0, 0, 0);
  const recentIso = new Date(nowMs - 2 * 24 * 60 * 60 * 1000).toISOString();
  const staleIso = new Date(nowMs - GUEST_SESSION_TTL_MS - 60_000).toISOString();

  const { firestore, store, deletedIds, healedWrites } =
    createFakeGuestFirestore({
      g1_expired_ttl: {
        isAnonymous: true,
        expiresAt: { toMillis: () => nowMs - 1000 },
      },
      g2_expired_doc_but_recent_auth: {
        isAnonymous: true,
        expiresAt: { toMillis: () => nowMs - 1000 },
      },
      g3_legacy_no_timestamps_stale_auth: {
        isAnonymous: true,
      },
      g4_legacy_no_timestamps_recent_auth: {
        isAnonymous: true,
      },
      g5_orphan_no_auth: {
        isAnonymous: true,
      },
      g6_active_doc_ttl: {
        isAnonymous: true,
        expiresAt: { toMillis: () => nowMs + 60_000 },
      },
      g7_upgraded_stale_flag: {
        isAnonymous: true,
        expiresAt: { toMillis: () => nowMs - 5000 },
      },
    });

  const deletedAuthUids = [];

  const summary = await executeCleanupStaleGuestSessions({
    firestore,
    nowMs: () => nowMs,
    pageSize: 2,
    getAuthUser: async (uid) => {
      if (uid === 'g5_orphan_no_auth') {
        const err = new Error('not found');
        err.code = 'auth/user-not-found';
        throw err;
      }
      if (uid === 'g7_upgraded_stale_flag') {
        return { providerData: [{ providerId: 'apple.com' }] };
      }
      if (
        uid === 'g2_expired_doc_but_recent_auth' ||
        uid === 'g4_legacy_no_timestamps_recent_auth'
      ) {
        return {
          providerData: [],
          metadata: { lastRefreshTime: recentIso },
        };
      }
      return {
        providerData: [],
        metadata: { lastSignInTime: staleIso },
      };
    },
    deleteAuthUser: async (uid) => {
      deletedAuthUids.push(uid);
    },
  });

  assert.deepEqual(summary, {
    scanned: 7,
    deleted: 3,
    healedPermanent: 1,
    skippedActive: 3,
    pagesProcessed: 4,
    errors: 0,
  });

  assert.deepEqual(deletedAuthUids.sort(), [
    'g1_expired_ttl',
    'g3_legacy_no_timestamps_stale_auth',
  ]);
  assert.deepEqual(deletedIds.sort(), [
    'g1_expired_ttl',
    'g3_legacy_no_timestamps_stale_auth',
    'g5_orphan_no_auth',
  ]);
  assert.equal(store.has('g2_expired_doc_but_recent_auth'), true);
  assert.equal(store.has('g4_legacy_no_timestamps_recent_auth'), true);
  assert.equal(store.has('g6_active_doc_ttl'), true);
  assert.equal(store.has('g7_upgraded_stale_flag'), true);
  assert.equal(store.get('g7_upgraded_stale_flag').isAnonymous, false);
  assert.equal(healedWrites.length, 1);
});
