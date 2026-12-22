import { Injectable } from '@nestjs/common';
import { sql, type ExpressionBuilder } from 'kysely';
import { jsonArrayFrom, jsonObjectFrom } from 'kysely/helpers/postgres';
import type { Database, Executor } from '../../database/executor.js';
import type { LatLng } from '../../reference/domain/places-provider.js';

/** Who reads the session, and from where (`lat`/`lng`, else the home district centre). */
export interface Viewer {
  userId: string;
  origin: LatLng | null;
}

export type MySessionsScope = 'upcoming' | 'past' | 'drafts';

/** The sort key of the last item of a page and its id (keyset pagination). */
export type SessionCursor = [key: string, id: string];

/** Stored columns compared for `replacement_changes`, named as in the request bodies. */
const COMPARED_COLUMNS = [
  'name',
  'description',
  'category_id',
  'custom_category',
  'start_time',
  'end_time',
  'confirmation_deadline',
  'place_id',
  'place_name',
  'address',
  'location',
  'location_note',
  'area_id',
  'fee_type',
  'fee_amount',
  'min_participants',
  'max_participants',
  'reserved_slots',
  'privacy',
  'auto_cancel',
];

/** `true` when the profile `u.id` names has an accepted friendship with the viewer, through the unique (least, greatest) index. */
export function isFriend(userRef: string, viewerId: string) {
  const user = sql.ref(userRef);
  return sql<boolean>`exists (
    select 1 from friendships f
    where f.status = 'accepted'
      and least(f.requester_id, f.addressee_id) = least(${user}, ${viewerId}::uuid)
      and greatest(f.requester_id, f.addressee_id) = greatest(${user}, ${viewerId}::uuid)
  )`;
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
 * `true` when the session `s` is `friend_only` and the viewer is neither its
 * host nor the host's friend: profiles and friends lists leave it out
 * (sessions.md § GET /sessions/{id}).
 */
export function hiddenByPrivacy(viewerId: string) {
  return sql<boolean>`(s.privacy = 'friend_only' and s.host_id <> ${viewerId}::uuid
    and s.host_id not in (${friendIdsOf(viewerId)}))`;
}

/** Finished sessions hosted by the profile `userRef` names: `hosted_count` of [Me](docs/backend/api/objects.md#me). */
export function hostedCount(userRef: string) {
  const user = sql.ref(userRef);
  return sql<number>`(
    select count(*)::int from sessions hs
    where hs.host_id = ${user} and hs.status = 'finished'
  )`;
}

/**
 * The attendance record of the profile `userRef` names, as `attended_count`
 * / `attendance_recorded_count` of [Me](docs/backend/api/objects.md#me):
 * participations in other people's sessions that went ahead (`confirmed`
 * or `finished`) with `attended = true`. A late leave's absence on a session
 * later cancelled or rescheduled doesn't count.
 */
export function attendedCount(userRef: string) {
  const user = sql.ref(userRef);
  return sql<number>`(
    select count(*)::int from participations ap
    join sessions hs on hs.id = ap.session_id
    where ap.user_id = ${user} and hs.host_id <> ap.user_id
      and hs.status in ('confirmed', 'finished') and ap.attended
  )`;
}

/** As `attendedCount`, with `attended is not null`: the participations whose attendance was recorded. */
export function recordedCount(userRef: string) {
  const user = sql.ref(userRef);
  return sql<number>`(
    select count(*)::int from participations ap
    join sessions hs on hs.id = ap.session_id
    where ap.user_id = ${user} and hs.host_id <> ap.user_id
      and hs.status in ('confirmed', 'finished') and ap.attended is not null
  )`;
}

/** Builds expressions over `sessions as s`. */
export type SessionExpressions = ExpressionBuilder<
  Database & { s: Database['sessions'] },
  's'
>;

/** The viewer's origin as `geography`: `lat`/`lng`, else the centre of the home district, else `null`. */
export function viewerOrigin(viewer: Viewer) {
  const request =
    viewer.origin === null
      ? sql`null::extensions.geography`
      : sql`extensions.st_point(${viewer.origin.lng}, ${viewer.origin.lat}, 4326)::extensions.geography`;
  return sql`coalesce(${request}, (
    select d.center from profiles hp
    join districts d on d.code = hp.home_district_code
    where hp.id = ${viewer.userId}::uuid
  ))`;
}

/**
 * The sessions Home and search list (sessions.md § GET /home, § GET
 * /sessions): `open` or `confirmed` and not started, hosted by someone else,
 * visible (the status leaves drafts out; no block either way), not hidden by
 * the caller's report, and `friend_only` only from a friend. A report hides
 * the session whatever its `status`: v1 reviews no report.
 */
export function discoverable(eb: SessionExpressions, userId: string) {
  return eb.and([
    eb('s.status', 'in', ['open', 'confirmed']),
    sql<boolean>`s.start_time > now()`,
    eb('s.host_id', '<>', userId),
    eb.not(blockedEitherWay('s.host_id', userId)),
    eb.not(
      eb.exists(
        eb
          .selectFrom('reports as r')
          .select(sql`1`.as('one'))
          .whereRef('r.session_id', '=', 's.id')
          .where('r.reporter_id', '=', userId)
          .where('r.hide_session', '=', true),
      ),
    ),
    eb.or([
      eb('s.privacy', '<>', 'friend_only'),
      sql<boolean>`s.host_id in (${friendIdsOf(userId)})`,
    ]),
  ]);
}

/**
 * [SessionSummary](docs/backend/api/objects.md#sessionsummary) columns of
 * `sessions as s`, for `jsonObjectFrom` / `jsonArrayFrom` subqueries that
 * `presentSessionSummary` renders.
 */
export function sessionSummary(
  eb: ExpressionBuilder<Database & { s: Database['sessions'] }, 's'>,
) {
  return [
    's.id',
    's.name',
    's.status',
    's.custom_category',
    's.start_time',
    's.end_time',
    's.place_name',
    's.cover_photo_path',
    jsonObjectFrom(
      eb
        .selectFrom('categories as c')
        .select(['c.id', 'c.name', 'c.slug'])
        .whereRef('c.id', '=', 's.category_id'),
    ).as('category'),
    jsonObjectFrom(
      eb
        .selectFrom('areas as a')
        .innerJoin('districts as d', 'd.code', 'a.district_code')
        .select([
          'a.id',
          'a.name',
          'a.district',
          'a.district_code',
          'a.city',
          'd.city_label',
        ])
        .whereRef('a.id', '=', 's.area_id'),
    ).as('area'),
  ] as const;
}

/** A draft whose start has passed reads without its times (me.md § GET /me/sessions). */
function draftTime(
  column: 'start_time' | 'end_time' | 'confirmation_deadline',
) {
  const ref = sql.ref(`s.${column}`);
  return sql<Date | null>`case when s.status = 'draft' and s.start_time <= now() then null else ${ref} end`.as(
    column,
  );
}

/**
 * Read model for [Session](docs/backend/api/objects.md#session): the stored
 * fields and every computed one that needs other rows, in one statement per
 * page. `available_slots` and `fee_per_person` follow from the columns and
 * are computed by the presenter with the domain's rules.
 */
@Injectable()
export class SessionQuery {
  /**
   * The session as `viewer` sees it, or `undefined` when it doesn't exist or
   * is hidden (sessions.md § Visibility). `acrossBlock` reads it whatever
   * the blocks with its host: for the response of a leave, which ends the
   * `joined` participation that kept it visible.
   */
  find(db: Executor, id: string, viewer: Viewer, acrossBlock = false) {
    return this.select(db, viewer, acrossBlock)
      .where('s.id', '=', id)
      .executeTakeFirst();
  }

  /**
   * `GET /me/sessions` (me.md): `limit + 1` rows from after `cursor`, so the
   * caller can tell whether another page follows. `todayStart` is 00:00 of
   * the current `Asia/Jakarta` day.
   */
  listMine(
    db: Executor,
    viewer: Viewer,
    scope: MySessionsScope,
    todayStart: Date,
    page: { cursor: SessionCursor | undefined; limit: number },
  ) {
    const { userId } = viewer;
    let query = this.select(db, viewer);

    if (scope === 'drafts') {
      query = query
        .where('s.host_id', '=', userId)
        .where('s.status', '=', 'draft')
        .orderBy('s.updated_at', 'desc')
        .orderBy('s.id', 'desc');
      if (page.cursor)
        query = query.where(
          sql<boolean>`(s.updated_at, s.id) < (${page.cursor[0]}::timestamptz, ${page.cursor[1]}::uuid)`,
        );
    } else {
      const upcoming = scope === 'upcoming';
      query = query
        .where('s.status', '<>', 'draft')
        .where((eb) =>
          eb.or([
            eb('s.host_id', '=', userId),
            eb.exists(
              eb
                .selectFrom('participations as mp')
                .select(sql`1`.as('one'))
                .whereRef('mp.session_id', '=', 's.id')
                .where('mp.user_id', '=', userId)
                .where('mp.status', 'in', ['joined', 'pending']),
            ),
          ]),
        )
        .where('s.start_time', upcoming ? '>=' : '<', todayStart)
        .orderBy('s.start_time', upcoming ? 'asc' : 'desc')
        .orderBy('s.id', upcoming ? 'asc' : 'desc');
      if (page.cursor)
        query = query.where(
          upcoming
            ? sql<boolean>`(s.start_time, s.id) > (${page.cursor[0]}::timestamptz, ${page.cursor[1]}::uuid)`
            : sql<boolean>`(s.start_time, s.id) < (${page.cursor[0]}::timestamptz, ${page.cursor[1]}::uuid)`,
        );
    }

    return query.limit(page.limit + 1).execute();
  }

  /**
   * `GET /users/{id}/sessions` (social.md): `limit + 1` sessions of the
   * user as `viewer` sees them, newest first. `attended` and `hosted` are the
   * sessions `attendedCount` and `hostedCount` count. Others don't see the
   * sessions `hiddenByPrivacy` hides from them.
   */
  listOfUser(
    db: Executor,
    viewer: Viewer,
    userId: string,
    role: 'attended' | 'hosted',
    page: { cursor: SessionCursor | undefined; limit: number },
  ) {
    let query = this.select(db, viewer);
    query =
      role === 'hosted'
        ? query
            .where('s.host_id', '=', userId)
            .where('s.status', '=', 'finished')
        : query
            .where('s.host_id', '<>', userId)
            .where('s.status', 'in', ['confirmed', 'finished'])
            .where((eb) =>
              eb.exists(
                eb
                  .selectFrom('participations as ap')
                  .select(sql`1`.as('one'))
                  .whereRef('ap.session_id', '=', 's.id')
                  .where('ap.user_id', '=', userId)
                  .where('ap.attended', '=', true),
              ),
            );
    if (viewer.userId !== userId)
      query = query.where((eb) => eb.not(hiddenByPrivacy(viewer.userId)));
    query = query.orderBy('s.start_time', 'desc').orderBy('s.id', 'desc');
    if (page.cursor)
      query = query.where(
        sql<boolean>`(s.start_time, s.id) < (${page.cursor[0]}::timestamptz, ${page.cursor[1]}::uuid)`,
      );
    return query.limit(page.limit + 1).execute();
  }

  /**
   * The sessions `build` filters, orders and limits, each read as `find`
   * reads it: the lists of Home and search.
   */
  list(
    db: Executor,
    viewer: Viewer,
    build: (query: SessionSelect) => SessionSelect,
  ) {
    return build(this.select(db, viewer)).execute();
  }

  /** `true` when `viewerOrigin` isn't `null`: the request has `lat`/`lng` or the caller a home district. */
  async hasOrigin(db: Executor, viewer: Viewer): Promise<boolean> {
    const row = await db
      .selectNoFrom(
        sql<boolean>`${viewerOrigin(viewer)} is not null`.as('has_origin'),
      )
      .executeTakeFirstOrThrow();
    return row.has_origin;
  }

  private select(db: Executor, viewer: Viewer, acrossBlock = false) {
    const { userId } = viewer;
    const origin = viewerOrigin(viewer);
    const query = db
      .selectFrom('sessions as s')
      .select((eb) => {
        // ProfileSummary columns (objects.md § ProfileSummary) of `profiles`.
        const profile = () =>
          eb
            .selectFrom('profiles')
            .select([
              'profiles.id',
              'profiles.username',
              'profiles.name',
              'profiles.photo_path',
              isFriend('profiles.id', userId).as('is_friend'),
            ]);
        return [
          's.id',
          's.status',
          's.name',
          's.description',
          's.custom_category',
          's.cover_photo_path',
          draftTime('start_time'),
          draftTime('end_time'),
          draftTime('confirmation_deadline'),
          's.place_id',
          's.place_name',
          's.address',
          sql<
            number | null
          >`extensions.st_y(s.location::extensions.geometry)`.as('lat'),
          sql<
            number | null
          >`extensions.st_x(s.location::extensions.geometry)`.as('lng'),
          's.location_note',
          's.fee_type',
          's.fee_amount',
          's.min_participants',
          's.max_participants',
          's.reserved_slots',
          's.privacy',
          's.auto_cancel',
          's.cancel_reason',
          's.rescheduled_from_id',
          's.created_at',
          's.updated_at',
          // Cursor keys with the column's full microsecond precision.
          sql<string>`to_char(s.start_time at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')`.as(
            'start_time_key',
          ),
          sql<string>`to_char(s.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')`.as(
            'updated_at_key',
          ),
          jsonObjectFrom(
            eb
              .selectFrom('categories as c')
              .select(['c.id', 'c.name', 'c.slug'])
              .whereRef('c.id', '=', 's.category_id'),
          ).as('category'),
          jsonObjectFrom(
            eb
              .selectFrom('areas as a')
              .innerJoin('districts as d', 'd.code', 'a.district_code')
              .select([
                'a.id',
                'a.name',
                'a.district',
                'a.district_code',
                'a.city',
                'd.city_label',
              ])
              .whereRef('a.id', '=', 's.area_id'),
          ).as('area'),
          // The host's ProfileSummary plus their record (objects.md § Session `host`).
          jsonObjectFrom(
            profile()
              .select([
                attendedCount('profiles.id').as('attended_count'),
                recordedCount('profiles.id').as('recorded_count'),
                hostedCount('profiles.id').as('hosted_count'),
              ])
              .whereRef('profiles.id', '=', 's.host_id'),
          )
            .$notNull()
            .as('host'),
          sql<boolean>`s.host_id = ${userId}::uuid`.as('is_host'),
          eb
            .selectFrom('participations as p')
            .select(sql<number>`count(*)::int`.as('n'))
            .whereRef('p.session_id', '=', 's.id')
            .where('p.status', '=', 'joined')
            .as('joined_count'),
          // Ended, cancelled and rescheduled sessions have no distance
          // (objects.md § Session).
          sql<number | null>`case
          when s.status in ('finished', 'cancelled', 'rescheduled') then null
          else round((extensions.st_distance(s.location, ${origin}) / 1000)::numeric, 1)::float8
        end`.as('distance_km'),
          sql<string | null>`case
          when s.host_id = ${userId}::uuid and s.status <> 'draft' then 'joined'
          else (select mp.status from participations mp where mp.session_id = s.id and mp.user_id = ${userId}::uuid)
        end`.as('my_participation_status'),
          // The latest invitation, while it's pending, declined or expired
          // and the session can still be joined.
          jsonObjectFrom(
            eb
              .selectFrom('invitations as i')
              .select([
                'i.id',
                'i.session_id',
                'i.source',
                'i.status',
                'i.sent_at',
              ])
              .where(
                sql<boolean>`i.id = (
                select li.id from invitations li
                where li.session_id = s.id and li.user_id = ${userId}::uuid
                order by li.sent_at desc, li.id desc
                limit 1
              )`,
              )
              .where('i.status', 'in', ['pending', 'declined', 'expired'])
              .where('s.status', 'in', ['open', 'confirmed'])
              .where(sql<boolean>`s.start_time > now()`),
          ).as('my_invitation'),
          jsonArrayFrom(
            profile()
              .innerJoin('participations as p', 'p.user_id', 'profiles.id')
              .whereRef('p.session_id', '=', 's.id')
              .where('p.status', '=', 'joined')
              .where(isFriend('profiles.id', userId))
              .orderBy('p.joined_at')
              .orderBy('profiles.id')
              .limit(3),
          ).as('friends_going'),
          eb
            .selectFrom('participations as p')
            .select(sql<number>`count(*)::int`.as('n'))
            .whereRef('p.session_id', '=', 's.id')
            .where('p.status', '=', 'joined')
            .where(isFriend('p.user_id', userId))
            .as('friends_going_count'),
          // The caller first when joined, then the host, then by joined_at.
          jsonArrayFrom(
            profile()
              .innerJoin('participations as p', 'p.user_id', 'profiles.id')
              .whereRef('p.session_id', '=', 's.id')
              .where('p.status', '=', 'joined')
              .orderBy(sql`profiles.id = ${userId}::uuid`, 'desc')
              .orderBy(sql`profiles.id = s.host_id`, 'desc')
              .orderBy('p.joined_at')
              .orderBy('profiles.id')
              .limit(6),
          ).as('participants_preview'),
          eb
            .selectFrom('chat_rooms as r')
            .innerJoin('chat_members as m', 'm.chat_room_id', 'r.id')
            .select('r.id')
            .whereRef('r.session_id', '=', 's.id')
            .where('m.user_id', '=', userId)
            .as('chat_room_id'),
          jsonObjectFrom(
            eb
              .selectFrom('sessions as n')
              .select(['n.id', 'n.start_time'])
              .whereRef('n.rescheduled_from_id', '=', 's.id'),
          ).as('rescheduled_to'),
          jsonObjectFrom(
            eb
              .selectFrom('sessions as o')
              .select(['o.id', 'o.start_time'])
              .whereRef('o.id', '=', 's.rescheduled_from_id'),
          ).as('rescheduled_from'),
          // Compared with the replacement when there is one, else with the
          // session this one replaced; `null` when neither exists.
          sql<string[] | null>`(
          select array_remove(array[${sql.join(
            COMPARED_COLUMNS.map((column) => {
              const value =
                column === 'location'
                  ? sql`o.location::text is distinct from s.location::text`
                  : sql`${sql.ref(`o.${column}`)} is distinct from ${sql.ref(`s.${column}`)}`;
              return sql`case when ${value} then ${column} end`;
            }),
          )}]::text[], null)
          from sessions o
          where o.id = coalesce(
            (select n.id from sessions n where n.rescheduled_from_id = s.id),
            s.rescheduled_from_id
          )
        )`.as('replacement_changes'),
        ];
      })
      .where((eb) =>
        eb.or([eb('s.status', '<>', 'draft'), eb('s.host_id', '=', userId)]),
      );
    return acrossBlock
      ? query
      : query.where((eb) => eb.not(hiddenByBlock(userId)));
  }
}

/** The `SessionQuery` statement, before its filters, order and limit. */
export type SessionSelect = ReturnType<SessionQuery['select']>;

export type SessionView = NonNullable<
  Awaited<ReturnType<SessionQuery['find']>>
>;
