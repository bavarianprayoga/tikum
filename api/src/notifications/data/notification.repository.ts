import { Injectable } from '@nestjs/common';
import type { Executor } from '../../database/executor.js';
import { blockedEitherWay } from '../../sessions/data/session.query.js';
import type { Language } from '../../users/domain/profile.js';
import { TAB_TYPES, type Tab } from '../domain/notification.js';
import type {
  NewNotification,
  NoticeEvent,
  Recipient,
} from '../domain/notification-factory.js';

/** `notifications` rows, the recipients' languages they're rendered in, and read marks. */
@Injectable()
export class NotificationRepository {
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
   * The one insert path for notifications. Slice 10 enqueues
   * `notification-delivery` here, in the same transaction
   * (docs/backend/notifications.md § How a notification is created).
   */
  async insert(db: Executor, rows: readonly NewNotification[]): Promise<void> {
    await db
      .insertInto('notifications')
      .values([...rows])
      .execute();
  }

  /** Whether a notification of `type` about the session was created at or after `since`. */
  async existsSince(
    db: Executor,
    sessionId: string,
    type: NoticeEvent['type'],
    since: Date,
  ): Promise<boolean> {
    const row = await db
      .selectFrom('notifications')
      .select('id')
      .where('session_id', '=', sessionId)
      .where('type', '=', type)
      .where('sent_at', '>=', since)
      .limit(1)
      .executeTakeFirst();
    return row !== undefined;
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
