import { Injectable } from '@nestjs/common';
import { sql, type Expression, type SqlBool } from 'kysely';
import type { Executor } from '../../database/executor.js';
import { escapeLike } from '../../database/like.js';
import type { SessionExpressions } from '../../read-models/session-summary.js';
import {
  SessionQuery,
  discoverable,
  viewerOrigin,
  type Viewer,
} from './session.query.js';

/** The filters of `GET /sessions` (sessions.md § GET /sessions); an omitted one doesn't filter. */
export interface SessionSearch {
  q?: string;
  categoryIds?: number[];
  districtCodes?: string[];
  /** `YYYY-MM-DD`, an `Asia/Jakarta` calendar date. */
  date?: string;
  /** `HH:mm` in `Asia/Jakarta`. */
  timeFrom?: string;
  /** `HH:mm` in `Asia/Jakarta`. */
  timeTo?: string;
  maxDistanceKm?: number;
  feeMin?: number;
  feeMax?: number;
  /** `true`: `available_slots > 0`. */
  hasSlots: boolean;
  sort: 'start_time' | 'distance';
}

/** `s.start_time` / `s.end_time` as `Asia/Jakarta` wall-clock time (conventions.md § Time). */
const localStart = sql`(s.start_time at time zone 'Asia/Jakarta')`;
const localEnd = sql`(s.end_time at time zone 'Asia/Jakarta')`;

/**
 * The ends of the `fee_per_person` range (objects.md § Session):
 * `split_total` shares are rounded up.
 */
const feeLow = sql`case s.fee_type
  when 'free' then 0
  when 'per_person' then s.fee_amount
  else ceil(s.fee_amount::numeric / s.max_participants)
end`;
const feeHigh = sql`case s.fee_type
  when 'free' then 0
  when 'per_person' then s.fee_amount
  else ceil(s.fee_amount::numeric / s.min_participants)
end`;

/**
 * `GET /sessions` (sessions.md § GET /sessions): the discoverable sessions
 * that match every filter, as [Session](docs/backend/api/objects.md#session)
 * rows of `SessionQuery`, and how many match in all.
 */
@Injectable()
export class SessionSearchQuery {
  constructor(private readonly sessions: SessionQuery) {}

  async search(
    db: Executor,
    viewer: Viewer,
    filters: SessionSearch,
    page: { offset: number; limit: number },
  ) {
    const origin = viewerOrigin(viewer);
    const where = (eb: SessionExpressions) => {
      const conditions: Expression<SqlBool>[] = [
        discoverable(eb, viewer.userId),
      ];
      if (filters.q !== undefined) {
        const pattern = `%${escapeLike(filters.q)}%`;
        conditions.push(
          eb.or([
            eb('s.name', 'ilike', pattern),
            eb('s.custom_category', 'ilike', pattern),
            eb('s.place_name', 'ilike', pattern),
            eb.exists(
              eb
                .selectFrom('categories as c')
                .select(sql`1`.as('one'))
                .whereRef('c.id', '=', 's.category_id')
                .where('c.name', 'ilike', pattern),
            ),
            // A value read from each session's own area: as an `exists`,
            // Postgres matches the text against every area first.
            eb
              .selectFrom('areas as a')
              .select((ab) =>
                ab
                  .or([
                    ab('a.name', 'ilike', pattern),
                    ab('a.district', 'ilike', pattern),
                  ])
                  .as('matches'),
              )
              .whereRef('a.id', '=', 's.area_id')
              .$castTo<boolean>(),
          ]),
        );
      }
      if (filters.categoryIds)
        conditions.push(eb('s.category_id', 'in', filters.categoryIds));
      if (filters.districtCodes)
        conditions.push(
          eb(
            's.area_id',
            'in',
            eb
              .selectFrom('areas as a')
              .select('a.id')
              .where('a.district_code', 'in', filters.districtCodes),
          ),
        );
      // A range on `start_time`, so the (status, start_time) index applies.
      if (filters.date !== undefined)
        conditions.push(
          sql<boolean>`s.start_time >= (${filters.date}::date::timestamp at time zone 'Asia/Jakarta')
            and s.start_time < ((${filters.date}::date + 1)::timestamp at time zone 'Asia/Jakarta')`,
        );
      if (filters.timeFrom !== undefined)
        conditions.push(
          sql<boolean>`${localStart}::time >= ${filters.timeFrom}::time`,
        );
      // Ends on its start date, so one past midnight matches only without it.
      if (filters.timeTo !== undefined)
        conditions.push(
          sql<boolean>`${localEnd}::date = ${localStart}::date
            and ${localEnd}::time <= ${filters.timeTo}::time`,
        );
      if (filters.maxDistanceKm !== undefined)
        conditions.push(
          sql<boolean>`extensions.st_dwithin(s.location, ${origin}, ${filters.maxDistanceKm * 1000})`,
        );
      if (filters.feeMin !== undefined)
        conditions.push(sql<boolean>`${feeHigh} >= ${filters.feeMin}`);
      if (filters.feeMax !== undefined)
        conditions.push(sql<boolean>`${feeLow} <= ${filters.feeMax}`);
      if (filters.hasSlots)
        conditions.push(
          sql<boolean>`s.max_participants - s.reserved_slots > (
            select count(*) from participations p
            where p.session_id = s.id and p.status = 'joined'
          )`,
        );
      return eb.and(conditions);
    };

    const matches = db.selectFrom('sessions as s').where(where);
    const order =
      filters.sort === 'distance'
        ? sql`extensions.st_distance(s.location, ${origin}), s.start_time, s.id`
        : sql`s.start_time, s.id`;
    // Only the page is read in full, not the matches before it.
    const rows = await this.sessions
      .select(db, viewer)
      .innerJoin(
        matches
          .select([
            's.id',
            sql<number>`row_number() over (order by ${order})`.as('position'),
            sql<number>`(count(*) over ())::int`.as('total'),
          ])
          .orderBy('position')
          .offset(page.offset)
          .limit(page.limit)
          .as('page'),
        'page.id',
        's.id',
      )
      .select('page.total')
      .orderBy('page.position')
      .execute();
    if (rows.length > 0 || page.offset === 0)
      return { items: rows, total: rows[0]?.total ?? 0 };
    // Past the last match, no row carries the total.
    const { total } = await matches
      .select(sql<number>`count(*)::int`.as('total'))
      .executeTakeFirstOrThrow();
    return { items: rows, total };
  }
}
