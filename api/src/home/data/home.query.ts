import { Injectable } from '@nestjs/common';
import { sql, type RawBuilder } from 'kysely';
import { jsonObjectFrom } from 'kysely/helpers/postgres';
import type { Executor } from '../../database/executor.js';
import {
  SessionQuery,
  discoverable,
  viewerOrigin,
  type SessionView,
  type Viewer,
} from '../../sessions/data/session.query.js';
import { involvedSessionIds } from '../../read-models/participation.js';
import type { SessionExpressions } from '../../read-models/session-summary.js';
import { friendIdsOf } from '../../read-models/visibility.js';

/** Items per section (sessions.md § GET /home). */
const SECTION_SIZE = 10;
/** The radius of `popular_nearby`. */
const NEARBY_METRES = 10_000;

export type HomeSectionKey =
  'recommended' | 'popular_nearby' | 'friends' | 'hosts_joined';
type HomePart = 'happening_now' | HomeSectionKey;

/** Feed candidates: discoverable sessions the caller hasn't joined or asked to join. */
function feedCandidate(eb: SessionExpressions, userId: string) {
  return eb.and([
    discoverable(eb, userId),
    eb('s.id', 'not in', involvedSessionIds(userId)),
  ]);
}

/**
 * The reads of `GET /home` (sessions.md § GET /home). Ties in every order
 * fall back to `id`.
 */
@Injectable()
export class HomeQuery {
  constructor(private readonly sessions: SessionQuery) {}

  /** Whether the caller has interests, and their home district, which `viewerOrigin` falls back to. */
  preferences(db: Executor, userId: string) {
    return db
      .selectFrom('profiles as p')
      .select((eb) => [
        eb
          .exists(
            eb
              .selectFrom('user_interests as ui')
              .select('ui.category_id')
              .whereRef('ui.user_id', '=', 'p.id'),
          )
          .$castTo<boolean>()
          .as('has_interests'),
        jsonObjectFrom(
          eb
            .selectFrom('districts as d')
            .select(['d.code', 'd.name', 'd.city', 'd.city_label'])
            .whereRef('d.code', '=', 'p.home_district_code'),
        ).as('home_district'),
      ])
      .where('p.id', '=', userId)
      .executeTakeFirstOrThrow();
  }

  /**
   * The sessions of every part, in the part's order: one statement picks
   * them from the feed candidates and reads each one once, however many
   * parts show it.
   */
  async parts(
    db: Executor,
    viewer: Viewer,
  ): Promise<Record<HomePart, SessionView[]>> {
    const { userId } = viewer;
    const origin = viewerOrigin(viewer);
    /** A part's columns: its sessions, numbered in its order. */
    const inOrder = (part: HomePart, order: RawBuilder<unknown>) =>
      [
        sql<HomePart>`${part}::text`.as('part'),
        'c.id',
        sql<number>`row_number() over (order by ${order})`.as('position'),
      ] as const;
    const byStart = sql`c.start_time, c.id`;

    const picked = db
      .with('candidates', (qb) =>
        qb
          .selectFrom('sessions as s')
          .select([
            's.id',
            's.start_time',
            's.category_id',
            's.host_id',
            's.location',
          ])
          .where((eb) => feedCandidate(eb, userId)),
      )
      // The earliest ongoing `confirmed` session the caller hosts or joined.
      .with('happening_now', (qb) =>
        qb
          .selectFrom('sessions as c')
          .select(inOrder('happening_now', byStart))
          .where('c.status', '=', 'confirmed')
          .where(sql<boolean>`c.start_time <= now() and now() < c.end_time`)
          .where('c.id', 'in', (eb) =>
            eb
              .selectFrom('participations as mp')
              .select('mp.session_id')
              .where('mp.user_id', '=', userId)
              .where('mp.status', '=', 'joined'),
          )
          .orderBy('position')
          .limit(1),
      )
      // In the caller's interest categories.
      .with('recommended', (qb) =>
        qb
          .selectFrom('candidates as c')
          .select(inOrder('recommended', byStart))
          .where('c.category_id', 'in', (eb) =>
            eb
              .selectFrom('user_interests as ui')
              .select('ui.category_id')
              .where('ui.user_id', '=', userId),
          )
          .orderBy('position')
          .limit(SECTION_SIZE),
      )
      // Within 10 km of the origin, or anywhere without one, other than
      // what `recommended` shows, by `joined_count` descending.
      .with('popular_nearby', (qb) =>
        qb
          .selectFrom('candidates as c')
          .select(
            inOrder(
              'popular_nearby',
              sql`(
                select count(*) from participations p
                where p.session_id = c.id and p.status = 'joined'
              ) desc, ${byStart}`,
            ),
          )
          .where(
            sql<boolean>`(${origin} is null or extensions.st_dwithin(c.location, ${origin}, ${NEARBY_METRES}))`,
          )
          .where('c.id', 'not in', (eb) =>
            eb.selectFrom('recommended').select('id'),
          )
          .orderBy('position')
          .limit(SECTION_SIZE),
      )
      // A friend joined it. The host's participation is `joined`, so this
      // covers sessions a friend hosts.
      .with('friends', (qb) =>
        qb
          .selectFrom('candidates as c')
          .select(inOrder('friends', byStart))
          .where('c.id', 'in', (eb) =>
            eb
              .selectFrom('participations as fp')
              .select('fp.session_id')
              .where('fp.status', '=', 'joined')
              .where(sql<boolean>`fp.user_id in (${friendIdsOf(userId)})`),
          )
          .orderBy('position')
          .limit(SECTION_SIZE),
      )
      // Hosted by someone whose `finished` session the caller joined, other
      // than what `friends` shows. The caller's own sessions aren't
      // candidates, so hosting one doesn't count.
      .with('hosts_joined', (qb) =>
        qb
          .selectFrom('candidates as c')
          .select(inOrder('hosts_joined', byStart))
          .where('c.host_id', 'in', (eb) =>
            eb
              .selectFrom('sessions as fs')
              .innerJoin('participations as jp', 'jp.session_id', 'fs.id')
              .select('fs.host_id')
              .where('fs.status', '=', 'finished')
              .where('jp.user_id', '=', userId)
              .where('jp.status', '=', 'joined'),
          )
          .where('c.id', 'not in', (eb) =>
            eb.selectFrom('friends').select('id'),
          )
          .orderBy('position')
          .limit(SECTION_SIZE),
      )
      .selectFrom((eb) =>
        eb
          .selectFrom('happening_now')
          .selectAll()
          .unionAll(eb.selectFrom('recommended').selectAll())
          .unionAll(eb.selectFrom('popular_nearby').selectAll())
          .unionAll(eb.selectFrom('friends').selectAll())
          .unionAll(eb.selectFrom('hosts_joined').selectAll())
          .as('p'),
      )
      .select([
        'p.id',
        sql<
          Partial<Record<HomePart, number>>
        >`json_object_agg(p.part, p.position)`.as('positions'),
      ])
      .groupBy('p.id')
      .as('picked');

    const rows = await this.sessions
      .select(db, viewer)
      .innerJoin(picked, 'picked.id', 's.id')
      .select('picked.positions')
      .execute();
    const part = (key: HomePart) =>
      rows
        .filter((row) => row.positions[key] !== undefined)
        .sort((a, b) => a.positions[key]! - b.positions[key]!);
    return {
      happening_now: part('happening_now'),
      recommended: part('recommended'),
      popular_nearby: part('popular_nearby'),
      friends: part('friends'),
      hosts_joined: part('hosts_joined'),
    };
  }
}
