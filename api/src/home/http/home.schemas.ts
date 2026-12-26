import { z } from 'zod';
import { districtSchema } from '../../reference/http/area.presenter.js';
import { sessionSchema } from '../../sessions/http/session.presenter.js';

// docs/backend/api/sessions.md § GET /home.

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
