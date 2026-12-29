import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { Executor } from '../../database/executor.js';
import { JobScheduler } from '../../jobs/job-scheduler.js';
import { blockedEitherWay } from '../../read-models/visibility.js';
import type { NotificationType as SettingsType } from '../domain/notification-setting.js';
import {
  TAB_TYPES,
  type NotificationType,
  type Tab,
} from '../domain/notification.js';
import {
  AFTER_ACTOR,
  type NewNotification,
} from '../domain/notification-factory.js';
import {
  pushSettingsType,
  type DeliveredNotification,
} from '../domain/push.js';

/**
 * `notifications` rows, the actor's display name, read marks, and what
 * push delivery reads and deletes (`device_tokens`).
 */
@Injectable()
export class NotificationRepository {
  constructor(private readonly scheduler: JobScheduler) {}

  /** The user's display name, `null` without a profile. */
  async nameOf(db: Executor, userId: string): Promise<string | null> {
    const row = await db
      .selectFrom('profiles')
      .select('name')
      .where('id', '=', userId)
      .executeTakeFirst();
    return row?.name ?? null;
  }

  /**
   * The one insert path for notifications: a row per user, with a
   * `notification-delivery` job each in the same transaction; a type that is
   * never pushed gets none (docs/backend/notifications.md § How a
   * notification is created). A user deleted after the caller read their id
   * has no profile and gets no row.
   */
  async insert(
    db: Executor,
    notification: NewNotification,
    userIds: readonly string[],
  ): Promise<void> {
    const { session_id, actor_id, type, content } = notification;
    const rows = await db
      .insertInto('notifications')
      .columns(['user_id', 'session_id', 'actor_id', 'type', 'content'])
      .expression(
        sql`select id, ${session_id}::uuid, ${actor_id}::uuid, ${type}, ${content}
          from profiles where id = any(${userIds}::uuid[])`,
      )
      .returning('id')
      .execute();
    if (rows.length === 0 || pushSettingsType(type) === null) return;
    await this.scheduler.deliverNotifications(
      db,
      rows.map((r) => r.id),
    );
  }

  /** Whether `actorId` caused a notification of `type` for the user in the last 24 hours. */
  async sentWithinDay(
    db: Executor,
    type: NotificationType,
    actorId: string,
    userId: string,
  ): Promise<boolean> {
    const row = await db
      .selectFrom('notifications')
      .select('id')
      .where('user_id', '=', userId)
      .where('actor_id', '=', actorId)
      .where('type', '=', type)
      .where(sql<boolean>`sent_at > now() - interval '24 hours'`)
      .limit(1)
      .executeTakeFirst();
    return row !== undefined;
  }

  /** The ids of every live profile (deleted_at is null), in id order. */
  async liveUserIds(db: Executor): Promise<string[]> {
    const rows = await db
      .selectFrom('profiles')
      .select('id')
      .where('deleted_at', 'is', null)
      .orderBy('id')
      .execute();
    return rows.map((r) => r.id);
  }

  /** The notification with its recipient, actor and session name, or `null` when it's gone. */
  async findForDelivery(
    db: Executor,
    id: string,
  ): Promise<
    (DeliveredNotification & { userId: string; actorId: string | null }) | null
  > {
    const row = await db
      .selectFrom('notifications as n')
      .leftJoin('sessions as s', 's.id', 'n.session_id')
      .select([
        'n.id',
        'n.user_id',
        'n.actor_id',
        'n.type',
        'n.content',
        'n.sent_at',
        'n.session_id',
        's.name as session_name',
        's.end_time as session_end_time',
      ])
      .where('n.id', '=', id)
      .executeTakeFirst();
    if (!row) return null;
    return {
      id: row.id,
      userId: row.user_id,
      actorId: row.actor_id,
      type: row.type as NotificationType,
      content: row.content,
      sentAt: row.sent_at,
      // A notified session is published, so it has a name and an end.
      session:
        row.session_id === null
          ? null
          : {
              id: row.session_id,
              name: row.session_name!,
              endTime: row.session_end_time!,
            },
    };
  }

  /**
   * The user's device tokens when their `push` toggle of `settingsType` is
   * on, and none when the user and `actorId` blocked each other either way:
   * the feed hides that notification (social.md § Blocks apply everywhere).
   */
  async pushTokens(
    db: Executor,
    userId: string,
    settingsType: SettingsType,
    actorId: string | null,
  ): Promise<string[]> {
    const rows = await db
      .selectFrom('device_tokens as t')
      .innerJoin('notification_settings as ns', (join) =>
        join
          .onRef('ns.user_id', '=', 't.user_id')
          .on('ns.type', '=', settingsType)
          .on('ns.is_enabled', '=', true),
      )
      .select('t.token')
      .where('t.user_id', '=', userId)
      .$if(actorId !== null, (q) =>
        q.where((eb) => eb.not(blockedEitherWay('t.user_id', actorId!))),
      )
      .execute();
    return rows.map((r) => r.token);
  }

  /**
   * Writes `name` over a deleted account's in the notifications it caused.
   * They may hold an earlier name, so everything before the words of the
   * template goes. Locks the account's own notifications too, which its
   * deletion deletes next, all in id order: two accounts that notified each
   * other can be deleted at once.
   */
  async renameActor(db: Executor, userId: string, name: string): Promise<void> {
    await db
      .selectFrom('notifications')
      .select('id')
      .where((eb) =>
        eb.or([eb('user_id', '=', userId), eb('actor_id', '=', userId)]),
      )
      .orderBy('id')
      .forUpdate()
      .execute();
    await sql`
      update notifications n
      set content = regexp_replace(n.content, '^.*? (?=' || t.words || '[ .])', ${name} || ' ')
      from jsonb_each_text(${JSON.stringify(AFTER_ACTOR)}::jsonb) as t (type, words)
      where n.actor_id = ${userId} and n.type = t.type
    `.execute(db);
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

  /**
   * Marks the user's unread notifications of the tab read, or of every tab
   * without one; only those the feed shows. Locks them in id order, as
   * `renameActor` does.
   */
  async markAllRead(
    db: Executor,
    userId: string,
    tab: Tab | undefined,
  ): Promise<void> {
    let unread = db
      .selectFrom('notifications')
      .select('id')
      .where('user_id', '=', userId)
      .where('is_read', '=', false)
      .where((eb) => eb.not(blockedEitherWay('actor_id', userId)))
      .orderBy('id')
      .forUpdate();
    if (tab) unread = unread.where('type', 'in', TAB_TYPES[tab]);
    await db
      .updateTable('notifications')
      .set({ is_read: true })
      .where('id', 'in', unread)
      .execute();
  }
}
