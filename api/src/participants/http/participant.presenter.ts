import { z } from 'zod';
import { timestampSchema } from '../../common/time.js';
import type { UploadsService } from '../../uploads/uploads.service.js';
import {
  presentProfileSummary,
  profileSummarySchema,
} from '../../users/http/profile-summary.presenter.js';
import type { ParticipantView } from '../data/participant.query.js';
import type { ParticipationStatus } from '../domain/participation.js';

/** [Participant](docs/backend/api/objects.md#participant). */
export const participantSchema = z
  .strictObject({
    user: profileSummarySchema,
    status: z.enum(['pending', 'joined', 'left', 'rejected', 'expired']),
    joined_at: timestampSchema.nullable(),
    attended: z.boolean().nullable(),
    is_host: z.boolean(),
    attendance: z.strictObject({
      attended_count: z.int(),
      recorded_count: z.int(),
    }),
    mutual_friends_count: z.int(),
  })
  .meta({ id: 'Participant' });

/** [Participant](docs/backend/api/objects.md#participant). */
export function presentParticipant(
  participant: ParticipantView,
  uploads: UploadsService,
): z.infer<typeof participantSchema> {
  return {
    user: presentProfileSummary(participant.user, uploads),
    status: participant.status as ParticipationStatus,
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
