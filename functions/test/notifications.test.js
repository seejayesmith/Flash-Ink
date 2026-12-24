const test = require('node:test');
const assert = require('node:assert/strict');

const {
  computeUnreadBadgeCount,
  detectBooksOpenTransition,
  isNotificationCategoryEnabled,
  normalizeWaitlistStatus,
} = require('../lib/notifications');

test('detectBooksOpenTransition: closed -> public open triggers public mode', () => {
  const result = detectBooksOpenTransition(
    { isBooksOpen: false },
    {
      isBooksOpen: true,
      booksSchedule: { isBooksOpen: true, isEarlyAccessOnly: false },
    }
  );
  assert.deepEqual(result, {
    mode: 'public',
    fromEarlyAccess: false,
    notifyWaitlistOnPublic: true,
  });
});

test('detectBooksOpenTransition: respects notifyWaitlistOnPublic=false on public open', () => {
  const result = detectBooksOpenTransition(
    { isBooksOpen: false },
    {
      isBooksOpen: true,
      booksSchedule: {
        isBooksOpen: true,
        isEarlyAccessOnly: false,
        notifyWaitlistOnPublic: false,
      },
    }
  );
  assert.deepEqual(result, {
    mode: 'public',
    fromEarlyAccess: false,
    notifyWaitlistOnPublic: false,
  });
});

test('detectBooksOpenTransition: closed -> VIP early access triggers early_access mode', () => {
  const result = detectBooksOpenTransition(
    { isBooksOpen: false },
    {
      isBooksOpen: true,
      booksSchedule: {
        isBooksOpen: true,
        isEarlyAccessOnly: true,
        earlyAccessHours: 48,
      },
    }
  );
  assert.deepEqual(result, {
    mode: 'early_access',
    fromEarlyAccess: false,
    notifyWaitlistOnPublic: true,
    earlyAccessHours: 48,
  });
});

test('detectBooksOpenTransition: VIP early access -> public open triggers public with fromEarlyAccess=true', () => {
  const result = detectBooksOpenTransition(
    {
      isBooksOpen: true,
      booksSchedule: { isBooksOpen: true, isEarlyAccessOnly: true },
    },
    {
      isBooksOpen: true,
      booksSchedule: { isBooksOpen: true, isEarlyAccessOnly: false },
    }
  );
  assert.deepEqual(result, {
    mode: 'public',
    fromEarlyAccess: true,
    notifyWaitlistOnPublic: true,
  });
});

test('detectBooksOpenTransition: stale closed booksSchedule.isEarlyAccessOnly does not misclassify public open', () => {
  const result = detectBooksOpenTransition(
    {
      isBooksOpen: false,
      booksSchedule: { isBooksOpen: false, isEarlyAccessOnly: true },
    },
    {
      isBooksOpen: true,
      booksSchedule: { isBooksOpen: false, isEarlyAccessOnly: true },
    }
  );
  assert.deepEqual(result, {
    mode: 'public',
    fromEarlyAccess: false,
    notifyWaitlistOnPublic: true,
  });
});

test('detectBooksOpenTransition: unrelated edit while already open does not fire', () => {
  const result = detectBooksOpenTransition(
    { isBooksOpen: true, bio: 'Old bio' },
    { isBooksOpen: true, bio: 'New bio' }
  );
  assert.equal(result, null);
});

test('detectBooksOpenTransition: closing books does not fire', () => {
  const result = detectBooksOpenTransition(
    { isBooksOpen: true },
    { isBooksOpen: false }
  );
  assert.equal(result, null);
});

test('detectBooksOpenTransition: legacy doc missing isBooksOpen does not falsely spam', () => {
  const result = detectBooksOpenTransition(
    { name: 'Legacy Artist' },
    { name: 'Legacy Artist', isBooksOpen: true }
  );
  assert.equal(result, null);
});

test('normalizeWaitlistStatus: maps all Dart WaitlistStatus aliases accurately', () => {
  assert.equal(normalizeWaitlistStatus('earlyAccessSent'), 'early_access_sent');
  assert.equal(normalizeWaitlistStatus('early_access_sent'), 'early_access_sent');
  assert.equal(normalizeWaitlistStatus('invited'), 'early_access_sent');
  assert.equal(normalizeWaitlistStatus('booked'), 'booked');
  assert.equal(normalizeWaitlistStatus('scheduled'), 'booked');
  assert.equal(normalizeWaitlistStatus('archived'), 'archived');
  assert.equal(normalizeWaitlistStatus('waiting'), 'waiting');
  assert.equal(normalizeWaitlistStatus(undefined), 'waiting');
});

test('isNotificationCategoryEnabled: respects booksOpenAlerts and onboarding notificationsEnabled across partial prefs', () => {
  assert.equal(isNotificationCategoryEnabled('books_open', undefined, true), true);
  assert.equal(isNotificationCategoryEnabled('books_open', undefined, false), false);
  // Partial prefs when onboarding notificationsEnabled was false: unset keys stay false!
  assert.equal(
    isNotificationCategoryEnabled('books_open', { artistMessages: false }, false),
    false
  );
  // Explicit opt-in overrides onboarding notificationsEnabled=false:
  assert.equal(
    isNotificationCategoryEnabled('books_open', { booksOpenAlerts: true }, false),
    true
  );
  assert.equal(
    isNotificationCategoryEnabled('books_open', { booksOpenAlerts: false }, true),
    false
  );
  assert.equal(
    isNotificationCategoryEnabled('books_early_access', { booksOpenAlerts: false }, true),
    false
  );
});

test('computeUnreadBadgeCount: counts unread notifications and defaults to 0 when all read', () => {
  assert.equal(computeUnreadBadgeCount([], true), 0);
  assert.equal(computeUnreadBadgeCount([{ isRead: true }, { isRead: true }], true), 0);
  assert.equal(
    computeUnreadBadgeCount([{ isRead: false }, { isRead: true }, { title: 'Legacy unread' }], false),
    2
  );
  assert.equal(computeUnreadBadgeCount([], false), 1);
});
