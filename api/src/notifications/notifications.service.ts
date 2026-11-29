import { Injectable } from '@nestjs/common';
import type { Executor } from '../database/executor.js';
import { NotificationRepository } from './data/notification.repository.js';
import {
  NotificationFactory,
  type Notice,
  type NoticeEvent,
} from './domain/notification-factory.js';

/**
 * Creates notifications in the caller's transaction
 * (docs/backend/notifications.md § How a notification is created).
 */
@Injectable()
export class NotificationsService {
  constructor(
    private readonly notifications: NotificationRepository,
    private readonly factory: NotificationFactory,
  ) {}

  /** One row per recipient in their language. The actor is never notified. */
  async notify(
    db: Executor,
    notice: Notice,
    userIds: readonly string[],
  ): Promise<void> {
    const ids = userIds.filter((id) => id !== notice.actorId);
    if (ids.length === 0) return;
    const recipients = await this.notifications.recipients(db, ids);
    await this.notifications.insert(db, this.factory.build(notice, recipients));
  }

  /** Whether a notification of `type` about the session was created at or after `since`. */
  sentSince(
    db: Executor,
    sessionId: string,
    type: NoticeEvent['type'],
    since: Date,
  ): Promise<boolean> {
    return this.notifications.existsSince(db, sessionId, type, since);
  }
}
