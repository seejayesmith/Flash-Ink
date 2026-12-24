# Stripe Connect Security & Money-Safety Audit Report

**Date:** 2026-12-15  
**Branch audited:** `feat/age-verification-hardening` (including commit `168e694` + working tree diffs)  
**Scope:** `git diff`, `lib/services/stripe_service.dart`, touched checkout/escrow/earnings Flutter screens, all Stripe Cloud Functions (`payments.ts`, `escrow.ts`, `refunds.ts`, `earnings.ts`, `schedule.ts`, `scheduling/intervalUtils.ts`), and `firebase/firestore.rules`.  
**Guardrails verified:**
- **Zero live keys detected:** Full repository scan confirmed zero `sk_live_` or `pk_live_` keys. All tests ran strictly against local test-mode mocks and the local Firebase Firestore Emulator (`demo-flash-ink-audit`).
- **Audit-first (read-only production):** Zero edits were made to `lib/`, `functions/src/`, or `firebase/firestore.rules`. All new verification suites live strictly under `test/stripe_audit/` and `functions/test/stripe_audit/`.

---

## Executive Summary

Your core **Separate Charges & Transfers** architecture (holding deposits on the platform until in-person check-in, resolving deposit amounts & connected `acct_` IDs server-side, keeping **zero-commission artist payouts** with `artistPayoutCents == depositCents`, and enforcing a 1-hour cleanup buffer in `createPaymentIntent`) is well-designed at its foundation.

However, this audit uncovered **3 Critical**, **7 High**, **5 Medium**, and **1 Low** money-safety and security flaws — all verified with reproducible local tests (including real `firebase/firestore.rules` execution in the Firestore Emulator and real HMAC-SHA256 webhook signature verification via the `stripe` SDK).

### Edge-Case Test Suite Results (Pre-Fix Baseline)

| # | Scenario | Status | What Passed / What Failed |
|---|----------|--------|---------------------------|
| 1 | **Double-tap checkout** | **FAIL** | Server `createPaymentIntent` concurrent lock + 1-hour buffer + zero-commission math **PASS**; Flutter `StripeService.presentDepositPaymentSheet` in-flight lock (**F-13**) and `createArtistInstantPayout` Stripe `idempotencyKey` (**F-06**) **FAIL**. |
| 2 | **Concurrent webhook replay** | **FAIL** | Signed `payment_intent.succeeded` 3× replay + bad/tampered signature HTTP 400 rejection **PASS**; `account.updated` 3× concurrent replay **FAILS** due to non-atomic deduplication (**F-08**). |
| 3 | **Out-of-order / refund race** | **FAIL** | `charge.refunded` before `payment_intent.succeeded` is ignored so refunded booking gets re-confirmed; late `payment_intent.succeeded` on a `completed` booking issues a duplicate Stripe refund after artist payout (**F-02**). |
| 4 | **Split-brain failure** | **FAIL** | Flutter failure cleanup + error surfacing **PASS**; server `releaseEscrowPayout` / `cancelBookingWithRefund` deadlock forever in `releasing`/`refunding` with zero recovery logs, `stripeConnectWebhook` silently drops missing-metadata paid deposits with HTTP 200, and premature `processed` marker blocks overbook refund retries (**F-03**). |
| 5 | **Client tamper rejection** | **FAIL** | Server ignores tampered client deposit price & `acct_` destination, and Firestore rules block direct `bookings` create/`status`/`escrowStatus` writes; **HOWEVER** real Firestore rules allow direct client/artist edits to 8 money/policy fields (`bookings.selectedDate`, `bufferMinutes`, `promoReserved`, `depositPaidCents`, `chargeId`, `paymentIntentId`, `chats.depositConfirmed`, `appointments.escrowStatus`) (**F-01**, **F-09**) and server accepts unclamped client `durationMinutes: 1` when flash `estimatedTime` is blank (**F-10**). |

**Static Analysis (`flutter analyze`):** `No issues found!`  
**Flutter Audit Suite (`flutter test test/stripe_audit/`):** 2 passed, 3 failed (exposing **F-13**, **F-14**, **F-15**).  
**Cloud Functions + Rules Audit Suite (`node functions/test/stripe_audit/run_audit.js`):** 2 passed, 8 failed (exposing **F-01**, **F-02**, **F-03**, **F-06**, **F-08**, **F-09**, **F-10**).

---

## Detailed Findings by Severity

### Critical Findings

#### F-01 — `bookings/{bookingId}` Firestore Rules Denylist Allows Direct Policy Bypass, Deposit Theft & Infinite Promo Credit Minting
- **Location:** `firebase/firestore.rules:648-671` (exploited via `functions/src/refunds.ts:260-271, 506-510`, `functions/src/escrow.ts:378-380, 396-403`, `functions/src/schedule.ts:561-569`)
- **Plain-English Explanation:** The update rule on `bookings/{bookingId}` uses a **denylist** (`areImmutableFieldsUnchanged([...])` — listing fields you *cannot* touch) instead of an **allowlist** (`affectedKeys().hasOnly([...])` — listing *only* the safe fields clients are allowed to edit). Any field forgotten from the denylist can be overwritten directly by the client or artist using the Firebase SDK.
- **Verified Exploits (all returned HTTP `200` against the real Firestore Emulator in Scenario 5b):**
  1. **Client dodges late-cancel deposit forfeit:** Client edits `bookings/{id}.selectedDate = "2030-01-01"`, then calls `cancelBookingWithRefund`. The server sees the appointment is >48 hours away and issues a **100% Stripe refund** instead of forfeiting the deposit to the artist.
  2. **Artist steals deposit early via fake no-show:** Artist edits `bookings/{id}.selectedDate = "2020-01-01"`, bypassing `nowMs < appointmentStartMs` (`refunds.ts:266`), and immediately calls `cancelBookingWithRefund({ isNoShow: true })` to transfer the held deposit to their Stripe account before the appointment date.
  3. **Client mints unlimited free-booking credits:** Client sets `promoReserved: true, promoRestored: false` before cancelling or releasing checkout lock, causing `refunds.ts:566-574` or `payments.ts:448-466` to increment `users/{uid}.free_bookings_remaining` indefinitely.
  4. **Payment-link & schedule corruption:** `depositPaidCents`, `chargeId`, `paymentIntentId`, `artistStripeAccountId`, `bufferMinutes`, `durationMinutes`, `startMinutes`, `endMinutes`, `stripeTransferId`, and `stripeRefundId` are all unprotected. Changing `bufferMinutes: 0` triggers `syncArtistBookedSlotsOnBooking` (`schedule.ts:561`) and wipes out the 1-hour cleanup buffer on `artist_schedules`.
- **Recommended Fix:** Replace the denylist on `bookings/{bookingId}` `allow update` with a strict allowlist: `request.resource.data.diff(resource.data).affectedKeys().hasOnly(['clientNotes', 'placement', 'healedPhotoUrl', 'updatedAt'])`. Also remove `preBookingData.artistStripeAccountId` fallback in `escrow.ts:379` and `refunds.ts:445` (resolve strictly from `artists/{artistId}/private/financials`).

---

#### F-02 — Missing `charge.refunded` Webhook Handler & Out-of-Order `payment_intent.succeeded` Double-Refunds Completed Sessions
- **Location:** `functions/src/payments.ts:40-46, 207-226, 1788-2656`
- **Plain-English Explanation:** `stripeConnectWebhook` only handles `account.updated`, `payment_intent.succeeded`, `payment_intent.payment_failed`, and `payment_intent.canceled`. It has **no handler for `charge.refunded`**, and its **state machine** (the rules controlling valid booking status transitions) treats already-`completed` and already-`refunded` bookings as `reject_stale` -> `overbooked_refund`.
- **Verified Exploits (reproduced in Scenarios 3a & 3b):**
  1. **Refund race re-confirms refunded booking:** If `charge.refunded` arrives before or alongside `payment_intent.succeeded` (e.g., Stripe Dashboard refund, support refund, or webhook reordering), `stripeConnectWebhook` silently ignores `charge.refunded` with HTTP 200. Then `payment_intent.succeeded` confirms the booking (`status: 'deposit_confirmed'`, `escrowStatus: 'held'`), books the calendar slot, unlocks chat, and enables `releaseEscrowPayout` on a refunded charge.
  2. **Double money loss on completed booking:** If a delayed `payment_intent.succeeded` arrives for a booking already in `status: 'completed'` (`escrowStatus: 'released'`), `canConfirmBookingFromStatus` returns `'reject_stale'` (`payments.ts:219-223`), which downgrades the booking to `overbooked_refund_pending` and executes `stripe.refunds.create(...)` (`payments.ts:2546`) — refunding the client **after** the artist has already been paid!
  3. **Corruption on already-`refunded` & `no_show` bookings:** A late `payment_intent.succeeded` overwrites `status: 'refunded'` back to `overbooked_refund_pending` and crashes on `charge_already_refunded`; meanwhile `'no_show'` is missing from both `canConfirmBookingFromStatus` and `TERMINAL_OR_CONFIRMED_BOOKING_STATUSES`, so a late webhook can re-confirm a no-show booking.
- **Recommended Fix:**
  - Add an atomic transactional `charge.refunded` handler in `stripeConnectWebhook` (looking up booking via `charge.metadata.booking_id` or `stripePaymentIntentId == charge.payment_intent`) that sets `status: 'refunded'`, `escrowStatus: 'refunded'`, cancels `appointments/cal_{bookingId}`, releases checkout locks, and records `event.id` in `stripe_webhook_events`.
  - Split `canConfirmBookingFromStatus` so terminal settled states (`completed`, `refunded`, `no_show`) return `'terminal_noop'` (record `event.id` and return HTTP 200 without mutating booking or issuing another refund), reserving `'overbooked_refund'` strictly for pre-settlement `canceled`/`expired`/`payment_failed` or genuine slot/flash conflicts.

---

#### F-03 — Split-Brain Failure Deadlocks & Silent Deposit Drops When Stripe Succeeds but Firestore Fails
- **Location:** `functions/src/escrow.ts:480-607`, `functions/src/refunds.ts:421-633`, `functions/src/payments.ts:1847, 1870-2597`
- **Plain-English Explanation:** A **split-brain failure** happens when two systems fall out of sync — here, Stripe successfully moves money (charge, transfer, or refund), but the subsequent Firestore transaction fails due to a transient outage or contention.
- **Verified Failure Modes (reproduced in Scenarios 4a & 4b):**
  1. **`releaseEscrowPayout` permanent deadlock (`escrow.ts:525-606`):** After `stripe.transfers.create` succeeds (`tr_...`), the finalization transaction has no `try/catch`, no structured `console.error` logging the `transferId`, and no recovery path. If it throws, `booking.escrowStatus` stays stuck in `'releasing'` forever; every retry is rejected with `aborted` (`escrow.ts:424-429`).
  2. **`cancelBookingWithRefund` permanent deadlock (`refunds.ts:512-632`):** Identical bug — if the finalization transaction fails after Stripe refunds or forfeits the deposit, `stripeRefundId`/`stripeTransferId` is never logged and `escrowStatus` stays permanently stuck in `'refunding'`/`'forfeiting'`.
  3. **`stripeConnectWebhook` overbook refund drops retries (`payments.ts:2074-2082, 2544-2597`):** Transaction 1 writes `stripe_webhook_events/{event.id}.status = 'processed'` **before** `stripe.refunds.create` and Transaction 2 run. If either fails, Stripe's retry sees `status: 'processed'` and returns HTTP `200 { duplicate: true }`, permanently abandoning the refund or leaving Firestore stuck in `overbooked_refund_pending`.
  4. **`stripeConnectWebhook` silent HTTP 200 drop (`payments.ts:1847`):** If a paid `payment_intent.succeeded` event is missing `booking_id`, `client_id`, or `artist_id`, the handler skips all logic and returns HTTP `200 { received: true }` with zero error logs. And if Transaction 1 throws (`payments.ts:1870`), there is no structured error log identifying `event.id`, `paymentIntent.id`, and `bookingId` for operators.
- **Recommended Fix:**
  - Wrap post-Stripe Firestore finalizations in `escrow.ts` and `refunds.ts` with structured `console.error` logging (`bookingId`, `transferId`/`refundId`, `amountCents`) and write a best-effort reconciliation doc (e.g. `payment_reconciliation_queue/{bookingId}`). Allow safe idempotent retry when `escrowStatus === 'releasing'|'refunding'|'forfeiting'` is stale (e.g., >2 minutes old) because Stripe's `idempotencyKey` returns the exact existing transfer/refund without double-paying!
  - In `stripeConnectWebhook`, do NOT mark `eventRef.status = 'processed'` until after `stripe.refunds.create` + Transaction 2 succeed (use `status: 'refund_pending'` in Transaction 1, then flip to `'processed'` in Transaction 2). Always log structured errors on missing metadata (and return 500 or write a dead-letter doc) and on transaction failure.

---

### High Findings

#### F-04 — Non-Transactional `recomputeArtistBookedSlots` Trigger Can Clobber Committed Slots + 1-Hour Buffer
- **Location:** `functions/src/schedule.ts:19-28, 384-519`
- **Impact:** `syncArtistBookedSlotsOnAppointment` and `syncArtistBookedSlotsOnBooking` overwrite the entire `artist_schedules/{artistId}.bookedSlots` array outside a transaction. A stale trigger firing concurrently with `stripeConnectWebhook` can erase a newly confirmed slot + 1-hour buffer right after its checkout lock is deleted, opening a double-booking window. Additionally, `EXCLUDED_APPOINTMENT_STATUSES` omits `'overbooked_refund_pending'` and `'no_show'`, keeping failed overbooked slots blocked on the artist's calendar.
- **Recommended Fix:** Add `'overbooked_refund_pending'` and `'no_show'` to `EXCLUDED_APPOINTMENT_STATUSES`, and run `recomputeArtistBookedSlots`'s read-compute-write inside a transaction (or guard updates with a monotonic schedule revision / per-booking slot map rather than blind full-array overwrite).

#### F-05 — `resolveAppointmentStartMs` Ignores `startMinutes` on ISO Dates & Evaluates Local Wall-Clock Time as UTC
- **Location:** `functions/src/refunds.ts:29-50, 260-271` + `lib/screens/booking/flash_booking_screen.dart:652`
- **Impact:** `flash_booking_screen.dart:652` sends `selectedDate` as an ISO-8601 string (`2026-12-20T00:00:00.000`). `refunds.ts:260` passes `preBooking.selectedDate` (not `selectedDateKey`) to `resolveAppointmentStartMs`, which misses the `YYYY-MM-DD` regex and falls through to `Date.parse(...)` — completely ignoring `startMinutes`! Even for `YYYY-MM-DD`, `Date.UTC(...)` treats local artist wall-clock time as UTC (up to 8 hours off for US Pacific studios). This shifts both the 48-hour refund window and the no-show start-time check by up to **17–24 hours**, letting artists mark no-shows hours before the session starts or causing unfair deposit forfeits.
- **Recommended Fix:** Prefer `preBooking.selectedDateKey || extractDateKey(preBooking.selectedDate)`, combine it with `preBooking.startMinutes`, and apply the artist's studio IANA timezone / UTC offset stored on the booking/schedule.

#### F-06 — `createArtistInstantPayout` Lacks Stripe `idempotencyKey` and Server/UI Double-Tap Lock
- **Location:** `functions/src/earnings.ts:274-285` + `lib/screens/artist_dashboard/artist_earnings_screen.dart:663-687`
- **Impact:** `stripe.payouts.create(..., { stripeAccount: stripeAccountId })` sends no `idempotencyKey`, and `ArtistEarningsScreen` has no in-flight submit lock on `confirm_instant_transfer_button`. Concurrent taps or network retries can initiate duplicate instant payouts (reproduced in Scenario 1b).
- **Recommended Fix:** Accept a client-generated `idempotencyKey` (or derive a server-side per-payout request lock doc in Firestore) and pass `{ stripeAccount: stripeAccountId, idempotencyKey: ... }` to `stripe.payouts.create`; add an `_isPayoutInFlight` lock in `ArtistEarningsScreen`.

#### F-07 — `createStripeConnectAccountLink` Swallows Transient Retrieve Errors and Creates Orphan Stripe Express Accounts
- **Location:** `functions/src/payments.ts:696-729`
- **Impact:** Any transient Stripe 5xx/network error during `stripe.accounts.retrieve(existingAccountId)` is swallowed by `catch (_) { account = null; }`, immediately calling `stripe.accounts.create(...)` with no `idempotencyKey` and overwriting `artists/{uid}/private/financials.stripeAccountId`. This silently orphans the artist's existing verified Connect account and any pending payouts/history attached to it. Concurrent onboarding taps also create duplicate Express accounts.
- **Recommended Fix:** Only recreate an account when Stripe explicitly returns `resource_missing` / `account_invalid` (or `deleted === true`); rethrow all other errors. Pass an `idempotencyKey` and lock creation per artist in Firestore.

#### F-08 — Non-Atomic Webhook Deduplication on `account.updated`, `payment_intent.payment_failed`, and `payment_intent.canceled`
- **Location:** `functions/src/payments.ts:560-610, 1788-1811, 2599-2653`
- **Impact:** These branches call `await eventRef.get()` outside a transaction, run side effects, then call `eventRef.set(...)`. Three concurrent replays of the same signed `account.updated` event all executed in parallel (0 of 3 returned `duplicate: true`, and `setCustomUserClaims` ran 3 times — reproduced in Scenario 2b). Also `persistStripeAccountState` updates Auth custom claims *before* the transaction checks `lastStripeAccountEventCreated`, and `syncStripeConnectStatus` omits `eventCreated`.
- **Recommended Fix:** Deduplicate `event.id` atomically inside `db.runTransaction` (writing `eventRef` in the same transaction) for every webhook event type, and check `shouldApplyAccountUpdateEvent` before mutating Auth custom claims.

#### F-09 — `appointments/{appointmentId}` and `chats/{threadId}` Firestore Rules Allow Escrow / Deposit-Flag Tampering
- **Location:** `firebase/firestore.rules:708-721, 783-788`
- **Impact:** Verified in Scenario 5b against the real Firestore Emulator (both returned HTTP `200`):
  - `appointments/{appointmentId}` lets artists overwrite `escrowStatus`, `stripeTransferId`, `stripeRefundId`, `depositPaid`, `depositPaidCents`, and `bookingId` directly, and lets clients directly write `status: 'cancelled'` bypassing `cancelBookingWithRefund` (desynchronizing calendar status from held Stripe escrow).
  - `chats/{threadId}` `allow update` freezes `['participants', 'clientId', 'artistId', 'bookingId', 'createdAt']`, leaving `depositConfirmed` and `status` mutable by any participant (so a client in an artist-initiated chat can self-flip `depositConfirmed: true`).
- **Recommended Fix:** Freeze `['escrowStatus', 'stripeTransferId', 'stripeRefundId', 'paymentIntentId', 'bookingId', 'depositPaid', 'depositPaidCents']` on `appointments` updates (and route client cancellations through `cancelBookingWithRefund`), and add `['depositConfirmed', 'status']` to `areImmutableFieldsUnchanged` on `chats/{threadId}` updates.

#### F-13 — Missing In-Flight PaymentSheet Double-Tap Lock in `StripeService` and Booking Submit Handlers
- **Location:** `lib/services/stripe_service.dart:910`, `lib/screens/booking/flash_booking_screen.dart:591-594`, `lib/screens/booking/touch_up_booking_screen.dart:216-225`
- **Impact:** `StripeService.presentDepositPaymentSheet` has no in-flight mutex (`_isPaymentInFlight`), so two concurrent invocations fire duplicate `createPaymentIntent` Cloud Function calls and collide on `Stripe.instance.presentPaymentSheet()` (reproduced in Flutter audit test: `Actual: 2` calls). `_processPaymentAndConfirm` (`flash_booking_screen.dart:591`) and `_handleConfirmBooking` (`touch_up_booking_screen.dart:216`) also omit an immediate `if (_isProcessingPayment) return;` / `if (_isSubmitting) return;` guard at method entry.
- **Recommended Fix:** Add a `bool _isPaymentInFlight = false;` guard with `try/finally` inside `StripeService.presentDepositPaymentSheet` (returning a clean in-progress/canceled response on re-entry), and add immediate early-return guards at the top of `_processPaymentAndConfirm` and `_handleConfirmBooking`.

---

### Medium Findings

#### F-10 — Unclamped Client-Supplied `durationMinutes` Fallback in `createPaymentIntent`
- **Location:** `functions/src/payments.ts:1154-1157, 1214-1217, 1238-1240`
- **Impact:** If a flash artwork's `estimatedTime` is blank/unparseable or a `custom_requests` doc has no `durationMinutes`, the server uses the client's `data.durationMinutes` unclamped (reproduced in Scenario 5a: attacker passed `durationMinutes: 1`, shrinking a 2-hour booking to 1 minute; or passing `999999` DoS-blocks the artist's calendar).
- **Recommended Fix:** Always fall back to `scheduleSlotDuration` (never client `data.durationMinutes`), or strictly ignore client `durationMinutes` completely.

#### F-11 — Random `bookingId` Idempotency Key + Ignored `clientUid` Causes 10-Minute Self-Lockout on Network Retry
- **Location:** `functions/src/payments.ts:1065, 1601` + `functions/src/schedule.ts:147-167`
- **Impact:** Because `bookingId` is freshly randomized on every `createPaymentIntent` call and `assertNoDayLockOverlap` ignores its `clientUid` parameter, if a client experiences a dropped response after Call 1 succeeds and retries checkout for the same slot, Call 2 is rejected with `"Another collector is currently checking out"` and locks the client out of their own slot for 10 minutes.
- **Recommended Fix:** Support an optional client-generated `checkoutAttemptId` (scoped to `clientUid + artistId + dateKey + startMinutes`) so retries by the same client safely return the existing active `PaymentIntent` `clientSecret` instead of self-locking.

#### F-12 — Non-Transactional Check-In Code Attempt Counter in `releaseEscrowPayout`
- **Location:** `functions/src/escrow.ts:330-367`
- **Impact:** `checkInRef.get()` and `FieldValue.increment(1)` run outside a transaction, allowing concurrent requests to race past `MAX_CHECK_IN_ATTEMPTS = 5`.
- **Recommended Fix:** Read, verify, and increment `attempts` atomically inside `db.runTransaction`.

#### F-14 — Missing `if (!mounted) return;` After `await` in `FlashBookingScreen._processPaymentAndConfirm`
- **Location:** `lib/screens/booking/flash_booking_screen.dart:846-885`
- **Impact:** After `await ArtistRepository.loadFlashBookingConfirmationSettings(...)`, line 883 calls `setState(() { _currentStep = 3; })` without checking `mounted`. Unmounting the screen during that await throws `setState() called after dispose()` (reproduced in Flutter audit test).
- **Recommended Fix:** Add `if (!mounted) return;` immediately after line 851 before calling `setState`.

#### F-15 — Silent `catch (_)` Blocks, Blocked `core_config/payments` Read & Swallowed Earnings Errors
- **Location:** `lib/screens/booking/flash_booking_screen.dart:282, 355, 359-379`, `lib/screens/artist_dashboard/artist_earnings_screen.dart:88-96, 401, 636, 703`, `lib/services/stripe_service.dart:355, 366, 377, 461`
- **Impact:**
  - `flash_booking_screen.dart:359-360` attempts to read `core_config/payments` from the client, which `firestore.rules:841-843` always denies; `catch (_) {}` silently hides this so `_standardPlatformFeeDollars` stays `$0` even when Phase B platform fees are enabled.
  - `artist_earnings_screen.dart:88-96` silently ignores `snapshot.hasError` and falls back to stale/mock earnings (reproduced in Flutter audit test), displays hardcoded `'Chase Bank •••• 4821'` instead of `snapshot.externalAccountLabel`, and line 703 calls `StripeService()` instead of `_stripeService`.
  - `stripe_service.dart:461` silently swallows `releaseCheckoutLock` errors without logging or warning the user.
- **Recommended Fix:** Surface live earnings errors in `ArtistEarningsScreen` (with a Retry action and real `externalAccountLabel`), use `_stripeService` on line 703, log/surface `releaseCheckoutLock` failures in debug/UI, and serve public fee preview via a safe public doc or server callable instead of reading admin-only `core_config/payments`.

---

### Low Findings

#### F-16 — Optimistic Confirmation Before Webhook Completion & Legacy Client `StripeService.handleWebhookEvent`
- **Location:** `lib/screens/booking/flash_booking_screen.dart:676-885`, `lib/services/stripe_service.dart:1194-1290`
- **Impact:** `FlashBookingScreen` jumps to Step 3 ("Booking Confirmed") immediately when PaymentSheet returns, without listening to `bookings/{bookingId}.status` to handle a rare late-payment `overbooked_refund` outcome. Separately, static `StripeService.handleWebhookEvent` mutates local appointment repos from unverified maps (only used in tests; should be `@visibleForTesting` or removed from production services).

---

## Firestore Security Rules Red-Team Summary

Evaluated against the `firebase-security-rules-auditor` checklist on `firebase/firestore.rules`:
- **Overall Score:** **2 / 5 (Major / Critical control bypasses on `bookings`, `appointments`, `chats` updates)**
- **Strengths verified:** `bookings` create/delete denied; `artists/{id}/private/financials` Admin-SDK write-only; `bookings/{id}/private/checkin` hits default-deny; `chats` create enforces confirmed booking for non-artists; `artists.stripePayoutsReady` immutable; `core_config` and `auth_recovery_otps` fully locked down.
- **Update Bypasses (`F-01`, `F-09`):** Denylist on `bookings` update leaves scheduling/promo/Stripe-link fields writable; `appointments` update leaves escrow/transfer/deposit fields writable by artist and status cancellation open to client; `chats` update leaves `depositConfirmed`/`status` writable by participants.
- **Authority Source:** `createPaymentIntent`, `escrow.ts`, and `refunds.ts` properly anchor pricing & Stripe account IDs to server Firestore docs, *except* `escrow.ts:379` & `refunds.ts:445` fall back to client-writable `booking.artistStripeAccountId`, and `refunds.ts:260` trusts client-writable `booking.selectedDate`.
- **Storage Abuse / Type Safety:** Generally strong (`isDocSizeValid()`, `isValidOptionalString`, `isValidOptionalList` used consistently across collections).

---

## Reproduction Commands

All tests run strictly offline/locally with zero live Stripe keys:

```bash
# 1. Static analysis (currently passes cleanly: 0 issues)
flutter analyze

# 2. Flutter Stripe client audit tests (currently: 2 pass, 3 fail -> F-13, F-14, F-15)
flutter test test/stripe_audit/

# 3. Cloud Functions + Real Firestore Rules Emulator audit tests (currently: 2 pass, 8 fail -> F-01, F-02, F-03, F-06, F-08, F-09, F-10)
node functions/test/stripe_audit/run_audit.js

# 4. Existing baseline Cloud Functions payment unit tests (24/24 pass)
node --test functions/test/batch2_payments_locks.test.js functions/test/escrow_release.test.js functions/test/refunds.test.js functions/test/earnings.test.js
```

---

## Terms to Know

- **Allowlist vs. Denylist (Firestore Rules):** A **denylist** blocks specific fields and allows everything else (easy to miss newly added fields like `selectedDate` or `promoReserved`). An **allowlist** (`affectedKeys().hasOnly([...])`) blocks everything by default and explicitly permits only safe fields — the industry standard for money-bearing documents.
- **Idempotency Key:** A unique token sent with a Stripe write request (`paymentIntents.create`, `transfers.create`, `refunds.create`, `payouts.create`) so if the request is retried or double-tapped, Stripe replays the original result instead of moving money twice.
- **Split-Brain Failure:** When an external payment provider (Stripe) commits a charge, refund, or transfer, but your database (Firestore) fails to record it — requiring structured logging and idempotent recovery so funds are neither stuck nor double-processed.
- **Atomic Deduplication:** Checking whether a Stripe webhook `event.id` has already been processed and marking it processed inside the **same database transaction** as the business-state update, so concurrent replays cannot slip through simultaneously.
