import { sql } from 'kysely';
import type { Relationship } from './profile-summary.js';

// SQL predicates on the viewer's friendships and blocks, for the read models
// of every module.

/** `true` when the friendship `f` is the viewer's with the profile `userRef` names, in the form of the unique (least, greatest) index. */
export function isPairOf(userRef: string, viewerId: string) {
  const user = sql.ref(userRef);
  return sql<boolean>`(least(f.requester_id, f.addressee_id) = least(${user}, ${viewerId}::uuid)
    and greatest(f.requester_id, f.addressee_id) = greatest(${user}, ${viewerId}::uuid))`;
}

/** `true` when the profile `userRef` names has an accepted friendship with the viewer. */
export function isFriend(userRef: string, viewerId: string) {
  return sql<boolean>`exists (
    select 1 from friendships f
    where f.status = 'accepted' and ${isPairOf(userRef, viewerId)}
  )`;
}

/**
 * `relationship` of the profile `userRef` names (objects.md §
 * ProfileSummary). A block deletes the pair's friendship, so the blocks are
 * read only without one.
 */
export function relationshipTo(userRef: string, viewerId: string) {
  const user = sql.ref(userRef);
  return sql<Relationship>`coalesce(
    (
      select ${relationshipOf(viewerId)} from friendships f
      where ${isPairOf(userRef, viewerId)}
    ),
    (select 'blocked' from blocks b where b.blocker_id = ${viewerId}::uuid and b.blocked_id = ${user}),
    'none'
  )`;
}

/** `relationship` of the other person of the viewer's row in `friendships as f`. */
export function relationshipOf(viewerId: string) {
  return sql<Relationship>`case
    when f.status = 'accepted' then 'friends'
    when f.requester_id = ${viewerId}::uuid then 'request_sent'
    else 'request_received'
  end`;
}

/**
 * The ids of the viewer's accepted friends, read through the
 * `(requester_id, status)` and `(addressee_id, status)` indexes. `x in (…)`
 * is `isFriend(x)` in a `where` without hashing every friendship.
 */
export function friendIdsOf(viewerId: string) {
  return sql<string>`select case when f.requester_id = ${viewerId}::uuid then f.addressee_id else f.requester_id end
    from friendships f
    where f.status = 'accepted'
      and (f.requester_id = ${viewerId}::uuid or f.addressee_id = ${viewerId}::uuid)`;
}

/** `true` when the profile `userRef` names and the viewer blocked each other in either direction (social.md § Blocks apply everywhere). */
export function blockedEitherWay(userRef: string, viewerId: string) {
  const user = sql.ref(userRef);
  return sql<boolean>`exists (
    select 1 from blocks b
    where (b.blocker_id = ${user} and b.blocked_id = ${viewerId}::uuid)
       or (b.blocker_id = ${viewerId}::uuid and b.blocked_id = ${user})
  )`;
}

/** `true` when the profile `userRef` names blocked the viewer: it then reads as missing (social.md § Blocks apply everywhere). */
export function blocksViewer(userRef: string, viewerId: string) {
  return sql<boolean>`exists (
    select 1 from blocks b
    where b.blocker_id = ${sql.ref(userRef)} and b.blocked_id = ${viewerId}::uuid
  )`;
}

/**
 * `true` when a block hides the session `s` from the viewer (sessions.md §
 * Visibility): its host and the viewer blocked each other either way, and
 * the viewer has no `joined` participation in it.
 */
export function hiddenByBlock(viewerId: string) {
  return sql<boolean>`(${blockedEitherWay('s.host_id', viewerId)} and not exists (
    select 1 from participations vp
    where vp.session_id = s.id and vp.user_id = ${viewerId}::uuid
      and vp.status = 'joined'
  ))`;
}

/**
 * `true` when the viewer may see the session `s` (sessions.md §
 * Visibility): it isn't someone else's draft, and no block hides it.
 * `acrossBlock` leaves the blocks out.
 */
export function visibleTo(viewerId: string, acrossBlock = false) {
  const published = sql<boolean>`(s.status <> 'draft' or s.host_id = ${viewerId}::uuid)`;
  return acrossBlock
    ? published
    : sql<boolean>`(${published} and not ${hiddenByBlock(viewerId)})`;
}

/**
 * `true` when the session `s` is `friend_only` and the viewer is neither its
 * host nor the host's friend: profiles and friends lists leave it out
 * (sessions.md § GET /sessions/{id}).
 */
export function hiddenByPrivacy(viewerId: string) {
  return sql<boolean>`(s.privacy = 'friend_only' and s.host_id <> ${viewerId}::uuid
    and s.host_id not in (${friendIdsOf(viewerId)}))`;
}

/** Accepted friends of the profile `userRef` names who are also the viewer's friends (objects.md § Profile). `0` for the viewer themself. */
export function mutualFriendsCount(userRef: string, viewerId: string) {
  const user = sql.ref(userRef);
  return sql<number>`case when ${user} = ${viewerId}::uuid then 0 else (
    select count(*)::int from (
      select case when f.requester_id = ${user} then f.addressee_id else f.requester_id end as friend_id
      from friendships f
      where f.status = 'accepted'
        and (f.requester_id = ${user} or f.addressee_id = ${user})
    ) m
    where m.friend_id in (${friendIdsOf(viewerId)})
  ) end`;
}
