import { Injectable } from '@nestjs/common';
import { fromKysely, PgBoss } from 'pg-boss';
import type { Executor } from '../../database/executor.js';
import {
  JobScheduler,
  type AccountWithdrawalData,
  type AuthUserDeleteData,
  type ChatMessagePushData,
  type NotificationDeliveryData,
  type PublishedSessionJobs,
  type SessionQueue,
} from '../job-scheduler.js';

/**
 * Longer than a request that `ProfileGuard` let through can take to commit:
 * its calls to Storage and its statements end after 10 s each.
 */
const WITHDRAW_AGAIN_AFTER_SECONDS = 60;

/**
 * `JobScheduler` on pg-boss. `upsert()` with a `singletonKey` moves the
 * queued job with that key or creates it; `send()` wouldn't deduplicate on a
 * `standard` queue (pg-boss: jobs). A session being published has no jobs to
 * move, so `insert()` creates them without looking first. Delivery and
 * account jobs need no key: each change that creates one commits once.
 * `fromKysely` runs the job's statements on the caller's transaction
 * (pg-boss: adapters).
 */
@Injectable()
export class PgBossJobScheduler extends JobScheduler {
  constructor(private readonly boss: PgBoss) {
    super();
  }

  async schedulePublished(
    db: Executor,
    sessionId: string,
    { deadline, start, end, reminders }: PublishedSessionJobs,
  ): Promise<void> {
    const options = { db: fromKysely(db) };
    const job = (at: Date) => ({
      data: { session_id: sessionId, expected_at: at.toISOString() },
      singletonKey: sessionId,
      startAfter: at,
    });
    await this.boss.insert(
      'session-confirmation-deadline',
      [job(deadline)],
      options,
    );
    await this.boss.insert('session-start', [job(start)], options);
    await this.boss.insert('session-end', [job(end)], options);
    await this.boss.insert(
      'session-reminder',
      reminders.map(({ kind, at }) => ({
        data: { session_id: sessionId, expected_at: at.toISOString(), kind },
        singletonKey: `${sessionId}:${kind}`,
        startAfter: at,
      })),
      options,
    );
  }

  async schedule(
    db: Executor,
    queue: Exclude<SessionQueue, 'session-reminder'>,
    sessionId: string,
    at: Date,
  ): Promise<void> {
    await this.boss.upsert(
      queue,
      { session_id: sessionId, expected_at: at.toISOString() },
      { singletonKey: sessionId, startAfter: at, db: fromKysely(db) },
    );
  }

  async scheduleReminder(
    db: Executor,
    sessionId: string,
    kind: string,
    at: Date,
  ): Promise<void> {
    await this.boss.upsert(
      'session-reminder',
      { session_id: sessionId, expected_at: at.toISOString(), kind },
      {
        singletonKey: `${sessionId}:${kind}`,
        startAfter: at,
        db: fromKysely(db),
      },
    );
  }

  async deliverNotifications(
    db: Executor,
    notificationIds: readonly string[],
  ): Promise<void> {
    await this.boss.insert(
      'notification-delivery',
      notificationIds.map((id) => ({
        data: { notification_id: id } satisfies NotificationDeliveryData,
      })),
      { db: fromKysely(db) },
    );
  }

  async pushMessage(db: Executor, messageId: string): Promise<void> {
    await this.boss.send(
      'chat-message-push',
      { message_id: messageId } satisfies ChatMessagePushData,
      { db: fromKysely(db) },
    );
  }

  async deleteAuthUser(db: Executor, userId: string): Promise<void> {
    await this.boss.send(
      'auth-user-delete',
      { user_id: userId } satisfies AuthUserDeleteData,
      { db: fromKysely(db) },
    );
  }

  async withdrawAccountAgain(
    db: Executor,
    userId: string,
    hosted: AccountWithdrawalData['hosted'],
  ): Promise<void> {
    await this.boss.send(
      'account-withdrawal',
      { user_id: userId, hosted } satisfies AccountWithdrawalData,
      { startAfter: WITHDRAW_AGAIN_AFTER_SECONDS, db: fromKysely(db) },
    );
  }
}
