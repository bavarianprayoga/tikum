import { z } from 'zod';

/**
 * The service time zone, `Asia/Jakarta` (WIB), is UTC+7 without daylight
 * saving since 1964 (IANA tz database), so its day boundaries are a fixed
 * offset from UTC (docs/backend/api/conventions.md § Time).
 */
const JAKARTA_OFFSET_MS = 7 * 60 * 60 * 1000;
const DAY_MS = 24 * 60 * 60 * 1000;

/** 00:00 `Asia/Jakarta` of the calendar day `instant` falls on, as a UTC instant. */
export function startOfJakartaDay(instant: Date): Date {
  const local = instant.getTime() + JAKARTA_OFFSET_MS;
  return new Date(local - (local % DAY_MS) - JAKARTA_OFFSET_MS);
}

/** `en-US` for "Sep", as the app writes it: `en-GB` has "Sept". */
const JAKARTA_DATE_TIME = new Intl.DateTimeFormat('en-US', {
  timeZone: 'Asia/Jakarta',
  weekday: 'short',
  day: 'numeric',
  month: 'short',
  hour: '2-digit',
  minute: '2-digit',
  hourCycle: 'h23',
});

/** "Sat 12 Dec, 19:00" in Asia/Jakarta, as the app writes a date with a time. */
export function jakartaDateTime(instant: Date): string {
  const part = Object.fromEntries(
    JAKARTA_DATE_TIME.formatToParts(instant).map((p) => [p.type, p.value]),
  );
  return `${part.weekday} ${part.day} ${part.month}, ${part.hour}:${part.minute}`;
}

/**
 * A timestamp in a response body: RFC 3339 in UTC with millisecond precision,
 * `2026-11-15T12:00:00.000Z` (docs/backend/api/conventions.md § Time).
 */
export const timestampSchema = z.iso.datetime({ precision: 3 });

/**
 * A timestamp of a row in a response body. Timestamps arrive as `Date` from
 * columns and as strings from JSON subqueries.
 */
export function iso(value: Date | string): string;
export function iso(value: Date | string | null): string | null;
export function iso(value: Date | string | null): string | null {
  return value === null ? null : new Date(value).toISOString();
}
