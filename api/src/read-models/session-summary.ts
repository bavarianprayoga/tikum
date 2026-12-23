import type { ExpressionBuilder } from 'kysely';
import { jsonObjectFrom } from 'kysely/helpers/postgres';
import { z } from 'zod';
import { iso, timestampSchema } from '../common/time.js';
import type { Database } from '../database/executor.js';
import type { AreaRow } from '../reference/data/area.repository.js';
import type { CategoryRow } from '../reference/data/category.repository.js';
import { areaSchema, presentArea } from '../reference/http/area.presenter.js';
import {
  categorySchema,
  presentCategory,
} from '../reference/http/category.presenter.js';
import type { UploadsService } from '../uploads/uploads.service.js';

/** The `category` and `area` objects of `sessions as s`. */
export function categoryAndArea(
  eb: ExpressionBuilder<Database & { s: Database['sessions'] }, 's'>,
) {
  return [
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
    ...categoryAndArea(eb),
  ] as const;
}

/** [SessionSummary](docs/backend/api/objects.md#sessionsummary). */
export const sessionSummarySchema = z
  .strictObject({
    id: z.uuid(),
    name: z.string().nullable(),
    status: z.enum([
      'draft',
      'open',
      'confirmed',
      'cancelled',
      'rescheduled',
      'finished',
    ]),
    category: categorySchema.nullable(),
    custom_category: z.string().nullable(),
    start_time: timestampSchema.nullable(),
    end_time: timestampSchema.nullable(),
    place_name: z.string().nullable(),
    area: areaSchema.nullable(),
    cover_photo_url: z.string().nullable(),
  })
  .meta({ id: 'SessionSummary' });

export interface SessionSummaryRow {
  id: string;
  name: string | null;
  status: string;
  category: CategoryRow | null;
  custom_category: string | null;
  start_time: Date | string | null;
  end_time: Date | string | null;
  place_name: string | null;
  area: AreaRow | null;
  cover_photo_path: string | null;
}

/** [SessionSummary](docs/backend/api/objects.md#sessionsummary): a session embedded in notifications, chats and profiles. */
export function presentSessionSummary(
  session: SessionSummaryRow,
  uploads: UploadsService,
): z.infer<typeof sessionSummarySchema> {
  return {
    id: session.id,
    name: session.name,
    status: session.status as z.infer<typeof sessionSummarySchema>['status'],
    category: session.category && presentCategory(session.category),
    custom_category: session.custom_category,
    start_time: iso(session.start_time),
    end_time: iso(session.end_time),
    place_name: session.place_name,
    area: session.area && presentArea(session.area),
    cover_photo_url: session.cover_photo_path
      ? uploads.coverUrl(session.cover_photo_path)
      : null,
  };
}
