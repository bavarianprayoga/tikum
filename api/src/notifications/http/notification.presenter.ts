import { z } from 'zod';
import { timestampSchema } from '../../common/time.js';
import {
  presentSessionSummary,
  sessionSummarySchema,
} from '../../sessions/http/session.presenter.js';
import type { UploadsService } from '../../uploads/uploads.service.js';
import {
  presentProfileSummary,
  profileSummarySchema,
} from '../../users/http/profile-summary.presenter.js';
import type { NotificationView } from '../data/notification.query.js';
import { tabOf } from '../domain/notification.js';

/** [Notification](docs/backend/api/objects.md#notification). */
export const notificationSchema = z
  .strictObject({
    id: z.uuid(),
    type: z.string(),
    tab: z.enum(['sessions', 'friends', 'system']),
    content: z.string(),
    is_read: z.boolean(),
    sent_at: timestampSchema,
    session: sessionSummarySchema.nullable(),
    actor: profileSummarySchema.nullable(),
    needs_action: z.boolean(),
    // Only the keys that apply, `{}` otherwise.
    refs: z.strictObject({
      requester_id: z.uuid().optional(),
      invitation_id: z.uuid().optional(),
      friendship_id: z.uuid().optional(),
    }),
  })
  .meta({ id: 'Notification' });

/** [Notification](docs/backend/api/objects.md#notification). */
export function presentNotification(
  notification: NotificationView,
  uploads: UploadsService,
): z.infer<typeof notificationSchema> {
  return {
    id: notification.id,
    type: notification.type,
    tab: tabOf(notification.type),
    content: notification.content,
    is_read: notification.is_read,
    sent_at: notification.sent_at.toISOString(),
    session:
      notification.session &&
      presentSessionSummary(notification.session, uploads),
    actor:
      notification.actor && presentProfileSummary(notification.actor, uploads),
    needs_action: notification.needs_action,
    refs: notification.refs,
  };
}
