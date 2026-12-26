import { z } from 'zod';
import { queryNumber, uuidSchema } from '../../common/validation.js';
import { areaSchema, districtSchema } from './area.presenter.js';
import { categorySchema } from './category.presenter.js';

// docs/backend/api/reference-data.md.

const lat = queryNumber(z.number().min(-90).max(90));
const lng = queryNumber(z.number().min(-180).max(180));

/** The optional current location in a query: `lat` and `lng`, sent together. */
export const origin = { lat: lat.optional(), lng: lng.optional() };
type Origin = { lat?: number | undefined; lng?: number | undefined };
export const bothOrNeither = (query: Origin) =>
  (query.lat === undefined) === (query.lng === undefined);
export const bothOrNeitherError = {
  path: ['lng'],
  message: 'lat and lng must be sent together',
};
export const originQuerySchema = z
  .strictObject(origin)
  .refine(bothOrNeither, bothOrNeitherError);
export type OriginQuery = z.infer<typeof originQuerySchema>;
/** The location of a query with `origin`, `null` without one. */
export const originOf = ({ lat, lng }: Origin) =>
  lat !== undefined && lng !== undefined ? { lat, lng } : null;

/** The required location of `GET /areas/nearby` and `GET /places/reverse-geocode`. */
export const locationQuerySchema = z.strictObject({ lat, lng });

export const autocompleteQuerySchema = z
  .strictObject({
    q: z.string().trim().min(3),
    session_token: uuidSchema,
    ...origin,
  })
  .refine(bothOrNeither, bothOrNeitherError);

/**
 * Google place ids are URL-safe text. Restricting them to these characters
 * keeps `.`, `/` and `?` out of the Place Details URL path.
 */
export const placeIdParamSchema = z
  .string()
  .regex(/^[A-Za-z0-9_-]{1,512}$/, 'place_id is not a Google place id');

export const placeQuerySchema = z.strictObject({
  session_token: uuidSchema.optional(),
});

/** `GET /categories`. */
export const listCategoriesResponseSchema = z.strictObject({
  items: z.array(categorySchema),
});

/** `GET /areas/districts`. */
export const listDistrictsResponseSchema = z.strictObject({
  items: z.array(districtSchema),
});

/** `GET /areas/nearby`. */
export const nearbyAreasResponseSchema = z.strictObject({
  items: z.array(areaSchema),
});

/** `GET /places/autocomplete`. */
export const autocompleteResponseSchema = z.strictObject({
  items: z.array(
    z.strictObject({
      place_id: z.string(),
      primary_text: z.string(),
      secondary_text: z.string(),
    }),
  ),
});

/** `GET /places/{place_id}`. */
export const placeResponseSchema = z.strictObject({
  place_id: z.string(),
  name: z.string(),
  address: z.string(),
  location: z.strictObject({ lat: z.number(), lng: z.number() }),
  area: areaSchema.nullable(),
  nearby_areas: z.array(areaSchema),
});

/** `GET /places/reverse-geocode`. */
export const reverseGeocodeResponseSchema = z.strictObject({
  address: z.string().nullable(),
  area: areaSchema.nullable(),
  nearby_areas: z.array(areaSchema),
});

export type LocationQuery = z.infer<typeof locationQuerySchema>;
export type AutocompleteQuery = z.infer<typeof autocompleteQuerySchema>;
export type PlaceQuery = z.infer<typeof placeQuerySchema>;
