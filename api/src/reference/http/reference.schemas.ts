import { z } from 'zod';
import { uuidSchema } from '../../common/validation.js';
import {
  areaSchema,
  districtSchema,
  nearbyAreaSchema,
} from './area.presenter.js';
import { categorySchema } from './category.presenter.js';

// docs/backend/api/reference-data.md. Query values arrive as strings: a
// coordinate must be a non-empty number, so `lat=` fails instead of
// becoming 0 (z.coerce.number() alone turns '' into 0).

const coordinate = (min: number, max: number) =>
  z.string().trim().min(1).pipe(z.coerce.number<string>().min(min).max(max));
export const lat = coordinate(-90, 90);
export const lng = coordinate(-180, 180);

export const listDistrictsQuerySchema = z.strictObject({
  q: z.string().trim().min(1).optional(),
});

export const nearbyAreasQuerySchema = z.strictObject({
  lat,
  lng,
  limit: z
    .string()
    .trim()
    .min(1)
    .pipe(z.coerce.number<string>().int().min(1).max(6))
    .default(6),
});

export const autocompleteQuerySchema = z
  .strictObject({
    q: z.string().trim().min(3),
    session_token: uuidSchema,
    lat: lat.optional(),
    lng: lng.optional(),
  })
  .refine((query) => (query.lat === undefined) === (query.lng === undefined), {
    path: ['lng'],
    message: 'lat and lng must be sent together',
  });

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

export const reverseGeocodeQuerySchema = z.strictObject({ lat, lng });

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
  items: z.array(nearbyAreaSchema),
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
  attribution: z.literal('powered_by_google'),
});

/** `GET /places/{place_id}`. */
export const placeResponseSchema = z.strictObject({
  place_id: z.string(),
  name: z.string(),
  address: z.string(),
  location: z.strictObject({ lat: z.number(), lng: z.number() }),
  google_maps_uri: z.string(),
  area: areaSchema.nullable(),
  nearby_areas: z.array(nearbyAreaSchema),
});

/** `GET /places/reverse-geocode`. */
export const reverseGeocodeResponseSchema = z.strictObject({
  address: z.string().nullable(),
  area: areaSchema.nullable(),
  nearby_areas: z.array(nearbyAreaSchema),
});

export type ListDistrictsQuery = z.infer<typeof listDistrictsQuerySchema>;
export type NearbyAreasQuery = z.infer<typeof nearbyAreasQuerySchema>;
export type AutocompleteQuery = z.infer<typeof autocompleteQuerySchema>;
export type PlaceQuery = z.infer<typeof placeQuerySchema>;
export type ReverseGeocodeQuery = z.infer<typeof reverseGeocodeQuerySchema>;
