import { z } from 'zod';
import {
  nameSchema,
  uuidSchema,
  uuidV4Schema,
} from '../../common/validation.js';
import {
  cursorPageSchema,
  cursorSchema,
  cursorTimeSchema,
  limitSchema,
} from '../../common/pagination.js';
import {
  lat,
  lng,
  placeIdParamSchema,
} from '../../reference/http/reference.schemas.js';
import { RESERVED_CANCEL_REASONS } from '../domain/session.js';
import { sessionSchema } from './session.presenter.js';

// docs/backend/api/sessions.md. These schemas check the per-field formats
// (types, lengths, enum values). Required fields, cross-field and clock rules
// depend on the status and, for PATCH, on the stored session, so the domain
// checks them (`Session`). Strings are trimmed before validation
// (conventions.md § Requests). Integers stored in `integer` columns are
// int32, so a larger value fails here instead of in the insert.

const text = (max: number) => z.string().trim().min(1).max(max);
/** An RFC 3339 instant with any offset, normalised to UTC (conventions.md § Time). */
const instant = z.iso
  .datetime({ offset: true })
  .transform((value) => new Date(value));
const participants = z.int().min(2).max(100);

/** Fields of `POST /sessions` other than `id` and `status`; every nullable column may be sent as `null`. */
const sessionFields = {
  name: nameSchema(80).nullable().optional(),
  description: text(2000).nullable().optional(),
  category_id: z.int32().positive().nullable().optional(),
  custom_category: text(30).nullable().optional(),
  start_time: instant.nullable().optional(),
  end_time: instant.nullable().optional(),
  confirmation_deadline: instant.nullable().optional(),
  place_id: placeIdParamSchema.nullable().optional(),
  place_name: text(200).nullable().optional(),
  address: text(500).nullable().optional(),
  location: z
    .strictObject({
      lat: z.number().min(-90).max(90),
      lng: z.number().min(-180).max(180),
    })
    .nullable()
    .optional(),
  location_note: text(200).nullable().optional(),
  area_id: z.int32().positive().nullable().optional(),
  fee_type: z.enum(['free', 'per_person', 'split_total']).nullable().optional(),
  // Not nullable: the columns have defaults (0, 0, false) and no "empty" state.
  fee_amount: z.int32().min(0).optional(),
  min_participants: participants.nullable().optional(),
  max_participants: participants.nullable().optional(),
  reserved_slots: z.int().min(0).max(99).optional(),
  privacy: z.enum(['open', 'request', 'friend_only']).nullable().optional(),
  auto_cancel: z.boolean().optional(),
};

const coverPhotoPath = z.string().trim().min(1).nullable().optional();

/** `POST /sessions`. A cover is uploaded before it, for the session's `id`. */
export const createSessionSchema = z.strictObject({
  id: uuidV4Schema.optional(),
  status: z.enum(['open', 'draft']),
  ...sessionFields,
  cover_photo_path: coverPhotoPath,
});

/** `PATCH /sessions/{id}`: partial; `"status": "open"` publishes a draft. */
export const updateSessionSchema = z.strictObject({
  status: z.literal('open').optional(),
  ...sessionFields,
  cover_photo_path: coverPhotoPath,
});

/**
 * `POST /sessions/{id}/reschedule`: any field of `POST /sessions` except
 * `id` and `status`; omitted fields are copied from the old session.
 */
export const rescheduleSessionSchema = z.strictObject(sessionFields);

export const cancelSessionSchema = z.strictObject({
  reason: text(300).refine(
    (reason) => !RESERVED_CANCEL_REASONS.includes(reason),
    {
      error: 'This reason is reserved, describe it in your own words',
    },
  ),
});

export const sessionIdParamSchema = uuidSchema;

const origin = {
  lat: lat.optional(),
  lng: lng.optional(),
};
const bothOrNeither = (query: { lat?: number; lng?: number }) =>
  (query.lat === undefined) === (query.lng === undefined);
const bothOrNeitherError = {
  path: ['lng'],
  message: 'lat and lng must be sent together',
};

/** `GET /sessions/{id}`: the optional current location, for `distance_km`. */
export const getSessionQuerySchema = z
  .strictObject(origin)
  .refine(bothOrNeither, bothOrNeitherError);

/** `GET /me/sessions` (me.md). */
export const mySessionsQuerySchema = z
  .strictObject({
    scope: z.enum(['upcoming', 'past', 'drafts']).default('upcoming'),
    cursor: cursorSchema(z.tuple([cursorTimeSchema, uuidSchema])).optional(),
    limit: limitSchema,
    ...origin,
  })
  .refine(bothOrNeither, bothOrNeitherError);

/** A whole number in a query string, at least `min`; int32, as the `integer` columns it's compared with. */
const integerParam = (min: number) =>
  z
    .string()
    .trim()
    .min(1)
    .pipe(z.coerce.number<string>().pipe(z.int32().min(min)));
/** A repeatable query parameter (`?category_id=1&category_id=3`), read as a list either way. */
const repeatable = <T extends z.ZodType<unknown, string>>(item: T) =>
  z.union([z.array(item).min(1), item.transform((value) => [value])]);
/** `HH:mm`, a time of day in `Asia/Jakarta` (conventions.md § Time). */
const timeOfDay = z
  .string()
  .regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'must be a time as HH:mm');

/** `GET /sessions`: search and filters. */
export const searchSessionsQuerySchema = z
  .strictObject({
    q: z.string().trim().min(1).max(100).optional(),
    category_id: repeatable(integerParam(1)).optional(),
    date: z.iso.date().optional(),
    time_from: timeOfDay.optional(),
    time_to: timeOfDay.optional(),
    max_distance_km: z
      .string()
      .trim()
      .min(1)
      .pipe(z.coerce.number<string>().positive())
      .optional(),
    district_code: repeatable(z.string().trim().min(1)).optional(),
    fee_min: integerParam(0).optional(),
    fee_max: integerParam(0).optional(),
    has_slots: z
      .enum(['true', 'false'])
      .transform((value) => value === 'true')
      .optional(),
    sort: z.enum(['start_time', 'distance']).default('start_time'),
    offset: integerParam(0).default(0),
    limit: limitSchema,
    ...origin,
  })
  .refine(bothOrNeither, bothOrNeitherError)
  // `HH:mm` strings order like the times they name.
  .refine(
    (query) =>
      query.time_from === undefined ||
      query.time_to === undefined ||
      query.time_from <= query.time_to,
    { path: ['time_to'], message: 'time_to must not be before time_from' },
  )
  .refine(
    (query) =>
      query.fee_min === undefined ||
      query.fee_max === undefined ||
      query.fee_min <= query.fee_max,
    { path: ['fee_max'], message: 'fee_max must not be below fee_min' },
  );

/** `GET /sessions`: offset pagination with the total count. */
export const searchSessionsResponseSchema = z.strictObject({
  items: z.array(sessionSchema),
  total: z.int(),
});

/** `GET /me/sessions`. */
export const mySessionsResponseSchema = cursorPageSchema(sessionSchema);

export type CreateSessionBody = z.infer<typeof createSessionSchema>;
export type UpdateSessionBody = z.infer<typeof updateSessionSchema>;
export type RescheduleSessionBody = z.infer<typeof rescheduleSessionSchema>;
export type CancelSessionBody = z.infer<typeof cancelSessionSchema>;
export type GetSessionQuery = z.infer<typeof getSessionQuerySchema>;
export type MySessionsQuery = z.infer<typeof mySessionsQuerySchema>;
export type SearchSessionsQuery = z.infer<typeof searchSessionsQuerySchema>;
