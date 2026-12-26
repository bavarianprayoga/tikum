import { z } from 'zod';
import { iso, timestampSchema } from '../../common/time.js';
import type { UploadsService } from '../../uploads/uploads.service.js';
import {
  presentProfileSummary,
  profileSummarySchema,
} from '../../read-models/profile-summary.js';
import type { BlockView } from '../data/block.query.js';

/** A block (social.md § GET /blocks): the blocked user and when. */
export const blockSchema = z.strictObject({
  user: profileSummarySchema,
  created_at: timestampSchema,
});

export function presentBlock(
  block: BlockView,
  uploads: UploadsService,
): z.infer<typeof blockSchema> {
  return {
    user: presentProfileSummary(
      {
        id: block.user_id,
        username: block.username,
        name: block.name,
        photo_path: block.photo_path,
        relationship: 'blocked',
      },
      uploads,
    ),
    created_at: iso(block.created_at),
  };
}
