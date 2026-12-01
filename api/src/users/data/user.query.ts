import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import { jsonArrayFrom, jsonObjectFrom } from 'kysely/helpers/postgres';
import type { Executor } from '../../database/executor.js';
import {
  blockedEitherWay,
  isFriend,
  sessionSummary,
} from '../../sessions/data/session.query.js';
import { profileRecord } from './me.query.js';

/** The match group (0: username prefix, 1: name only), the sort key in it and the id (keyset pagination). */
export type UserSearchCursor = [group: 0 | 1, key: string, id: string];

/** `q` inside a `LIKE` pattern: `%`, `_` and `\` match themselves. */
export function escapeLike(q: string): string {
  return q.replace(/[\\%_]/g, '\\$&');
}

/** Accepted friends of the profile `userRef` names who are also the viewer's friends (objects.md § Profile). */
export function mutualFriendsCount(userRef: string, viewerId: string) {
  const user = sql.ref(userRef);
  return sql<number>`(
    select count(*)::int from (
      select case when f.requester_id = ${user} then f.addressee_id else f.requester_id end as friend_id
      from friendships f
      where f.status = 'accepted'
        and (f.requester_id = ${user} or f.addressee_id = ${user})
    ) m
    where ${isFriend('m.friend_id', viewerId)}
  )`;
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
        isFriend('p.id', viewerId).as('is_friend'),
        ...profileRecord(eb),
        sql<number>`case when p.id = ${viewerId}::uuid then 0 else ${mutualFriendsCount('p.id', viewerId)} end`.as(
          'mutual_friends_count',
        ),
        sql<boolean>`exists (
          select 1 from blocks b
          where b.blocker_id = ${viewerId}::uuid and b.blocked_id = p.id
        )`.as('is_blocked'),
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
        // (sessions.md § Visibility: no block either way).
        jsonArrayFrom(
          eb
            .selectFrom('sessions as s')
            .select(sessionSummary)
            .whereRef('s.host_id', '=', 'p.id')
            .where('s.status', 'in', ['open', 'confirmed'])
            .where(sql<boolean>`s.start_time > now()`)
            .where((w) => w.not(blockedEitherWay('s.host_id', viewerId)))
            .orderBy('s.start_time')
            .orderBy('s.id')
            .limit(5),
        ).as('hosting_soon'),
      ])
      .where('p.id', '=', userId)
      .where('p.deleted_at', 'is', null)
      .where(
        sql<boolean>`not exists (
          select 1 from blocks b
          where b.blocker_id = p.id and b.blocked_id = ${viewerId}::uuid
        )`,
      )
      .executeTakeFirst();
  }
}

export type UserSearchView = Awaited<ReturnType<UserQuery['search']>>[number];
export type ProfileView = NonNullable<
  Awaited<ReturnType<UserQuery['profile']>>
>;
