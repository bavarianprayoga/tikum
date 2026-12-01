import { Injectable } from '@nestjs/common';
import type { Executor } from '../../database/executor.js';
import { JobScheduler } from '../../jobs/job-scheduler.js';
import { blockedEitherWay } from '../../sessions/data/session.query.js';
import type { NotificationType as SettingsType } from '../../users/domain/notification-setting.js';
import type { Language } from '../../users/domain/profile.js';
import {
  TAB_TYPES,
  type NotificationType,
  type Tab,
} from '../domain/notification.js';
import type {
  NewNotification,
  Recipient,
} from '../domain/notification-factory.js';
import type { DeliveredNotification } from '../domain/push.js';

/**
 * `notifications` rows, the recipients' languages they're rendered in, read
 * marks, and what push delivery reads and deletes (`device_tokens`).
 */
@Injectable()
export class NotificationRepository {
  constructor(private readonly scheduler: JobScheduler) {}

  /** The users' languages and display names. */
  async recipients(
    db: Executor,
    userIds: readonly string[],
  ): Promise<(Recipient & { name: string })[]> {
    const rows = await db
      .selectFrom('profiles')
      .select(['id', 'language', 'name'])
      .where('id', 'in', userIds)
      .execute();
    return rows.map((r) => ({
      id: r.id,
      language: r.language as Language,
      name: r.name,
    }));
  }

  /**
   * The one insert path for notifications, with a `notification-delivery`
   * job per row in the same transaction
   * (docs/backend/notifications.md § How a notification is created).
   */
  async insert(db: Executor, rows: readonly NewNotification[]): Promise<void> {
    const inserted = await db
      .insertInto('notifications')
      .values([...rows])
      .returning('id')
      .execute();
    await this.scheduler.deliverNotifications(
      db,
      inserted.map((r) => r.id),
    );
  }

  /** The notification with its recipient and session name, or `null` when it's gone. */
  async findForDelivery(
    db: Executor,
    id: string,
  ): Promise<(DeliveredNotification & { userId: string }) | null> {
    const row = await db
      .selectFrom('notifications as n')
      .leftJoin('sessions as s', 's.id', 'n.session_id')
      .select([
        'n.id',
        'n.user_id',
        'n.type',
        'n.content',
        'n.session_id',
        's.name as session_name',
      ])
      .where('n.id', '=', id)
      .executeTakeFirst();
    if (!row) return null;
    return {
      id: row.id,
      userId: row.user_id,
      type: row.type as NotificationType,
      content: row.content,
      // A notified session is published, and published sessions have a name.
      session:
        row.session_id === null
          ? null
          : { id: row.session_id, name: row.session_name! },
    };
  }

  /** The user's device tokens when their `push` toggle of `settingsType` is on. */
  async pushTokens(
    db: Executor,
    userId: string,
    settingsType: SettingsType,
  ): Promise<string[]> {
    const rows = await db
      .selectFrom('device_tokens as t')
      .innerJoin('notification_settings as ns', (join) =>
        join
          .onRef('ns.user_id', '=', 't.user_id')
          .on('ns.channel', '=', 'push')
          .on('ns.type', '=', settingsType)
          .on('ns.is_enabled', '=', true),
      )
      .select('t.token')
      .where('t.user_id', '=', userId)
      .execute();
    return rows.map((r) => r.token);
  }

  /** Deletes tokens FCM no longer accepts, whoever holds them. */
  async deleteTokens(db: Executor, tokens: readonly string[]): Promise<void> {
    await db.deleteFrom('device_tokens').where('token', 'in', tokens).execute();
  }

  /**
   * Sets `is_read` on the user's notification; `false` when it isn't theirs
   * or its actor is blocked either way (hidden from the feed).
   */
  async markRead(
    db: Executor,
    userId: string,
    id: string,
    isRead: boolean,
  ): Promise<boolean> {
    const result = await db
      .updateTable('notifications')
      .set({ is_read: isRead })
      .where('id', '=', id)
      .where('user_id', '=', userId)
      .where((eb) => eb.not(blockedEitherWay('actor_id', userId)))
      .executeTakeFirst();
    return result.numUpdatedRows > 0n;
  }

  /** Marks the user's unread notifications of the tab read, or of every tab without one; only those the feed shows. */
  async markAllRead(
    db: Executor,
    userId: string,
    tab: Tab | undefined,
  ): Promise<void> {
    let query = db
      .updateTable('notifications')
      .set({ is_read: true })
      .where('user_id', '=', userId)
      .where('is_read', '=', false)
      .where((eb) => eb.not(blockedEitherWay('actor_id', userId)));
    if (tab) query = query.where('type', 'in', TAB_TYPES[tab]);
    await query.execute();
  }
}
