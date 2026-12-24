import { sql } from 'kysely';
import type { Executor } from './executor.js';

/**
 * Locks the profiles of users about to get a row in a session or a group,
 * before that session or room (docs/backend/api/conventions.md §
 * Concurrency), and returns them. `DELETE /me`, a suspension and a ban lock
 * the profile first too, `FOR NO KEY UPDATE`, and then the user's sessions.
 * `FOR SHARE` waits for them, and the values returned, like every read
 * after it, are from after the wait. The foreign key checks'
 * `FOR KEY SHARE` doesn't wait, so a transaction that holds a session can
 * still write a row for a user whose deletion waits for that session.
 */
export function lockProfiles(db: Executor, userIds: readonly string[]) {
  return db
    .selectFrom('profiles')
    .select([
      'id',
      'deleted_at',
      sql<Date | null>`case when suspended_until > now() then suspended_until end`.as(
        'suspended_until',
      ),
    ])
    .where('id', 'in', userIds)
    .orderBy('id')
    .forShare()
    .execute();
}
