import { sql, type RawBuilder } from 'kysely';

/** A timestamp as a cursor's key (`cursorTimeSchema`), with the column's full microsecond precision. */
export function cursorKey<T extends string | null = string>(
  time: string | RawBuilder<unknown>,
): RawBuilder<T> {
  const value = typeof time === 'string' ? sql.ref(time) : time;
  return sql<T>`to_char(${value} at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')`;
}
