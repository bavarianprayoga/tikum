import { z } from 'zod';
import { districtSchema } from '../../reference/http/area.presenter.js';
import { lat, lng } from '../../reference/http/reference.schemas.js';
import { sessionSchema } from '../../sessions/http/session.presenter.js';

// docs/backend/api/sessions.md § GET /home. Strict, like every request
// schema (conventions.md § Requests).

/** `GET /home`: the optional current location, sent together. */
export const homeQuerySchema = z
  .strictObject({ lat: lat.optional(), lng: lng.optional() })
  .refine((query) => (query.lat === undefined) === (query.lng === undefined), {
    path: ['lng'],
    message: 'lat and lng must be sent together',
  });

/** `GET /home`. */
export const homeResponseSchema = z.strictObject({
  happening_now: sessionSchema.nullable(),
  near_district: districtSchema.nullable(),
  sections: z.array(
    z.strictObject({
      key: z.enum(['recommended', 'popular_nearby', 'friends', 'hosts_joined']),
      items: z.array(sessionSchema),
    }),
  ),
});

export type GetHomeQuery = z.infer<typeof homeQuerySchema>;
