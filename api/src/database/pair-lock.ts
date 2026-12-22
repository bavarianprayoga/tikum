import { sql } from 'kysely';
import type { Executor } from './executor.js';

/**
 * Serialises every pair-level operation on two users (`POST /friends`, `PATCH`
 * and `DELETE /friends/{id}`, `POST /blocks`, a report with `block_user`, and
 * a direct chat's `POST /chats`) with a transaction-level advisory lock on
 * the sorted pair, the key of docs/backend/database.md § chat_rooms. Taken at
 * the start of the transaction, before any read but the one that finds the
 * pair; released at commit or rollback.
 */
export async function lockPair(db: Executor, a: string, b: string) {
  await sql`select pg_advisory_xact_lock(hashtextextended(least(${a}::uuid, ${b}::uuid)::text || greatest(${a}::uuid, ${b}::uuid)::text, 0))`.execute(
    db,
  );
}
