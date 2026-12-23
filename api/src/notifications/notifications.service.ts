import { Injectable, OnApplicationBootstrap } from '@nestjs/common';
import { Kysely } from 'kysely';
import { paginate } from '../common/pagination.js';
import type { Database, Executor } from '../database/executor.js';
import type { NotificationDeliveryData } from '../jobs/job-scheduler.js';
import { JobsService } from '../jobs/jobs.service.js';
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
} from './domain/notification-factory.js';
import {
  notificationMessages,
  pushSettingsType,
  PushSender,
  sendOutcome,
  type PushMessage,
} from './domain/push.js';

/**
 * The recipients per `recipients` query and multi-row insert in `notify`,
 * well under Postgres's 65,535 bind parameters per statement.
 */
const NOTIFY_CHUNK = 500;

/**
 * Creates notifications in the caller's transaction
 * (docs/backend/notifications.md § How a notification is created), delivers
 * them by push (`notification-delivery`, docs/backend/jobs.md), sends the
 * chats' pushes, and serves the feed (docs/backend/api/notifications.md,
 * Fungsi 9).
 */
@Injectable()
export class NotificationsService implements OnApplicationBootstrap {
  constructor(
    private readonly db: Kysely<Database>,
    private readonly notifications: NotificationRepository,
    private readonly query: NotificationQuery,
    private readonly factory: NotificationFactory,
    private readonly sender: PushSender,
    private readonly jobs: JobsService,
  ) {}

  async onApplicationBootstrap(): Promise<void> {
    await this.jobs.work<NotificationDeliveryData>(
      'notification-delivery',
      (data) => this.deliver(data),
    );
  }

  /**
   * One row per recipient. The actor is never notified; their name is read
   * with the recipients, for the templates that name them. The recipients
   * are read and inserted in chunks of `NOTIFY_CHUNK`, so a fan-out of any
   * size stays within the statement limits.
   */
  async notify(
    db: Executor,
    notice: Notice,
    userIds: readonly string[],
  ): Promise<void> {
    const ids = userIds.filter((id) => id !== notice.actorId);
    for (let i = 0; i < ids.length; i += NOTIFY_CHUNK) {
      const chunk = ids.slice(i, i + NOTIFY_CHUNK);
      const profiles = await this.notifications.recipients(
        db,
        notice.actorId === null ? chunk : [...chunk, notice.actorId],
      );
      const actor = profiles.find((p) => p.id === notice.actorId);
      const recipients = profiles.filter((p) => p !== actor);
      await this.notifications.insert(
        db,
        this.factory.build(notice, recipients, actor ? actor.name : null),
      );
    }
  }

  /** A deleted account's new `name` in the notifications it caused (me.md § DELETE /me). */
  renameActor(db: Executor, userId: string, name: string): Promise<void> {
    return this.notifications.renameActor(db, userId, name);
  }

  /**
   * `notify` for one user, unless the actor's last notification of this type
   * to them is under 24 hours old. That one still works for the new event:
   * the feed reads `needs_action` and `refs` from the current rows.
   */
  async notifyOncePerDay(
    db: Executor,
    notice: Notice & { actorId: string },
    userId: string,
  ): Promise<void> {
    if (
      await this.notifications.sentWithinDay(
        db,
        notice.type,
        notice.actorId,
        userId,
      )
    )
      return;
    await this.notify(db, notice, [userId]);
  }

  /**
   * `terms_updated` to every live profile (notifications.md § Types), run
   * by `cli.ts notify-terms-updated`. One transaction, so a failed run
   * creates nothing and can be rerun. Returns how many users it notified.
   */
  notifyTermsUpdated(): Promise<number> {
    return this.db.transaction().execute(async (trx) => {
      const ids = await this.notifications.liveUserIds(trx);
      await this.notify(trx, { type: 'terms_updated', actorId: null }, ids);
      return ids.length;
    });
  }

  /**
   * `notification-delivery` (notifications.md § Delivery): push to the
   * recipient's devices, unless the notification is gone, its type isn't
   * pushed, the recipient's `push` toggle for its settings type is off, or
   * its actor and the recipient blocked each other either way.
   */
  async deliver(data: NotificationDeliveryData): Promise<void> {
    const notification = await this.notifications.findForDelivery(
      this.db,
      data.notification_id,
    );
    if (!notification) return;
    const settingsType = pushSettingsType(notification.type);
    if (settingsType === null) return;
    const tokens = await this.notifications.pushTokens(
      this.db,
      notification.userId,
      settingsType,
      notification.actorId,
    );
    await this.push(notificationMessages(notification, tokens));
  }

  /**
   * Sends the messages, deletes the tokens FCM no longer accepts, and then
   * throws on a transient FCM error, so pg-boss retries the job
   * (notifications.md § Delivery).
   */
  async push(messages: readonly PushMessage[]): Promise<void> {
    if (messages.length === 0) return;
    const { unregistered, transient } = sendOutcome(
      messages,
      await this.sender.sendEach(messages),
    );
    if (unregistered.length)
      await this.notifications.deleteTokens(this.db, unregistered);
    if (transient !== null) throw new Error(`FCM answered ${transient}`);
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
