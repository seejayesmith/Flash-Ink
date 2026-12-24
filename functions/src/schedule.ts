import * as crypto from 'crypto';
import { onDocumentWritten } from 'firebase-functions/v2/firestore';
import { admin, db } from './firebase';
import {
  assertIntervalIsAvailable,
  DEFAULT_FALLBACK_BUFFER_MINUTES,
  DEFAULT_FALLBACK_DURATION_MINUTES,
  extractDateKey,
  formatMinutesToTimeLabel,
  IntervalSlotRecord,
  intervalsOverlap,
  parseDurationStringMinutes,
  parseTimeLabelToMinutes,
  throwTimeSlotConflict,
} from './scheduling/intervalUtils';

export { extractDateKey };

const EXCLUDED_APPOINTMENT_STATUSES = new Set([
  'cancelled',
  'canceled',
  'declined',
  'passed',
  'pending_payment',
  'payment_failed',
  'expired',
  'refunded',
  'overbooked_refund_pending',
  'no_show',
]);

export const CHECKOUT_LOCKS_COLLECTION = 'checkout_locks';
export const CHECKOUT_LOCK_TTL_MS = 10 * 60 * 1000; // 10-minute checkout lock

function sanitizeLockSegment(raw: string): string {
  return raw
    .trim()
    .toUpperCase()
    .replace(/[^A-Z0-9_-]+/g, '_')
    .replace(/^_+|_+$/g, '');
}

export function generateServerBookingId(prefix = 'INK'): string {
  const cleanPrefix = prefix.trim().replace(/[^A-Za-z0-9_-]+/g, '') || 'INK';
  const suffix = crypto.randomBytes(6).toString('hex').toUpperCase();
  return `${cleanPrefix}-${suffix}`;
}

export function buildDayLockId(artistId: string, dateKey: string): string {
  return `day_${sanitizeLockSegment(artistId)}_${sanitizeLockSegment(dateKey)}`;
}

export function buildSlotLockId(
  artistId: string,
  dateKey: string,
  normalizedSlot: string
): string {
  return `slot_${sanitizeLockSegment(artistId)}_${sanitizeLockSegment(dateKey)}_${sanitizeLockSegment(normalizedSlot)}`;
}

export function buildFlashLockId(artistId: string, flashId: string): string {
  return `flash_${sanitizeLockSegment(artistId)}_${sanitizeLockSegment(flashId)}`;
}

export interface ActiveDayLockEntry {
  bookingId: string;
  holderClientId: string;
  timeSlot: string;
  startMinutes: number;
  durationMinutes: number;
  bufferMinutes: number;
  endMinutes: number;
  expiresAtMs: number;
  createdAtMs: number;
}

function parseLockEntryMillis(raw: unknown): number {
  if (typeof raw === 'number' && Number.isFinite(raw)) {
    return raw;
  }
  if (raw && typeof (raw as admin.firestore.Timestamp).toMillis === 'function') {
    return (raw as admin.firestore.Timestamp).toMillis();
  }
  if (typeof raw === 'string') {
    const parsed = Date.parse(raw);
    return Number.isNaN(parsed) ? 0 : parsed;
  }
  return 0;
}

export function pruneExpiredDayLocks(
  locksMap: unknown,
  nowMs: number
): Record<string, ActiveDayLockEntry> {
  const pruned: Record<string, ActiveDayLockEntry> = {};
  if (!locksMap || typeof locksMap !== 'object' || Array.isArray(locksMap)) {
    return pruned;
  }

  for (const [key, rawValue] of Object.entries(locksMap as Record<string, unknown>)) {
    if (!rawValue || typeof rawValue !== 'object' || Array.isArray(rawValue)) {
      continue;
    }
    const rec = rawValue as Record<string, unknown>;
    const bookingId =
      typeof rec.bookingId === 'string' && rec.bookingId.trim().length > 0
        ? rec.bookingId.trim()
        : key.trim();
    if (!bookingId) continue;

    const expiresAtMs = parseLockEntryMillis(rec.expiresAtMs ?? rec.expiresAt);
    if (expiresAtMs <= nowMs) continue;

    const startMinutes =
      typeof rec.startMinutes === 'number' && Number.isFinite(rec.startMinutes)
        ? Math.floor(rec.startMinutes)
        : parseTimeLabelToMinutes(rec.timeSlot);
    if (startMinutes === null) continue;

    const durationMinutes =
      typeof rec.durationMinutes === 'number' && rec.durationMinutes > 0
        ? Math.floor(rec.durationMinutes)
        : DEFAULT_FALLBACK_DURATION_MINUTES;
    const bufferMinutes =
      typeof rec.bufferMinutes === 'number' && rec.bufferMinutes >= 0
        ? Math.floor(rec.bufferMinutes)
        : DEFAULT_FALLBACK_BUFFER_MINUTES;
    const endMinutes =
      typeof rec.endMinutes === 'number' && rec.endMinutes > startMinutes
        ? Math.floor(rec.endMinutes)
        : startMinutes + durationMinutes + bufferMinutes;

    pruned[bookingId] = {
      bookingId,
      holderClientId: String(rec.holderClientId || '').trim(),
      timeSlot: String(rec.timeSlot || formatMinutesToTimeLabel(startMinutes)).trim(),
      startMinutes,
      durationMinutes,
      bufferMinutes,
      endMinutes,
      expiresAtMs,
      createdAtMs: parseLockEntryMillis(rec.createdAtMs ?? rec.createdAt),
    };
  }

  return pruned;
}

export function assertNoDayLockOverlap(params: {
  activeLocks: Record<string, ActiveDayLockEntry>;
  candidateStart: number;
  candidateEnd: number;
  clientUid?: string;
  currentBookingId?: string;
}): void {
  const { activeLocks, candidateStart, candidateEnd, currentBookingId } = params;
  const cleanCurrentBookingId = (currentBookingId || '').trim();

  for (const entry of Object.values(activeLocks)) {
    if (cleanCurrentBookingId && entry.bookingId === cleanCurrentBookingId) {
      continue;
    }
    if (intervalsOverlap(candidateStart, candidateEnd, entry.startMinutes, entry.endMinutes)) {
      throwTimeSlotConflict(
        'TIME_SLOT_CONFLICT: Another collector is currently checking out an overlapping time slot. Please try again in a few minutes or choose another slot.'
      );
    }
  }
}

export function appendBookedSlotIfAbsent(
  existingBookedSlots: unknown,
  newEntry: IntervalSlotRecord
): IntervalSlotRecord[] {
  const existing = Array.isArray(existingBookedSlots)
    ? existingBookedSlots.filter(
        (item): item is Record<string, unknown> =>
          !!item && typeof item === 'object' && !Array.isArray(item)
      )
    : [];

  const alreadyPresent = existing.some((rec) => {
    const recDate = extractDateKey(rec.date ?? rec.dateKey);
    if (recDate !== newEntry.date) return false;
    if (
      typeof rec.startMinutes === 'number' &&
      typeof rec.endMinutes === 'number'
    ) {
      return (
        Math.floor(rec.startMinutes) === newEntry.startMinutes &&
        Math.floor(rec.endMinutes) === newEntry.endMinutes
      );
    }
    const parsedStart = parseTimeLabelToMinutes(rec.time ?? rec.timeSlot);
    return parsedStart === newEntry.startMinutes;
  });

  if (!alreadyPresent) {
    existing.push(newEntry as unknown as Record<string, unknown>);
  }
  return existing as unknown as IntervalSlotRecord[];
}

export function normalizeSlotLabel(raw: unknown): string {
  return String(raw || '').split('(')[0].trim().toUpperCase();
}

export interface SlotValidationOptions {
  startMinutes?: number;
  durationMinutes?: number;
  bufferMinutes?: number;
  ignoreHoldId?: string;
  isTouchUp?: boolean;
}

/**
 * Validates that the requested artist booking interval `[startMinutes, endMinutes)`
 * is open and does not overlap any existing booking, 24h hold, or 10-min checkout lock.
 */
export async function assertSlotIsAvailable(
  artistIdRaw: unknown,
  selectedDateRaw: unknown,
  selectedTimeSlotRaw: unknown,
  currentBookingIdRaw?: unknown,
  clientUidRaw?: unknown,
  options?: SlotValidationOptions
): Promise<void> {
  const artistId = typeof artistIdRaw === 'string' ? artistIdRaw.trim() : '';
  const dateKey = extractDateKey(selectedDateRaw);
  const normalizedSlot = normalizeSlotLabel(selectedTimeSlotRaw);
  const currentBookingId =
    typeof currentBookingIdRaw === 'string' ? currentBookingIdRaw.trim() : '';
  const clientUid =
    typeof clientUidRaw === 'string' ? clientUidRaw.trim() : '';

  if (!artistId || !dateKey || (!normalizedSlot && typeof options?.startMinutes !== 'number')) {
    return;
  }

  const scheduleSnap = await db.collection('artist_schedules').doc(artistId).get();
  const scheduleData = scheduleSnap.exists
    ? ((scheduleSnap.data() || {}) as Record<string, unknown>)
    : undefined;

  const defaultDuration =
    scheduleData &&
    typeof scheduleData.slotDurationMinutes === 'number' &&
    scheduleData.slotDurationMinutes > 0
      ? Math.floor(scheduleData.slotDurationMinutes)
      : DEFAULT_FALLBACK_DURATION_MINUTES;
  const defaultBuffer =
    scheduleData &&
    typeof scheduleData.bufferDurationMinutes === 'number' &&
    scheduleData.bufferDurationMinutes >= 0
      ? Math.floor(scheduleData.bufferDurationMinutes)
      : DEFAULT_FALLBACK_BUFFER_MINUTES;

  const candidateStart =
    typeof options?.startMinutes === 'number' && Number.isFinite(options.startMinutes)
      ? Math.floor(options.startMinutes)
      : parseTimeLabelToMinutes(normalizedSlot);
  if (candidateStart === null) {
    return;
  }

  const durationMinutes =
    typeof options?.durationMinutes === 'number' && options.durationMinutes > 0
      ? Math.floor(options.durationMinutes)
      : defaultDuration;
  const bufferMinutes =
    typeof options?.bufferMinutes === 'number' && options.bufferMinutes >= 0
      ? Math.floor(options.bufferMinutes)
      : defaultBuffer;
  const candidateEnd = candidateStart + durationMinutes + bufferMinutes;
  const nowMs = Date.now();

  // 1. Validate against `artist_schedules/{artistId}` (working hours, blockedDates, bookedSlots, heldSlots).
  assertIntervalIsAvailable({
    scheduleData,
    dateKey,
    candidateStartMinutes: candidateStart,
    durationMinutes,
    bufferMinutes,
    nowMs,
    ignoreHoldId: options?.ignoreHoldId,
    isTouchUp: options?.isTouchUp === true,
  });

  // 2. Check active 10-minute per-day checkout locks on the same artist + date for interval overlap.
  const dayLockId = buildDayLockId(artistId, dateKey);
  const dayLockSnap = await db
    .collection(CHECKOUT_LOCKS_COLLECTION)
    .doc(dayLockId)
    .get();
  if (dayLockSnap.exists) {
    const dayLockData = (dayLockSnap.data() || {}) as Record<string, unknown>;
    const activeLocks = pruneExpiredDayLocks(dayLockData.locks, nowMs);
    assertNoDayLockOverlap({
      activeLocks,
      candidateStart,
      candidateEnd,
      clientUid,
      currentBookingId,
    });
  }

  // 3. Cross-check `/appointments` and `/bookings` directly for interval overlaps.
  const [aptSnap, bookingSnap] = await Promise.all([
    db.collection('appointments').where('artistId', '==', artistId).get(),
    db.collection('bookings').where('artistId', '==', artistId).get(),
  ]);

  for (const doc of aptSnap.docs) {
    const docData = doc.data();
    const status = String(docData.status || 'confirmed').trim().toLowerCase();
    if (EXCLUDED_APPOINTMENT_STATUSES.has(status)) continue;
    const docDate = extractDateKey(docData.scheduledDate);
    if (docDate !== dateKey) continue;

    const docStart =
      typeof docData.startMinutes === 'number'
        ? Math.floor(docData.startMinutes)
        : parseTimeLabelToMinutes(docData.time);
    if (docStart === null) continue;
    const docDuration =
      typeof docData.durationMinutes === 'number' && docData.durationMinutes > 0
        ? Math.floor(docData.durationMinutes)
        : parseDurationStringMinutes(docData.duration, defaultDuration);
    const docBuffer =
      typeof docData.bufferMinutes === 'number' && docData.bufferMinutes >= 0
        ? Math.floor(docData.bufferMinutes)
        : defaultBuffer;
    const docEnd =
      typeof docData.endMinutes === 'number' && docData.endMinutes > docStart
        ? Math.floor(docData.endMinutes)
        : docStart + docDuration + docBuffer;

    if (intervalsOverlap(candidateStart, candidateEnd, docStart, docEnd)) {
      throwTimeSlotConflict(
        'TIME_SLOT_CONFLICT: This time slot overlaps an existing booking. Please select another time slot.'
      );
    }
  }

  for (const doc of bookingSnap.docs) {
    if (currentBookingId && doc.id === currentBookingId) continue;
    const docData = doc.data();
    const status = String(docData.status || 'pending').trim().toLowerCase();
    if (EXCLUDED_APPOINTMENT_STATUSES.has(status)) continue;
    const docDate = extractDateKey(docData.selectedDate);
    if (docDate !== dateKey) continue;

    const docStart =
      typeof docData.startMinutes === 'number'
        ? Math.floor(docData.startMinutes)
        : parseTimeLabelToMinutes(docData.selectedTimeSlot);
    if (docStart === null) continue;
    const docDuration =
      typeof docData.durationMinutes === 'number' && docData.durationMinutes > 0
        ? Math.floor(docData.durationMinutes)
        : parseDurationStringMinutes(
            docData.duration ?? docData.estimatedTime,
            defaultDuration
          );
    const docBuffer =
      typeof docData.bufferMinutes === 'number' && docData.bufferMinutes >= 0
        ? Math.floor(docData.bufferMinutes)
        : defaultBuffer;
    const docEnd =
      typeof docData.endMinutes === 'number' && docData.endMinutes > docStart
        ? Math.floor(docData.endMinutes)
        : docStart + docDuration + docBuffer;

    if (intervalsOverlap(candidateStart, candidateEnd, docStart, docEnd)) {
      throwTimeSlotConflict(
        'TIME_SLOT_CONFLICT: This time slot overlaps an existing booking. Please select another time slot.'
      );
    }
  }
}

/**
 * Recomputes anonymized `bookedSlots` (`[{date, time, startMinutes, durationMinutes, bufferMinutes, endMinutes}]`)
 * for an artist from `/appointments` and `/bookings` without exposing any client PII.
 */
async function recomputeArtistBookedSlots(artistId: string): Promise<void> {
  const cleanArtistId = artistId.trim();
  if (!cleanArtistId) return;

  // Keep the trailing 7 days so appointments earlier in the current Sun–Sat week
  // remain counted against maxWorkingDaysPerWeek.
  const cutoffDate = new Date(Date.now() - 7 * 24 * 60 * 60 * 1000);
  const cutoffKey = cutoffDate.toISOString().slice(0, 10);

  const scheduleRef = db.collection('artist_schedules').doc(cleanArtistId);
  const artistRef = db.collection('artists').doc(cleanArtistId);

  await db.runTransaction(async (tx) => {
    const [txScheduleSnap, txAptSnap, txBookingSnap] = await Promise.all([
      tx.get(scheduleRef),
      tx.get(db.collection('appointments').where('artistId', '==', cleanArtistId)),
      tx.get(db.collection('bookings').where('artistId', '==', cleanArtistId)),
    ]);

    const txScheduleData = txScheduleSnap.exists
      ? ((txScheduleSnap.data() || {}) as Record<string, unknown>)
      : undefined;
    const txFallbackDuration =
      txScheduleData &&
      typeof txScheduleData.slotDurationMinutes === 'number' &&
      txScheduleData.slotDurationMinutes > 0
        ? Math.floor(txScheduleData.slotDurationMinutes)
        : DEFAULT_FALLBACK_DURATION_MINUTES;
    const txFallbackBuffer =
      txScheduleData &&
      typeof txScheduleData.bufferDurationMinutes === 'number' &&
      txScheduleData.bufferDurationMinutes >= 0
        ? Math.floor(txScheduleData.bufferDurationMinutes)
        : DEFAULT_FALLBACK_BUFFER_MINUTES;

    const txDeduped = new Map<string, IntervalSlotRecord>();
    const pushSlot = (params: {
      dateRaw: unknown;
      timeRaw: unknown;
      statusRaw: unknown;
      defaultStatus: string;
      startMinutesRaw?: unknown;
      durationMinutesRaw?: unknown;
      durationLabelRaw?: unknown;
      bufferMinutesRaw?: unknown;
    }) => {
      const status = String(params.statusRaw || params.defaultStatus)
        .trim()
        .toLowerCase();
      if (EXCLUDED_APPOINTMENT_STATUSES.has(status)) return;

      const dateKey = extractDateKey(params.dateRaw);
      if (!dateKey || dateKey < cutoffKey) return;

      const rawTime = String(params.timeRaw || '').split('(')[0].trim();
      const startMinutes =
        typeof params.startMinutesRaw === 'number' &&
        Number.isFinite(params.startMinutesRaw)
          ? Math.floor(params.startMinutesRaw)
          : parseTimeLabelToMinutes(rawTime);
      if (startMinutes === null) return;

      const durationMinutes =
        typeof params.durationMinutesRaw === 'number' &&
        params.durationMinutesRaw > 0
          ? Math.floor(params.durationMinutesRaw)
          : parseDurationStringMinutes(params.durationLabelRaw, txFallbackDuration);
      const bufferMinutes =
        typeof params.bufferMinutesRaw === 'number' && params.bufferMinutesRaw >= 0
          ? Math.floor(params.bufferMinutesRaw)
          : txFallbackBuffer;
      const endMinutes = startMinutes + durationMinutes + bufferMinutes;
      const formattedTime = rawTime || formatMinutesToTimeLabel(startMinutes);

      const mapKey = `${dateKey}__${startMinutes}__${endMinutes}`;
      if (!txDeduped.has(mapKey)) {
        txDeduped.set(mapKey, {
          date: dateKey,
          time: formattedTime,
          startMinutes,
          durationMinutes,
          bufferMinutes,
          endMinutes,
        });
      }
    };

    for (const doc of txAptSnap.docs) {
      const data = doc.data();
      pushSlot({
        dateRaw: data.scheduledDate,
        timeRaw: data.time,
        statusRaw: data.status,
        defaultStatus: 'confirmed',
        startMinutesRaw: data.startMinutes,
        durationMinutesRaw: data.durationMinutes,
        durationLabelRaw: data.duration,
        bufferMinutesRaw: data.bufferMinutes,
      });
    }

    for (const doc of txBookingSnap.docs) {
      const data = doc.data();
      pushSlot({
        dateRaw: data.selectedDate,
        timeRaw: data.selectedTimeSlot,
        statusRaw: data.status,
        defaultStatus: 'pending',
        startMinutesRaw: data.startMinutes,
        durationMinutesRaw: data.durationMinutes,
        durationLabelRaw: data.duration ?? data.estimatedTime,
        bufferMinutesRaw: data.bufferMinutes,
      });
    }

    const bookedSlots = Array.from(txDeduped.values()).sort((a, b) =>
      a.date === b.date
        ? a.startMinutes - b.startMinutes
        : a.date.localeCompare(b.date)
    );
    const nowIso = new Date().toISOString();

    tx.set(
      scheduleRef,
      {
        artistId: cleanArtistId,
        bookedSlots,
        updatedAt: nowIso,
      },
      { merge: true }
    );
    tx.set(
      artistRef,
      {
        booksSchedule: { bookedSlots },
        updatedAt: nowIso,
      },
      { merge: true }
    );
  });
}

async function syncBookedSlotsForChangedArtists(
  beforeData?: admin.firestore.DocumentData,
  afterData?: admin.firestore.DocumentData
): Promise<void> {
  const beforeArtist = String(beforeData?.artistId || '').trim();
  const afterArtist = String(afterData?.artistId || '').trim();
  const targetArtists = new Set<string>(
    [beforeArtist, afterArtist].filter((id) => id.length > 0)
  );
  if (targetArtists.size === 0) return;

  await Promise.all(
    Array.from(targetArtists).map((artistId) =>
      recomputeArtistBookedSlots(artistId)
    )
  );
}

/**
 * Firestore Trigger: Sync Anonymized Booked Slots on Appointment Write
 *
 * Keeps `artist_schedules/{artistId}.bookedSlots` up to date on create,
 * reschedule, cancel, or deletion without exposing private `/appointments` PII.
 */
export const syncArtistBookedSlotsOnAppointment = onDocumentWritten(
  'appointments/{appointmentId}',
  async (event) => {
    await syncBookedSlotsForChangedArtists(
      event.data?.before?.data(),
      event.data?.after?.data()
    );
  }
);

/**
 * Firestore Trigger: Sync Anonymized Booked Slots on Booking Write
 *
 * Keeps `artist_schedules/{artistId}.bookedSlots` up to date whenever a client
 * creates or updates a flash booking document in `/bookings`.
 */
export const syncArtistBookedSlotsOnBooking = onDocumentWritten(
  'bookings/{bookingId}',
  async (event) => {
    await syncBookedSlotsForChangedArtists(
      event.data?.before?.data(),
      event.data?.after?.data()
    );
  }
);
