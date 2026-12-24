import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import { jsonObjectFrom } from 'kysely/helpers/postgres';
import type { Executor } from '../../database/executor.js';
import {
  SessionQuery,
  discoverable,
  viewerOrigin,
  type SessionExpressions,
  type Viewer,
} from '../../sessions/data/session.query.js';
import { friendIdsOf } from '../../read-models/visibility.js';

/** Items per section (sessions.md § GET /home). */
const SECTION_SIZE = 10;
/** The radius of `popular_nearby`. */
const NEARBY_METRES = 10_000;

/** Feed candidates: discoverable sessions the caller hasn't joined or asked to join. */
function feedCandidate(eb: SessionExpressions, userId: string) {
  return eb.and([
    discoverable(eb, userId),
    eb.not(
      eb.exists(
        eb
          .selectFrom('participations as mp')
          .select(sql`1`.as('one'))
          .whereRef('mp.session_id', '=', 's.id')
          .where('mp.user_id', '=', userId)
          .where('mp.status', 'in', ['joined', 'pending']),
      ),
    ),
  ]);
}

/**
 * The parts of `GET /home` (sessions.md § GET /home), each one statement
 * over the `SessionQuery` read model. Ties in every order fall back to `id`.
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

  /** The earliest ongoing `confirmed` session the caller hosts or joined. */
  async happeningNow(db: Executor, viewer: Viewer) {
    const [row] = await this.sessions.list(db, viewer, (query) =>
      query
        .where('s.status', '=', 'confirmed')
        .where(sql<boolean>`s.start_time <= now() and now() < s.end_time`)
        .where((eb) =>
          eb.or([
            eb('s.host_id', '=', viewer.userId),
            eb.exists(
              eb
                .selectFrom('participations as mp')
                .select(sql`1`.as('one'))
                .whereRef('mp.session_id', '=', 's.id')
                .where('mp.user_id', '=', viewer.userId)
                .where('mp.status', '=', 'joined'),
            ),
          ]),
        )
        .orderBy('s.start_time')
        .orderBy('s.id')
        .limit(1),
    );
    return row ?? null;
  }

  /** Candidates in the caller's interest categories, by `start_time`. */
  recommended(db: Executor, viewer: Viewer) {
    return this.sessions.list(db, viewer, (query) =>
      query
        .where((eb) =>
          eb.and([
            feedCandidate(eb, viewer.userId),
            eb(
              's.category_id',
              'in',
              eb
                .selectFrom('user_interests as ui')
                .select('ui.category_id')
                .where('ui.user_id', '=', viewer.userId),
            ),
          ]),
        )
        .orderBy('s.start_time')
        .orderBy('s.id')
        .limit(SECTION_SIZE),
    );
  }

  /**
   * Candidates within 10 km of the origin, or anywhere without one, other
   * than `excludeIds` (the `recommended` section), by `joined_count` descending.
   */
  popularNearby(
    db: Executor,
    viewer: Viewer,
    excludeIds: readonly string[] = [],
  ) {
    const origin = viewerOrigin(viewer);
    return this.sessions.list(db, viewer, (query) => {
      let section = query.where((eb) =>
        eb.and([
          feedCandidate(eb, viewer.userId),
          sql<boolean>`(${origin} is null or extensions.st_dwithin(s.location, ${origin}, ${NEARBY_METRES}))`,
        ]),
      );
      if (excludeIds.length)
        section = section.where('s.id', 'not in', excludeIds);
      return section
        .orderBy('joined_count', 'desc')
        .orderBy('s.start_time')
        .orderBy('s.id')
        .limit(SECTION_SIZE);
    });
  }

  /**
   * Candidates a friend joined, by `start_time`. The host's participation is
   * `joined`, so this covers sessions a friend hosts.
   */
  friends(db: Executor, viewer: Viewer) {
    return this.sessions.list(db, viewer, (query) =>
      query
        .where((eb) =>
          eb.and([
            feedCandidate(eb, viewer.userId),
            eb(
              's.id',
              'in',
              eb
                .selectFrom('participations as fp')
                .select('fp.session_id')
                .where('fp.status', '=', 'joined')
                .where(
                  sql<boolean>`fp.user_id in (${friendIdsOf(viewer.userId)})`,
                ),
            ),
          ]),
        )
        .orderBy('s.start_time')
        .orderBy('s.id')
        .limit(SECTION_SIZE),
    );
  }

  /**
   * Candidates hosted by someone whose `finished` session the caller joined,
   * other than `friendIds` (the `friends` section), by `start_time`. The
   * caller's own sessions aren't candidates, so hosting one doesn't count.
   */
  hostsJoined(db: Executor, viewer: Viewer, friendIds: readonly string[]) {
    return this.sessions.list(db, viewer, (query) => {
      let section = query.where((eb) =>
        eb.and([
          feedCandidate(eb, viewer.userId),
          eb(
            's.host_id',
            'in',
            eb
              .selectFrom('sessions as fs')
              .innerJoin('participations as jp', 'jp.session_id', 'fs.id')
              .select('fs.host_id')
              .where('fs.status', '=', 'finished')
              .where('jp.user_id', '=', viewer.userId)
              .where('jp.status', '=', 'joined'),
          ),
        ]),
      );
      if (friendIds.length)
        section = section.where('s.id', 'not in', friendIds);
      return section
        .orderBy('s.start_time')
        .orderBy('s.id')
        .limit(SECTION_SIZE);
    });
  }
}
