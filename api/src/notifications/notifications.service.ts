import { Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import { paginate } from '../common/pagination.js';
import type { Database, Executor } from '../database/executor.js';
import {
  NotificationQuery,
  type NotificationCursor,
  type NotificationFilter,
  type NotificationView,
} from './data/notification.query.js';
import { NotificationRepository } from './data/notification.repository.js';
import { NotificationNotFound, type Tab } from './domain/notification.js';
import {
  NotificationFactory,
  type Notice,
  type NoticeEvent,
} from './domain/notification-factory.js';

/**
 * Creates notifications in the caller's transaction
 * (docs/backend/notifications.md § How a notification is created), and
 * serves the feed (docs/backend/api/notifications.md, Fungsi 9).
 */
@Injectable()
export class NotificationsService {
  constructor(
    private readonly db: Kysely<Database>,
    private readonly notifications: NotificationRepository,
    private readonly query: NotificationQuery,
    private readonly factory: NotificationFactory,
  ) {}

  /**
   * One row per recipient in their language. The actor is never notified;
   * their name is read with the recipients' languages, for the templates
   * that name them.
   */
  async notify(
    db: Executor,
    notice: Notice,
    userIds: readonly string[],
  ): Promise<void> {
    const ids = userIds.filter((id) => id !== notice.actorId);
    if (ids.length === 0) return;
    const profiles = await this.notifications.recipients(
      db,
      notice.actorId === null ? ids : [...ids, notice.actorId],
    );
    const actor = profiles.find((p) => p.id === notice.actorId);
    const recipients = profiles.filter((p) => p !== actor);
    await this.notifications.insert(
      db,
      this.factory.build(notice, recipients, actor ? actor.name : null),
    );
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

  /** `GET /notifications`: one page of a tab, and the unread counts of every tab. */
  async list(
    userId: string,
    filter: NotificationFilter,
    page: { cursor: NotificationCursor | undefined; limit: number },
  ): Promise<{
    items: NotificationView[];
    nextCursor: string | null;
    unreadCounts: Record<Tab, number>;
  }> {
    const [rows, unreadCounts] = await Promise.all([
      this.query.list(this.db, userId, filter, page),
      this.query.unreadCounts(this.db, userId),
    ]);
    return {
      ...paginate(rows, page.limit, (row): NotificationCursor => [
        row.sent_at_key,
        row.id,
      ]),
      unreadCounts,
    };
  }

  /** `PATCH /notifications/{id}`: recipient only. */
  async markRead(
    userId: string,
    id: string,
    isRead: boolean,
  ): Promise<NotificationView> {
    if (!(await this.notifications.markRead(this.db, userId, id, isRead)))
      throw new NotificationNotFound();
    return (await this.query.find(this.db, userId, id))!;
  }

  /** `POST /notifications/read`: the tab, or every tab without one. */
  markAllRead(userId: string, tab: Tab | undefined): Promise<void> {
    return this.notifications.markAllRead(this.db, userId, tab);
  }
}
