import { z } from 'zod';

// Cursor pagination (docs/backend/api/conventions.md § Collections and
// pagination): the cursor is the base64url JSON of the last item's sort key
// and id (keyset pagination), opaque to clients.

/** `limit`: default 20, maximum 50. */
export const limitSchema = z
  .string()
  .trim()
  .min(1)
  .pipe(z.coerce.number<string>().int().min(1).max(50))
  .default(20);

/**
 * A timestamp in a cursor's key, as the queries write it. Year 0 is a valid
 * ISO 8601 date, but Postgres has none, so its cast would fail.
 */
export const cursorTimeSchema = z.iso
  .datetime()
  .refine((time) => !time.startsWith('0000'));

/**
 * `cursor`, decoded into `key`. A cursor that isn't one of ours fails as
 * `400 VALIDATION_FAILED` on `cursor`, before any of it reaches SQL.
 */
export function cursorSchema<T extends z.ZodType>(key: T) {
  return z.string().transform((cursor, ctx): z.output<T> => {
    let decoded: unknown;
    try {
      decoded = JSON.parse(Buffer.from(cursor, 'base64url').toString('utf8'));
    } catch {
      decoded = undefined;
    }
    const parsed = key.safeParse(decoded);
    if (parsed.success) return parsed.data;
    ctx.addIssue({ code: 'custom', message: 'cursor is not a valid cursor' });
    return z.NEVER;
  });
}

/** A cursor page in a response body: `{ items, next_cursor }`, `null` at the end. */
export function cursorPageSchema<T extends z.ZodType>(item: T) {
  return z.strictObject({
    items: z.array(item),
    next_cursor: z.string().nullable(),
  });
}

/**
 * One page from `limit + 1` rows in sort order: the first `limit` items, and
 * the cursor of the last one when another row follows, else `null`.
 */
export function paginate<T>(
  rows: readonly T[],
  limit: number,
  keyOf: (row: T) => unknown,
): { items: T[]; nextCursor: string | null } {
  const items = rows.slice(0, limit);
  const nextCursor =
    rows.length > limit
      ? Buffer.from(JSON.stringify(keyOf(items[limit - 1]))).toString(
          'base64url',
        )
      : null;
  return { items, nextCursor };
}
