import { z } from 'zod';
import { lat, lng } from '../../reference/http/reference.schemas.js';

// docs/backend/api/sessions.md § GET /home. Strict, like every request
// schema (conventions.md § Requests).

/** `GET /home`: the optional current location, sent together. */
export const homeQuerySchema = z
  .strictObject({ lat: lat.optional(), lng: lng.optional() })
  .refine((query) => (query.lat === undefined) === (query.lng === undefined), {
    path: ['lng'],
    message: 'lat and lng must be sent together',
  });

export type GetHomeQuery = z.infer<typeof homeQuerySchema>;
