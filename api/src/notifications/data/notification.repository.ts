import { Injectable } from '@nestjs/common';
import type { Executor } from '../../database/executor.js';
import type { Language } from '../../users/domain/profile.js';
import type {
  NewNotification,
  NoticeEvent,
  Recipient,
} from '../domain/notification-factory.js';

/** `notifications` rows, and the recipients' languages they're rendered in. */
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
}
