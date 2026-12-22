import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import { jsonArrayFrom, jsonObjectFrom } from 'kysely/helpers/postgres';
import type { Executor } from '../../database/executor.js';
import { escapeLike } from '../../database/like.js';
import {
  blockedEitherWay,
  friendIdsOf,
  hiddenByPrivacy,
  isFriend,
  sessionSummary,
} from '../../sessions/data/session.query.js';
import { profileRecord } from './me.query.js';

/** The match group (0: username prefix, 1: name only), the sort key in it and the id (keyset pagination). */
export type UserSearchCursor = [group: 0 | 1, key: string, id: string];

/** `GET /users/{id}/friends`: the rank (0: the viewer, 1: the viewer's friends, 2: others), the name and the id. */
export type UserFriendsCursor = [rank: 0 | 1 | 2, name: string, id: string];

/** `true` when the viewer blocked the profile `p.id` names. */
const blockedByViewer = (viewerId: string) =>
  sql<boolean>`exists (
    select 1 from blocks b
    where b.blocker_id = ${viewerId}::uuid and b.blocked_id = p.id
  )`;

/** `true` when the profile `p.id` names blocked the viewer: its profile then reads as missing (social.md § Blocks apply everywhere). */
const blocksViewer = (viewerId: string) =>
  sql<boolean>`exists (
    select 1 from blocks b
    where b.blocker_id = p.id and b.blocked_id = ${viewerId}::uuid
  )`;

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

/**
 * Read models for other users: the search results of `GET /users` and the
 * [Profile](docs/backend/api/objects.md#profile) of `GET /users/{id}`
 * (social.md).
 */
@Injectable()
export class UserQuery {
  /**
   * `GET /users`: `limit + 1` live profiles other than the viewer, without
   * blocks either way, whose `username` starts with `q` (by username) or,
   * after those, whose `name` contains it (by name), then by id.
   */
  search(
    db: Executor,
    viewerId: string,
    q: string,
    page: { cursor: UserSearchCursor | undefined; limit: number },
  ) {
    const prefix = `${escapeLike(q)}%`;
    const group = sql<
      0 | 1
    >`case when u.username ilike ${prefix} then 0 else 1 end`;
    const key = sql<string>`case when u.username ilike ${prefix} then u.username else u.name end`;
    let query = db
      .selectFrom('profiles as u')
      .select([
        'u.id',
        'u.username',
        'u.name',
        'u.photo_path',
        isFriend('u.id', viewerId).as('is_friend'),
        mutualFriendsCount('u.id', viewerId).as('mutual_friends_count'),
        group.as('match_group'),
        key.as('sort_key'),
      ])
      .where('u.id', '<>', viewerId)
      .where('u.deleted_at', 'is', null)
      .where((eb) =>
        eb.or([
          eb('u.username', 'ilike', prefix),
          eb('u.name', 'ilike', `%${escapeLike(q)}%`),
        ]),
      )
      .where((eb) => eb.not(blockedEitherWay('u.id', viewerId)))
      .orderBy(group)
      .orderBy(key)
      .orderBy('u.id');
    if (page.cursor)
      query = query.where(
        sql<boolean>`(${group}, ${key}, u.id) > (${page.cursor[0]}::int, ${page.cursor[1]}, ${page.cursor[2]}::uuid)`,
      );
    return query.limit(page.limit + 1).execute();
  }

  /**
   * `GET /users/{id}`: `undefined` when there's no live profile or the user
   * blocked the viewer. A user the viewer blocked reads with `is_blocked`,
   * so they can be unblocked (social.md § Blocks apply everywhere).
   */
  profile(db: Executor, viewerId: string, userId: string) {
    return db
      .selectFrom('profiles as p')
      .select((eb) => [
        'p.id',
        'p.username',
        'p.name',
        'p.photo_path',
        'p.created_at',
        'p.friends_visibility',
        isFriend('p.id', viewerId).as('is_friend'),
        ...profileRecord(eb),
        mutualFriendsCount('p.id', viewerId).as('mutual_friends_count'),
        // Up to 3 of them by name (objects.md § Profile), whatever the
        // user's `friends_visibility`: none on the viewer's own profile or
        // when the viewer blocked the user.
        jsonArrayFrom(
          eb
            .selectFrom('friendships as mf')
            .innerJoin('profiles as m', (join) =>
              join.on(
                sql<boolean>`m.id = case when mf.requester_id = p.id then mf.addressee_id else mf.requester_id end`,
              ),
            )
            .select([
              'm.id',
              'm.username',
              'm.name',
              'm.photo_path',
              sql<boolean>`true`.as('is_friend'),
            ])
            .where('mf.status', '=', 'accepted')
            .where((w) =>
              w.or([
                w('mf.requester_id', '=', w.ref('p.id')),
                w('mf.addressee_id', '=', w.ref('p.id')),
              ]),
            )
            .where(isFriend('m.id', viewerId))
            .where('p.id', '<>', viewerId)
            .where((w) => w.not(blockedByViewer(viewerId)))
            .orderBy('m.name')
            .orderBy('m.id')
            .limit(3),
        ).as('mutual_friends'),
        blockedByViewer(viewerId).as('is_blocked'),
        jsonObjectFrom(
          eb
            .selectFrom('friendships as f')
            .select(['f.id', 'f.status', 'f.requester_id', 'f.created_at'])
            .where(
              sql<boolean>`least(f.requester_id, f.addressee_id) = least(p.id, ${viewerId}::uuid)`,
            )
            .where(
              sql<boolean>`greatest(f.requester_id, f.addressee_id) = greatest(p.id, ${viewerId}::uuid)`,
            ),
        ).as('friendship'),
        // Up to 5 upcoming sessions the user hosts that the viewer may see
        // (sessions.md § Visibility: no block either way), `friend_only`
        // ones only as the user or their friend.
        jsonArrayFrom(
          eb
            .selectFrom('sessions as s')
            .select(sessionSummary)
            .whereRef('s.host_id', '=', 'p.id')
            .where('s.status', 'in', ['open', 'confirmed'])
            .where(sql<boolean>`s.start_time > now()`)
            .where((w) => w.not(blockedEitherWay('s.host_id', viewerId)))
            .where((w) => w.not(hiddenByPrivacy(viewerId)))
            .orderBy('s.start_time')
            .orderBy('s.id')
            .limit(5),
        ).as('hosting_soon'),
      ])
      .where('p.id', '=', userId)
      .where('p.deleted_at', 'is', null)
      .where((eb) => eb.not(blocksViewer(viewerId)))
      .executeTakeFirst();
  }

  /**
   * What decides whether the viewer may read the lists of the user's
   * profile (`canSeeFriends`, social.md § GET /users/{id}/friends), or
   * `undefined` when the profile answers `404` (as `profile`).
   */
  access(db: Executor, viewerId: string, userId: string) {
    return db
      .selectFrom('profiles as p')
      .select([
        'p.friends_visibility',
        isFriend('p.id', viewerId).as('is_friend'),
        blockedByViewer(viewerId).as('is_blocked'),
      ])
      .where('p.id', '=', userId)
      .where('p.deleted_at', 'is', null)
      .where((eb) => eb.not(blocksViewer(viewerId)))
      .executeTakeFirst();
  }

  /**
   * `GET /users/{id}/friends`: `limit + 1` of the user's live friends without
   * a block either way with the viewer: the viewer first, then the viewer's
   * friends, then the others, each by name, then id. `q` matches as on
   * `GET /friends`. The rank answers `is_friend` (rank 1), so the friendship
   * with the viewer is read once a row.
   */
  async friends(
    db: Executor,
    viewerId: string,
    userId: string,
    q: string | undefined,
    page: { cursor: UserFriendsCursor | undefined; limit: number },
  ) {
    const rank = sql<
      0 | 1 | 2
    >`case when u.id = ${viewerId}::uuid then 0 when u.id in (${friendIdsOf(viewerId)}) then 1 else 2 end`;
    let query = db
      .selectFrom('friendships as f')
      .innerJoin('profiles as u', (join) =>
        join.on(
          sql<boolean>`u.id = case when f.requester_id = ${userId}::uuid then f.addressee_id else f.requester_id end`,
        ),
      )
      .select([
        'u.id',
        'u.username',
        'u.name',
        'u.photo_path',
        mutualFriendsCount('u.id', viewerId).as('mutual_friends_count'),
        rank.as('rank'),
      ])
      .where('f.status', '=', 'accepted')
      .where((eb) =>
        eb.or([
          eb('f.requester_id', '=', userId),
          eb('f.addressee_id', '=', userId),
        ]),
      )
      .where('u.deleted_at', 'is', null)
      .where((eb) => eb.not(blockedEitherWay('u.id', viewerId)))
      .orderBy('rank')
      .orderBy('u.name')
      .orderBy('u.id');
    if (q) {
      const like = escapeLike(q);
      query = query.where((eb) =>
        eb.or([
          eb('u.username', 'ilike', `${like}%`),
          eb('u.name', 'ilike', `%${like}%`),
        ]),
      );
    }
    if (page.cursor)
      query = query.where(
        sql<boolean>`(${rank}, u.name, u.id) > (${page.cursor[0]}::int, ${page.cursor[1]}, ${page.cursor[2]}::uuid)`,
      );
    const rows = await query.limit(page.limit + 1).execute();
    return rows.map((row) => ({ ...row, is_friend: row.rank === 1 }));
  }
}

export type UserSearchView = Awaited<ReturnType<UserQuery['search']>>[number];
export type UserFriendView = Awaited<ReturnType<UserQuery['friends']>>[number];
export type ProfileView = NonNullable<
  Awaited<ReturnType<UserQuery['profile']>>
>;
