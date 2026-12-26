import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import { jsonObjectFrom } from 'kysely/helpers/postgres';
import type { Executor } from '../../database/executor.js';
import { escapeLike } from '../../database/like.js';
import {
  blockedEitherWay,
  hiddenByBlock,
  hiddenByPrivacy,
  relationshipOf,
} from '../../read-models/visibility.js';
import { sessionSummary } from '../../read-models/session-summary.js';

export type FriendsList = 'accepted' | 'incoming' | 'outgoing';

/**
 * The list, the last item's sort key and its id (keyset pagination): the
 * friend's `name` for `accepted`, the request's `created_at` otherwise. The
 * list makes a cursor of one list fail on another.
 */
export type FriendsCursor = [list: FriendsList, key: string, id: string];

/**
 * Read model for [Friendship](docs/backend/api/objects.md#friendship): the
 * row, the other person as a ProfileSummary and, on the accepted list, the
 * friend's next session, in one statement per page.
 */
@Injectable()
export class FriendshipQuery {
  /** The friendship as `viewerId` sees it, when they're one of the two. */
  find(db: Executor, viewerId: string, id: string) {
    return this.select(db, viewerId).where('f.id', '=', id).executeTakeFirst();
  }

  /**
   * `GET /friends`: `limit + 1` rows of the list from after `cursor`.
   * Friends by name, then the friendship's id; requests newest first.
   */
  list(
    db: Executor,
    viewerId: string,
    filter: { list: FriendsList; q: string | undefined },
    page: { cursor: FriendsCursor | undefined; limit: number },
  ) {
    let query = this.select(db, viewerId).$if(
      filter.list === 'accepted',
      (qb) =>
        qb.select((eb) =>
          // social.md § GET /friends: the friend's next upcoming session, hosted
          // or joined (the host's participation is `joined` too), visible to the
          // viewer (sessions.md § Visibility), `friend_only` ones only as the
          // host or the host's friend.
          jsonObjectFrom(
            eb
              .selectFrom('sessions as s')
              .select(sessionSummary)
              .where('s.status', 'in', ['open', 'confirmed'])
              .where(sql<boolean>`s.start_time > now()`)
              .where((w) =>
                w.exists(
                  w
                    .selectFrom('participations as p')
                    .select(sql`1`.as('one'))
                    .whereRef('p.session_id', '=', 's.id')
                    .whereRef('p.user_id', '=', 'u.id')
                    .where('p.status', '=', 'joined'),
                ),
              )
              .where((w) => w.not(hiddenByBlock(viewerId)))
              .where((w) => w.not(hiddenByPrivacy(viewerId)))
              .orderBy('s.start_time')
              .orderBy('s.id')
              .limit(1),
          ).as('next_session'),
        ),
    );
    const { cursor } = page;

    if (filter.list === 'accepted') {
      query = query
        .where('f.status', '=', 'accepted')
        .orderBy('u.name')
        .orderBy('f.id');
      if (filter.q) {
        const q = escapeLike(filter.q);
        query = query.where((eb) =>
          eb.or([
            eb('u.username', 'ilike', `${q}%`),
            eb('u.name', 'ilike', `%${q}%`),
          ]),
        );
      }
      if (cursor)
        query = query.where(
          sql<boolean>`(u.name, f.id) > (${cursor[1]}, ${cursor[2]}::uuid)`,
        );
    } else {
      query = query
        .where('f.status', '=', 'pending')
        .where(
          filter.list === 'incoming' ? 'f.addressee_id' : 'f.requester_id',
          '=',
          viewerId,
        )
        .orderBy('f.created_at', 'desc')
        .orderBy('f.id', 'desc');
      if (cursor)
        query = query.where(
          sql<boolean>`(f.created_at, f.id) < (${cursor[1]}::timestamptz, ${cursor[2]}::uuid)`,
        );
    }
    return query.limit(page.limit + 1).execute();
  }

  /**
   * `GET /users/suggestions` (social.md): users `joined` in sessions the
   * viewer is `joined` in (the host included), with no friendship row with
   * the viewer (so neither friends nor a pending request either way), no
   * block either way, and a live profile. By shared sessions, then the
   * latest shared start, then id.
   */
  suggestions(db: Executor, viewerId: string, limit: number) {
    const shared = db
      .selectFrom('participations as mine')
      .innerJoin('participations as o', 'o.session_id', 'mine.session_id')
      .innerJoin('sessions as s', 's.id', 'mine.session_id')
      .select([
        'o.user_id',
        sql<number>`count(*)::int`.as('shared_session_count'),
        sql<Date>`max(s.start_time)`.as('last_start_time'),
        sql<string>`(array_agg(s.id order by s.start_time desc, s.id desc))[1]`.as(
          'last_session_id',
        ),
      ])
      .where('mine.user_id', '=', viewerId)
      .where('mine.status', '=', 'joined')
      .where('o.status', '=', 'joined')
      .where('o.user_id', '<>', viewerId)
      // People from a cancelled session never met, and a rescheduled one is
      // held as its replacement.
      .where('s.status', 'not in', ['cancelled', 'rescheduled'])
      .groupBy('o.user_id');

    return db
      .selectFrom(shared.as('g'))
      .innerJoin('profiles as u', 'u.id', 'g.user_id')
      .select((eb) => [
        'u.id',
        'u.username',
        'u.name',
        'u.photo_path',
        'g.shared_session_count',
        jsonObjectFrom(
          eb
            .selectFrom('sessions as s')
            .select(sessionSummary)
            .whereRef('s.id', '=', 'g.last_session_id'),
        )
          .$notNull()
          .as('last_shared_session'),
      ])
      .where('u.deleted_at', 'is', null)
      .where(
        sql<boolean>`not exists (
          select 1 from friendships f
          where least(f.requester_id, f.addressee_id) = least(u.id, ${viewerId}::uuid)
            and greatest(f.requester_id, f.addressee_id) = greatest(u.id, ${viewerId}::uuid)
        )`,
      )
      .where((eb) => eb.not(blockedEitherWay('u.id', viewerId)))
      .orderBy('g.shared_session_count', 'desc')
      .orderBy('g.last_start_time', 'desc')
      .orderBy('u.id')
      .limit(limit)
      .execute();
  }

  private select(db: Executor, viewerId: string) {
    return db
      .selectFrom('friendships as f')
      .innerJoin('profiles as u', (join) =>
        join.on(
          sql<boolean>`u.id = case when f.requester_id = ${viewerId}::uuid then f.addressee_id else f.requester_id end`,
        ),
      )
      .select([
        'f.id',
        'f.status',
        'f.requester_id',
        'f.created_at',
        // Cursor key with the column's full microsecond precision.
        sql<string>`to_char(f.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')`.as(
          'created_at_key',
        ),
        'u.id as user_id',
        'u.username',
        'u.name',
        'u.photo_path',
        relationshipOf('f', viewerId).as('relationship'),
      ])
      .where((eb) =>
        eb.or([
          eb('f.requester_id', '=', viewerId),
          eb('f.addressee_id', '=', viewerId),
        ]),
      );
  }
}

export type FriendshipView = NonNullable<
  Awaited<ReturnType<FriendshipQuery['find']>>
>;
export type FriendsListItem = Awaited<
  ReturnType<FriendshipQuery['list']>
>[number];
export type SuggestionView = Awaited<
  ReturnType<FriendshipQuery['suggestions']>
>[number];
