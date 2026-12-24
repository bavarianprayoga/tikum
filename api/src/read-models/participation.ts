import { sql } from 'kysely';

// How a user takes part in a session: their row in `participations` and in
// `join_requests`, for the read models of every module.

/** The caller's part in a session (objects.md § Session `my_participation_status`). */
export const participationStatuses = [
  'pending',
  'joined',
  'left',
  'rejected',
  'expired',
] as const;
export type ParticipationStatus = (typeof participationStatuses)[number];

/**
 * The user's part in the session `sessionRef` names, `null` without one. A
 * join request comes first: joining deletes it, so next to one the
 * participation can only be `left`.
 */
export function participationStatus(sessionRef: string, userId: string) {
  const session = sql.ref(sessionRef);
  return sql<ParticipationStatus | null>`coalesce(
    (select jr.status from join_requests jr where jr.session_id = ${session} and jr.user_id = ${userId}::uuid),
    (select mp.status from participations mp
     where mp.session_id = ${session} and mp.user_id = ${userId}::uuid and mp.status in ('joined', 'left'))
  )`;
}

/** The ids of the sessions the user has joined (as host too) or asked to join. */
export function involvedSessionIds(userId: string) {
  return sql<string>`(
    select mp.session_id from participations mp
    where mp.user_id = ${userId}::uuid and mp.status = 'joined'
    union all
    select jr.session_id from join_requests jr
    where jr.user_id = ${userId}::uuid and jr.status = 'pending'
  )`;
}
