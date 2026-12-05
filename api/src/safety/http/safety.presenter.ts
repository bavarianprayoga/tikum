import { z } from 'zod';
import { timestampSchema } from '../../common/time.js';
import type { UploadsService } from '../../uploads/uploads.service.js';
import {
  presentProfileSummary,
  profileSummarySchema,
} from '../../users/http/profile-summary.presenter.js';
import type { BlockView } from '../data/block.query.js';
import type { ReportView } from '../data/report.repository.js';

/** A block (social.md § GET /blocks): the blocked user and when. */
export const blockSchema = z.strictObject({
  user: profileSummarySchema,
  created_at: timestampSchema,
});

/** social.md § POST /reports. */
export const reportSchema = z.strictObject({
  id: z.uuid(),
  status: z.literal('pending'),
  created_at: timestampSchema,
});

/** A block (social.md § GET /blocks): the blocked user and when. */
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
        is_friend: block.is_friend,
      },
      uploads,
    ),
    created_at: block.created_at.toISOString(),
  };
}

/** social.md § POST /reports. */
export function presentReport(
  report: ReportView,
): z.infer<typeof reportSchema> {
  return {
    id: report.id,
    // A new report, or the reporter's pending one of the same target.
    status: report.status as 'pending',
    created_at: report.created_at.toISOString(),
  };
}
