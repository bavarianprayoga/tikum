import type { UploadsService } from '../../uploads/uploads.service.js';
import { presentProfileSummary } from '../../users/http/profile-summary.presenter.js';
import type { ParticipantView } from '../data/participant.query.js';

/** [Participant](docs/backend/api/objects.md#participant). */
export function presentParticipant(
  participant: ParticipantView,
  uploads: UploadsService,
) {
  return {
    user: presentProfileSummary(participant.user, uploads),
    status: participant.status,
    joined_at: participant.joined_at && participant.joined_at.toISOString(),
    attended: participant.attended,
    is_host: participant.is_host,
    attendance: {
      attended_count: participant.attended_count,
      recorded_count: participant.recorded_count,
    },
    mutual_friends_count: participant.mutual_friends_count,
  };
}
