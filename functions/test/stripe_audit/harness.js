'use strict';

const assert = require('node:assert/strict');
const Stripe = require('stripe');

// Hard guardrail: abort immediately if any live Stripe key is ever present in env.
for (const [k, v] of Object.entries(process.env)) {
  if (typeof v === 'string' && /\b(sk_live_|pk_live_)/.test(v)) {
    throw new Error(`ABORT: Live Stripe key detected in environment variable ${k}!`);
  }
}

const TEST_STRIPE_SECRET = 'sk_test_flash_ink_audit_local_only_0000';
const TEST_WEBHOOK_SECRET = 'whsec_test_flash_ink_audit_local_only_0000';
const TEST_CONNECT_WEBHOOK_SECRET = 'whsec_test_connect_flash_ink_audit_local_only_0000';

process.env.STRIPE_SECRET_KEY = TEST_STRIPE_SECRET;
process.env.STRIPE_WEBHOOK_SECRET = TEST_WEBHOOK_SECRET;
process.env.STRIPE_CONNECT_WEBHOOK_SECRET = TEST_CONNECT_WEBHOOK_SECRET;

const firebaseMod = require('../../lib/firebase');
const { admin } = firebaseMod;

const realStripe = new Stripe(TEST_STRIPE_SECRET, {
  apiVersion: '2025-02-24.acacia',
});

function cloneValue(val) {
  if (val === null || val === undefined || typeof val !== 'object') return val;
  if (val instanceof admin.firestore.Timestamp) {
    return admin.firestore.Timestamp.fromMillis(val.toMillis());
  }
  if (val instanceof Date) return new Date(val.getTime());
  if (Array.isArray(val)) return val.map(cloneValue);
  const out = {};
  for (const [k, v] of Object.entries(val)) {
    out[k] = cloneValue(v);
  }
  return out;
}

function isSentinel(val, methodName) {
  return (
    val &&
    typeof val === 'object' &&
    (val._methodName === methodName ||
      val.constructor?.name === methodName)
  );
}

function applyTransforms(existingObj, patchObj, { merge = false } = {}) {
  const base = merge && existingObj ? cloneValue(existingObj) : {};
  for (const [k, v] of Object.entries(patchObj || {})) {
    if (v === undefined) continue;
    // Detect firebase-admin FieldValue sentinels.
    if (v && typeof v === 'object' && typeof v._methodName === 'string') {
      const m = v._methodName;
      if (m === 'FieldValue.delete' || m === 'deleteField') {
        delete base[k];
      } else if (m === 'FieldValue.serverTimestamp' || m === 'serverTimestamp') {
        base[k] = admin.firestore.Timestamp.fromMillis(Date.now());
      } else if (m === 'FieldValue.increment' || m === 'increment') {
        const delta = Number(v._operand ?? v.operand ?? 0);
        const prev = typeof base[k] === 'number' ? base[k] : 0;
        base[k] = prev + delta;
      } else if (m === 'FieldValue.arrayUnion' || m === 'arrayUnion') {
        const elems = Array.isArray(v._elements)
          ? v._elements
          : Array.isArray(v.elements)
            ? v.elements
            : [];
        const curr = Array.isArray(base[k]) ? cloneValue(base[k]) : [];
        for (const el of elems) {
          const serialized = JSON.stringify(el);
          if (!curr.some((c) => JSON.stringify(c) === serialized)) {
            curr.push(cloneValue(el));
          }
        }
        base[k] = curr;
      } else {
        base[k] = cloneValue(v);
      }
      continue;
    }
    if (
      merge &&
      v &&
      typeof v === 'object' &&
      !Array.isArray(v) &&
      !(v instanceof admin.firestore.Timestamp) &&
      !(v instanceof Date) &&
      base[k] &&
      typeof base[k] === 'object' &&
      !Array.isArray(base[k]) &&
      !(base[k] instanceof admin.firestore.Timestamp)
    ) {
      base[k] = applyTransforms(base[k], v, { merge: true });
    } else {
      base[k] = cloneValue(v);
    }
  }
  return base;
}

/**
 * Transactional in-memory Firestore implementing true optimistic concurrency
 * (read-set version checks + retry on conflict), nested subcollections, queries,
 * and deterministic fault injection for split-brain failure testing.
 */
class InMemoryFirestore {
  constructor() {
    this.docs = new Map(); // path -> { data, version }
    this.txFailRule = null;
    this.txAttemptCount = 0;
    this.txCommitCount = 0;
    this.delayBeforeCommitMs = 0;
  }

  seed(path, data) {
    const prev = this.docs.get(path);
    this.docs.set(path, {
      data: cloneValue(data),
      version: (prev ? prev.version : 0) + 1,
    });
  }

  readRaw(path) {
    const entry = this.docs.get(path);
    return entry ? cloneValue(entry.data) : null;
  }

  listCollection(prefix) {
    const clean = prefix.replace(/\/+$/, '');
    const depth = clean.split('/').length + 1;
    const results = [];
    for (const [path, entry] of this.docs.entries()) {
      if (path.startsWith(`${clean}/`) && path.split('/').length === depth) {
        const id = path.slice(clean.length + 1);
        results.push({ id, path, data: cloneValue(entry.data) });
      }
    }
    return results;
  }

  _makeSnapshot(ref) {
    const entry = this.docs.get(ref.path);
    return {
      id: ref.id,
      ref,
      exists: Boolean(entry),
      data: () => (entry ? cloneValue(entry.data) : undefined),
    };
  }

  _makeDocRef(path) {
    const self = this;
    const segments = path.split('/');
    const id = segments[segments.length - 1];
    const ref = {
      id,
      path,
      collection: (subName) => self._makeCollectionRef(`${path}/${subName}`),
      get: async () => self._makeSnapshot(ref),
      set: async (data, opts = {}) => {
        const prev = self.docs.get(path);
        const nextData = applyTransforms(prev ? prev.data : null, data, {
          merge: Boolean(opts && opts.merge),
        });
        self.docs.set(path, {
          data: nextData,
          version: (prev ? prev.version : 0) + 1,
        });
      },
      delete: async () => {
        self.docs.delete(path);
      },
    };
    return ref;
  }

  _makeCollectionRef(path) {
    const self = this;
    const filters = [];
    const buildQuery = (activeFilters) => ({
      where: (field, op, value) =>
        buildQuery([...activeFilters, { field, op, value }]),
      get: async () => {
        const items = self.listCollection(path).filter((item) =>
          activeFilters.every((f) => {
            const actual = item.data[f.field];
            if (f.op === '==') return actual === f.value;
            if (f.op === 'in') return Array.isArray(f.value) && f.value.includes(actual);
            return false;
          })
        );
        return {
          empty: items.length === 0,
          size: items.length,
          docs: items.map((item) => {
            const ref = self._makeDocRef(item.path);
            return {
              id: item.id,
              ref,
              exists: true,
              data: () => cloneValue(item.data),
            };
          }),
        };
      },
    });
    return {
      path,
      doc: (id) => self._makeDocRef(`${path}/${id}`),
      where: (field, op, value) => buildQuery([{ field, op, value }]),
      get: () => buildQuery([]).get(),
    };
  }

  collection(name) {
    return this._makeCollectionRef(name);
  }

  async runTransaction(updateFn) {
    const maxAttempts = 5;
    for (let attempt = 1; attempt <= maxAttempts; attempt += 1) {
      this.txAttemptCount += 1;
      const readVersions = new Map();
      const stagedOps = [];

      const tx = {
        get: async (ref) => {
          const entry = this.docs.get(ref.path);
          if (!readVersions.has(ref.path)) {
            readVersions.set(ref.path, entry ? entry.version : 0);
          }
          return {
            id: ref.id,
            ref,
            exists: Boolean(entry),
            data: () => (entry ? cloneValue(entry.data) : undefined),
          };
        },
        set: (ref, data, opts = {}) => {
          stagedOps.push({ type: 'set', path: ref.path, data, opts });
          return tx;
        },
        delete: (ref) => {
          stagedOps.push({ type: 'delete', path: ref.path });
          return tx;
        },
      };

      const result = await updateFn(tx);

      if (this.delayBeforeCommitMs > 0) {
        await new Promise((r) => setTimeout(r, this.delayBeforeCommitMs));
      }

      if (this.txFailRule) {
        const shouldFail =
          typeof this.txFailRule === 'function'
            ? this.txFailRule({ stagedOps, readVersions, attempt })
            : Boolean(this.txFailRule);
        if (shouldFail) {
          const err = new Error('Simulated Firestore transaction failure (UNAVAILABLE)');
          err.code = 14;
          throw err;
        }
      }

      // Optimistic concurrency check: abort & retry if any read doc changed concurrently.
      let conflict = false;
      for (const [docPath, expectedVersion] of readVersions.entries()) {
        const current = this.docs.get(docPath);
        const actualVersion = current ? current.version : 0;
        if (actualVersion !== expectedVersion) {
          conflict = true;
          break;
        }
      }
      if (conflict) {
        if (attempt === maxAttempts) {
          const err = new Error('ABORTED: Too much contention on Firestore transaction.');
          err.code = 10;
          throw err;
        }
        await new Promise((r) => setTimeout(r, 2));
        continue;
      }

      // Atomically apply all staged writes.
      for (const op of stagedOps) {
        const prev = this.docs.get(op.path);
        if (op.type === 'delete') {
          this.docs.delete(op.path);
        } else if (op.type === 'set') {
          const nextData = applyTransforms(prev ? prev.data : null, op.data, {
            merge: Boolean(op.opts && op.opts.merge),
          });
          this.docs.set(op.path, {
            data: nextData,
            version: (prev ? prev.version : 0) + 1,
          });
        }
      }
      this.txCommitCount += 1;
      return result;
    }
  }
}

/**
 * Stateful local Stripe Connect test double.
 * - Preserves REAL `stripe.webhooks.constructEvent` (HMAC-SHA256 verification).
 * - Enforces REAL idempotencyKey semantics on mutating API calls.
 * - Tracks every charge, transfer, refund, payout, and account creation.
 */
class StatefulFakeStripe {
  constructor() {
    this.calls = {
      paymentIntentsCreate: [],
      paymentIntentsCancel: [],
      transfersCreate: [],
      refundsCreate: [],
      payoutsCreate: [],
      accountsCreate: [],
      accountsRetrieve: [],
    };
    this.idempotencyCache = new Map();
    this.refundedPaymentIntents = new Set();
    this.balances = new Map(); // stripeAccount -> available cents
    this.seq = 0;

    // Expose REAL Stripe cryptographic webhook signature verifier!
    this.webhooks = {
      constructEvent: (rawBody, sig, secret) =>
        realStripe.webhooks.constructEvent(rawBody, sig, secret),
    };

    this.paymentIntents = {
      create: async (params, opts = {}) => {
        this.calls.paymentIntentsCreate.push({ params: cloneValue(params), opts: cloneValue(opts) });
        const key = opts && opts.idempotencyKey ? `pi_create:${opts.idempotencyKey}` : null;
        if (key && this.idempotencyCache.has(key)) {
          return cloneValue(this.idempotencyCache.get(key));
        }
        this.seq += 1;
        const pi = {
          id: `pi_test_audit_${this.seq}`,
          client_secret: `pi_test_audit_${this.seq}_secret_local`,
          amount: params.amount,
          currency: params.currency,
          transfer_group: params.transfer_group,
          metadata: cloneValue(params.metadata || {}),
          status: 'requires_payment_method',
        };
        if (key) this.idempotencyCache.set(key, cloneValue(pi));
        return pi;
      },
      cancel: async (id) => {
        this.calls.paymentIntentsCancel.push({ id });
        return { id, status: 'canceled' };
      },
    };

    this.transfers = {
      create: async (params, opts = {}) => {
        this.calls.transfersCreate.push({ params: cloneValue(params), opts: cloneValue(opts) });
        const key = opts && opts.idempotencyKey ? `tr_create:${opts.idempotencyKey}` : null;
        if (key && this.idempotencyCache.has(key)) {
          return cloneValue(this.idempotencyCache.get(key));
        }
        this.seq += 1;
        const tr = {
          id: `tr_test_audit_${this.seq}`,
          amount: params.amount,
          currency: params.currency,
          destination: params.destination,
          transfer_group: params.transfer_group,
          source_transaction: params.source_transaction,
          metadata: cloneValue(params.metadata || {}),
        };
        if (key) this.idempotencyCache.set(key, cloneValue(tr));
        return tr;
      },
    };

    this.refunds = {
      create: async (params, opts = {}) => {
        this.calls.refundsCreate.push({ params: cloneValue(params), opts: cloneValue(opts) });
        const key = opts && opts.idempotencyKey ? `re_create:${opts.idempotencyKey}` : null;
        if (key && this.idempotencyCache.has(key)) {
          return cloneValue(this.idempotencyCache.get(key));
        }
        if (params.payment_intent && this.refundedPaymentIntents.has(params.payment_intent)) {
          const err = new Error(`Charge for ${params.payment_intent} has already been refunded.`);
          err.code = 'charge_already_refunded';
          throw err;
        }
        this.seq += 1;
        if (params.payment_intent) {
          this.refundedPaymentIntents.add(params.payment_intent);
        }
        const refund = {
          id: `re_test_audit_${this.seq}`,
          payment_intent: params.payment_intent,
          status: 'succeeded',
        };
        if (key) this.idempotencyCache.set(key, cloneValue(refund));
        return refund;
      },
    };

    this.balance = {
      retrieve: async (_params, opts = {}) => {
        const avail = this.balances.get(opts.stripeAccount) ?? 15000;
        return {
          available: [{ currency: 'usd', amount: avail }],
          pending: [{ currency: 'usd', amount: 0 }],
        };
      },
    };

    this.payouts = {
      create: async (params, opts = {}) => {
        this.calls.payoutsCreate.push({ params: cloneValue(params), opts: cloneValue(opts) });
        const key = opts && opts.idempotencyKey ? `po_create:${opts.idempotencyKey}` : null;
        if (key && this.idempotencyCache.has(key)) {
          return cloneValue(this.idempotencyCache.get(key));
        }
        this.seq += 1;
        const po = {
          id: `po_test_audit_${this.seq}`,
          amount: params.amount,
          currency: params.currency,
          method: params.method,
          status: 'in_transit',
          arrival_date: Math.floor(Date.now() / 1000) + 1800,
        };
        if (key) this.idempotencyCache.set(key, cloneValue(po));
        return po;
      },
    };

    this.accounts = {
      retrieve: async (id) => {
        this.calls.accountsRetrieve.push({ id });
        return {
          id,
          details_submitted: true,
          charges_enabled: true,
          payouts_enabled: true,
          metadata: {},
          requirements: { currently_due: [] },
          external_accounts: { data: [] },
        };
      },
      create: async (params, opts = {}) => {
        this.calls.accountsCreate.push({ params: cloneValue(params), opts: cloneValue(opts) });
        this.seq += 1;
        return {
          id: `acct_test_audit_${this.seq}`,
          details_submitted: false,
          charges_enabled: false,
          payouts_enabled: false,
          metadata: cloneValue(params.metadata || {}),
          requirements: { currently_due: ['individual.id_number'] },
          external_accounts: { data: [] },
        };
      },
      update: async (id, params) => ({
        id,
        details_submitted: true,
        charges_enabled: true,
        payouts_enabled: true,
        metadata: cloneValue(params.metadata || {}),
        requirements: { currently_due: [] },
        external_accounts: { data: [] },
      }),
    };
  }
}

function buildSignedWebhookRequest(eventObject, { secret = TEST_WEBHOOK_SECRET, tamperBody = null, badSignature = null } = {}) {
  const payload = JSON.stringify(eventObject);
  const sig =
    badSignature !== null
      ? badSignature
      : realStripe.webhooks.generateTestHeaderString({
          payload,
          secret,
        });
  const rawBody = Buffer.from(tamperBody !== null ? tamperBody : payload, 'utf8');
  return {
    method: 'POST',
    headers: {
      'stripe-signature': sig,
    },
    rawBody,
    body: eventObject,
  };
}

function createMockResponse() {
  const res = {
    statusCode: 200,
    headers: {},
    body: null,
    finished: false,
    status(code) {
      this.statusCode = code;
      return this;
    },
    set(k, v) {
      this.headers[k] = v;
      return this;
    },
    send(payload) {
      this.body = payload;
      this.finished = true;
      return this;
    },
    json(payload) {
      this.body = payload;
      this.finished = true;
      return this;
    },
  };
  return res;
}

/**
 * Installs a clean isolated InMemoryFirestore + StatefulFakeStripe + Auth mock
 * into the loaded compiled Cloud Functions modules.
 */
function setupAuditEnv() {
  const db = new InMemoryFirestore();
  const stripe = new StatefulFakeStripe();
  const authClaimsUpdates = [];

  firebaseMod.db = db;

  // Stub admin.auth() cleanly via a Proxy on firebaseMod.admin for account.updated custom claim updates.
  const originalAdmin = firebaseMod.admin;
  const fakeAuthService = {
    getUser: async (uid) => ({ uid, customClaims: {} }),
    setCustomUserClaims: async (uid, claims) => {
      authClaimsUpdates.push({ uid, claims: cloneValue(claims) });
    },
  };
  firebaseMod.admin = new Proxy(originalAdmin, {
    get(target, prop, receiver) {
      if (prop === 'auth') return () => fakeAuthService;
      return Reflect.get(target, prop, receiver);
    },
  });

  const paymentsMod = require('../../lib/payments');
  const escrowMod = require('../../lib/escrow');
  const refundsMod = require('../../lib/refunds');
  const earningsMod = require('../../lib/earnings');

  const originalGetStripeClient = paymentsMod.getStripeClient;
  paymentsMod.getStripeClient = () => stripe;

  const seedStandardMarketplace = ({
    artistId = 'artist_audit_1',
    clientId = 'client_audit_1',
    flashId = 'flash_dagger_1',
    depositDollars = 75,
    fullPriceDollars = 250,
    artistStripeAccountId = 'acct_artist_verified_01',
    freeBookingsRemaining = 2,
    platformFeePercent = 0,
    platformFeeFlatCents = 0,
    estimatedTime = '2.0 hrs',
  } = {}) => {
    db.seed('core_config/payments', {
      platformFeePercent,
      platformFeeFlatCents,
      requireArtistStripeConnect: true,
      defaultFreeBookingsAllowance: 2,
    });
    db.seed(`users/${clientId}`, {
      uid: clientId,
      displayName: 'Alex Collector',
      email: 'alex@example.com',
      ageVerified: true,
      ageBlocked: false,
      free_bookings_remaining: freeBookingsRemaining,
    });
    db.seed(`artists/${artistId}`, {
      id: artistId,
      name: 'Maya Ink',
      studioName: 'Obsidian Atelier',
      location: 'Austin, TX',
      minDeposit: 50,
      stripePayoutsReady: true,
      isBooksOpen: true,
      cancellationWindowHours: 48,
      flashArtworks: [
        {
          id: flashId,
          title: 'Sacred Dagger',
          deposit: depositDollars,
          price: fullPriceDollars,
          estimatedTime,
          isExclusive: true,
          status: 'available',
          isClaimed: false,
          imageUrl: 'https://example.com/dagger.png',
        },
      ],
    });
    db.seed(`artists/${artistId}/private/financials`, {
      stripeAccountId: artistStripeAccountId,
      payoutsEnabled: true,
      chargesEnabled: true,
      detailsSubmitted: true,
    });
    db.seed(`artists/${artistId}/private/settings`, {
      flashBookingConfirmationEnabled: true,
      flashBookingConfirmationMessage: 'See you at the studio!',
    });
    db.seed(`artist_schedules/${artistId}`, {
      artistId,
      isBooksOpen: true,
      startHour: 10,
      endHour: 19,
      slotDurationMinutes: 120,
      bufferDurationMinutes: 60, // 1-hour cleanup buffer
      bookedSlots: [],
      heldSlots: [],
      blockedDates: [],
    });
  };

  const restore = () => {
    paymentsMod.getStripeClient = originalGetStripeClient;
    firebaseMod.admin = originalAdmin;
  };

  return {
    db,
    stripe,
    authClaimsUpdates,
    paymentsMod,
    escrowMod,
    refundsMod,
    earningsMod,
    seedStandardMarketplace,
    restore,
    TEST_WEBHOOK_SECRET,
  };
}

/**
 * Helper to execute an authenticated or unauthenticated request against the
 * real local Firebase Firestore Emulator REST API (evaluating firebase/firestore.rules).
 */
function buildEmulatorJwt({ uid, isArtist = false, ageVerified = true, provider = 'password' }) {
  const b64 = (obj) => Buffer.from(JSON.stringify(obj)).toString('base64url');
  const now = Math.floor(Date.now() / 1000);
  const header = b64({ alg: 'none', typ: 'JWT' });
  const payload = b64({
    aud: 'demo-flash-ink-audit',
    iss: 'https://securetoken.google.com/demo-flash-ink-audit',
    sub: uid,
    user_id: uid,
    auth_time: now,
    iat: now,
    exp: now + 3600,
    email: `${uid}@example.com`,
    email_verified: true,
    firebase: { sign_in_provider: provider },
    ageVerified,
    isArtist,
  });
  return `${header}.${payload}.`;
}

function toFirestoreValue(v) {
  if (v === null || v === undefined) return { nullValue: null };
  if (typeof v === 'boolean') return { booleanValue: v };
  if (typeof v === 'number') {
    return Number.isInteger(v) ? { integerValue: String(v) } : { doubleValue: v };
  }
  if (typeof v === 'string') return { stringValue: v };
  if (Array.isArray(v)) {
    return { arrayValue: { values: v.map(toFirestoreValue) } };
  }
  if (typeof v === 'object') {
    const fields = {};
    for (const [k, inner] of Object.entries(v)) {
      fields[k] = toFirestoreValue(inner);
    }
    return { mapValue: { fields } };
  }
  return { stringValue: String(v) };
}

function toFirestoreFields(obj) {
  const fields = {};
  for (const [k, v] of Object.entries(obj)) {
    fields[k] = toFirestoreValue(v);
  }
  return { fields };
}

module.exports = {
  assert,
  TEST_STRIPE_SECRET,
  TEST_WEBHOOK_SECRET,
  TEST_CONNECT_WEBHOOK_SECRET,
  InMemoryFirestore,
  StatefulFakeStripe,
  buildSignedWebhookRequest,
  createMockResponse,
  setupAuditEnv,
  buildEmulatorJwt,
  toFirestoreFields,
};
