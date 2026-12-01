import { presentSessionSummary } from '../../sessions/http/session.presenter.js';
import type { UploadsService } from '../../uploads/uploads.service.js';
import { presentProfileSummary } from '../../users/http/profile-summary.presenter.js';
import type { NotificationView } from '../data/notification.query.js';
import { tabOf } from '../domain/notification.js';

/** [Notification](docs/backend/api/objects.md#notification). */
export function presentNotification(
  notification: NotificationView,
  uploads: UploadsService,
) {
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
