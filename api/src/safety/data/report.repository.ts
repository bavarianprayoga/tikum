import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { Executor } from '../../database/executor.js';
import type { Report, ReportTarget } from '../domain/report.js';

const TARGET_COLUMN = {
  message: 'message_id',
  session: 'session_id',
  user: 'user_id',
} as const;

/**
 * `reports` rows (docs/backend/database.md § reports), and the user and
 * message targets as the reporter may see them (social.md § POST /reports).
 */
@Injectable()
export class ReportRepository {
  /**
   * Serialises reports of one target by one reporter for the rest of the
   * transaction, so the duplicate check and the insert can't interleave:
   * no unique index can express "one `pending` report per target".
   */
  async lockTarget(
    db: Executor,
    reporterId: string,
    target: ReportTarget,
  ): Promise<void> {
    await sql`select pg_advisory_xact_lock(hashtextextended(${`report:${reporterId}:${target.type}:${target.id}`}, 0))`.execute(
      db,
    );
  }

  /** The reporter's `pending` report of the target, if any. */
  findPending(db: Executor, reporterId: string, target: ReportTarget) {
    return db
      .selectFrom('reports')
      .select(['id', 'status', 'created_at'])
      .where('reporter_id', '=', reporterId)
      .where(TARGET_COLUMN[target.type], '=', target.id)
      .where('status', '=', 'pending')
      .orderBy('created_at')
      .limit(1)
      .executeTakeFirst();
  }

  /** A message's report keeps the message's text as it is now (`message_content`). */
  insert(db: Executor, report: Report) {
    const { reporterId, target, reason, details, hideSession } =
      report.toState();
    return db
      .insertInto('reports')
      .values({
        reporter_id: reporterId,
        [TARGET_COLUMN[target.type]]: target.id,
        reason,
        details,
        hide_session: hideSession,
        message_content:
          target.type === 'message'
            ? sql<
                string | null
              >`(select content from messages where id = ${target.id}::uuid)`
            : null,
      })
      .returning(['id', 'status', 'created_at'])
      .executeTakeFirstOrThrow();
  }

  /**
   * Marks a `pending` report `reviewed`. Returns its reporter and whether
   * their profile is live; `undefined` when no pending report has the id.
   */
  markReviewed(db: Executor, id: string) {
    return db
      .with('reviewed', (qb) =>
        qb
          .updateTable('reports')
          .set({ status: 'reviewed' })
          .where('id', '=', id)
          .where('status', '=', 'pending')
          .returning('reporter_id'),
      )
      .selectFrom('reviewed as r')
      .innerJoin('profiles as p', 'p.id', 'r.reporter_id')
      .select([
        'r.reporter_id',
        (eb) => eb('p.deleted_at', 'is', null).as('reporter_live'),
      ])
      .executeTakeFirst();
  }

  /** Whether a report with the id exists, whatever its status. */
  async exists(db: Executor, id: string): Promise<boolean> {
    const row = await db
      .selectFrom('reports')
      .select('id')
      .where('id', '=', id)
      .executeTakeFirst();
    return row !== undefined;
  }

  /**
   * Whether the reporter may see the user, as on `GET /users/{id}`: a live
   * profile that hasn't blocked the reporter. A user the reporter blocked
   * can still be reported.
   */
  async userVisible(
    db: Executor,
    reporterId: string,
    userId: string,
  ): Promise<boolean> {
    const row = await db
      .selectFrom('profiles as u')
      .select('u.id')
      .where('u.id', '=', userId)
      .where('u.deleted_at', 'is', null)
      .where(
        sql<boolean>`not exists (
          select 1 from blocks b
          where b.blocker_id = u.id and b.blocked_id = ${reporterId}::uuid
        )`,
      )
      .executeTakeFirst();
    return row !== undefined;
  }

  /**
   * The sender of a message in a room the reporter is a member of, else
   * `undefined`. System lines and unsent messages carry nothing to report.
   */
  async messageSender(
    db: Executor,
    reporterId: string,
    messageId: string,
  ): Promise<string | undefined> {
    const row = await db
      .selectFrom('messages as msg')
      .innerJoin('chat_members as m', 'm.chat_room_id', 'msg.chat_room_id')
      .select('msg.sender_id')
      .where('msg.id', '=', messageId)
      .where('m.user_id', '=', reporterId)
      .where('msg.kind', '=', 'text')
      .where('msg.unsent_at', 'is', null)
      .executeTakeFirst();
    return row?.sender_id;
  }
}

export type ReportView = Awaited<ReturnType<ReportRepository['insert']>>;
