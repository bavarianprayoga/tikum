import type { UploadsService } from '../../uploads/uploads.service.js';
import { presentProfileSummary } from '../../users/http/profile-summary.presenter.js';
import type { BlockView } from '../data/block.query.js';
import type { ReportView } from '../data/report.repository.js';

/** A block (social.md § GET /blocks): the blocked user and when. */
export function presentBlock(block: BlockView, uploads: UploadsService) {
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
    created_at: block.created_at,
  };
}

/** social.md § POST /reports. */
export function presentReport(report: ReportView) {
  return {
    id: report.id,
    status: report.status,
    created_at: report.created_at,
  };
}
