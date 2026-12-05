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

/**
 * A timestamp in a response body: RFC 3339 in UTC with millisecond precision,
 * `2026-11-15T12:00:00.000Z` (docs/backend/api/conventions.md § Time).
 */
export const timestampSchema = z.iso.datetime({ precision: 3 });
