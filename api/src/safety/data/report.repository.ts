import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { Executor } from '../../database/executor.js';
import type { Report, ReportTarget, ReviewDecision } from '../domain/report.js';

const TARGET_COLUMN = {
  message: 'message_id',
  session: 'session_id',
  user: 'user_id',
} as const;

/**
 * `reports as r` with its offender `o` (social.md § Reviewing reports): the
 * reported user, the message's sender or the session's host.
 */
function withOffender(db: Executor) {
  return db
    .selectFrom('reports as r')
    .innerJoin('profiles as o', 'o.id', 'r.offender_id');
}

/** The strikes and the current suspension of the offender `o`. */
const offenderRecord = [
  sql<number>`(
    select count(*)::int from moderation_decisions od
    where od.offender_id = o.id and od.is_strike
  )`.as('strike_count'),
  sql<Date | null>`case when o.suspended_until > now() then o.suspended_until end`.as(
    'suspended_until',
  ),
];

/** The report's target from its three target columns, of which one is set. */
export function targetOf(row: {
  message_id: string | null;
  session_id: string | null;
  user_id: string | null;
}): ReportTarget {
  if (row.message_id) return { type: 'message', id: row.message_id };
  if (row.session_id) return { type: 'session', id: row.session_id };
  return { type: 'user', id: row.user_id! };
}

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
    const { reporterId, target, offenderId, reason, details, hideSession } =
      report.toState();
    return db
      .insertInto('reports')
      .values({
        reporter_id: reporterId,
        [TARGET_COLUMN[target.type]]: target.id,
        offender_id: offenderId,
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

  /** A repeat report that hides the session, which the first one didn't have to. */
  async hideSession(db: Executor, id: string): Promise<void> {
    await db
      .updateTable('reports')
      .set({ hide_session: true })
      .where('id', '=', id)
      .execute();
  }

  /**
   * The report `review-report` decides on: its status, reason, target and
   * offender. Without a lock: only `status` changes, and the review checks
   * it again under one.
   */
  findForReview(db: Executor, id: string) {
    return db
      .selectFrom('reports as r')
      .leftJoin('sessions as s', 's.id', 'r.session_id')
      .select([
        'r.status',
        'r.reason',
        'r.message_id',
        'r.session_id',
        'r.user_id',
        'r.offender_id',
        's.name as session_name',
      ])
      .where('r.id', '=', id)
      .executeTakeFirst();
  }

  /**
   * Locks the `pending` reports on the target in id order, so two reviews
   * of one target can't deadlock, and returns their ids.
   */
  async lockPending(db: Executor, target: ReportTarget): Promise<string[]> {
    const rows = await db
      .selectFrom('reports')
      .select('id')
      .where(TARGET_COLUMN[target.type], '=', target.id)
      .where('status', '=', 'pending')
      .orderBy('id')
      .forUpdate()
      .execute();
    return rows.map((r) => r.id);
  }

  /**
   * Records the decision on the offender and closes the reports
   * `lockPending` locked with it. `isStrike`: it counts against the
   * offender. Returns the reporters whose profile isn't deleted.
   */
  async close(
    db: Executor,
    ids: readonly string[],
    offenderId: string,
    decision: ReviewDecision,
    isStrike: boolean,
  ): Promise<string[]> {
    const { id } = await db
      .insertInto('moderation_decisions')
      .values({
        offender_id: offenderId,
        decision: decision.type,
        is_strike: isStrike,
        suspended_until:
          decision.type === 'suspend' && isStrike
            ? sql`now() + make_interval(days => ${decision.days})`
            : null,
      })
      .returning('id')
      .executeTakeFirstOrThrow();
    const rows = await db
      .with('closed', (qb) =>
        qb
          .updateTable('reports')
          .set({ status: 'reviewed', decision_id: id })
          .where('id', 'in', ids)
          .returning('reporter_id'),
      )
      .selectFrom('closed as c')
      .innerJoin('profiles as p', 'p.id', 'c.reporter_id')
      .select('c.reporter_id')
      .where('p.deleted_at', 'is', null)
      .execute();
    return rows.map((r) => r.reporter_id);
  }

  /**
   * `cli.ts list-reports`: the pending reports, oldest first, with the
   * number pending on each one's target and the offender, whose
   * `suspended_until` is `null` unless it's in the future.
   */
  listPending(db: Executor) {
    return withOffender(db)
      .select([
        'r.id',
        'r.created_at',
        'r.reason',
        'r.message_id',
        'r.session_id',
        'r.user_id',
        sql<number>`count(*) over (partition by r.message_id, r.session_id, r.user_id)::int`.as(
          'pending_on_target',
        ),
        'o.username as offender_username',
        (eb) => eb('o.deleted_at', 'is not', null).as('offender_deleted'),
        ...offenderRecord,
      ])
      .where('r.status', '=', 'pending')
      .orderBy('r.created_at')
      .orderBy('r.id')
      .execute();
  }

  /** `cli.ts show-report`: the report, its reporter and its offender. */
  findForShow(db: Executor, id: string) {
    return withOffender(db)
      .innerJoin('profiles as rp', 'rp.id', 'r.reporter_id')
      .leftJoin('moderation_decisions as d', 'd.id', 'r.decision_id')
      .select([
        'r.id',
        'r.reason',
        'r.details',
        'r.created_at',
        'r.status',
        'd.decision',
        'd.is_strike',
        'd.decided_at',
        'r.hide_session',
        'r.message_content',
        'r.message_id',
        'r.session_id',
        'r.user_id',
        'rp.username as reporter_username',
        'o.id as offender_id',
        'o.username as offender_username',
        ...offenderRecord,
        (eb) => eb('o.deleted_at', 'is not', null).as('offender_deleted'),
      ])
      .where('r.id', '=', id)
      .executeTakeFirst();
  }

  /** A reported message for `show-report`, with its sender and room. */
  showMessage(db: Executor, id: string) {
    return db
      .selectFrom('messages as m')
      .innerJoin('profiles as p', 'p.id', 'm.sender_id')
      .innerJoin('chat_rooms as c', 'c.id', 'm.chat_room_id')
      .leftJoin('sessions as s', 's.id', 'c.session_id')
      .select([
        'm.content',
        'm.unsent_at',
        'm.is_removed',
        'm.sent_at',
        (eb) =>
          eb
            .selectFrom('message_attachments as a')
            .select(sql<number>`count(*)::int`.as('n'))
            .whereRef('a.message_id', '=', 'm.id')
            .as('attachment_count'),
        'p.username as sender_username',
        'c.type as room_type',
        sql<string | null>`coalesce(c.name, s.name)`.as('room_name'),
      ])
      .where('m.id', '=', id)
      .executeTakeFirstOrThrow();
  }

  /** A reported session for `show-report`, with its host. */
  showSession(db: Executor, id: string) {
    return db
      .selectFrom('sessions as s')
      .innerJoin('profiles as h', 'h.id', 's.host_id')
      .select([
        's.name',
        'h.username as host_username',
        's.start_time',
        's.status',
        's.place_name',
      ])
      .where('s.id', '=', id)
      .executeTakeFirstOrThrow();
  }

  /** A reported user for `show-report`. */
  showUser(db: Executor, id: string) {
    return db
      .selectFrom('profiles')
      .select(['name', 'username'])
      .where('id', '=', id)
      .executeTakeFirstOrThrow();
  }

  /** The reports against the offender created before `before`, newest first. */
  earlierAgainst(db: Executor, offenderId: string, before: Date) {
    return db
      .selectFrom('reports as r')
      .leftJoin('moderation_decisions as d', 'd.id', 'r.decision_id')
      .select([
        'r.id',
        'r.created_at',
        'r.reason',
        'r.message_id',
        'r.session_id',
        'r.user_id',
        'd.decision',
        'd.is_strike',
        'd.decided_at',
      ])
      .where('r.offender_id', '=', offenderId)
      .where('r.created_at', '<', before)
      .orderBy('r.created_at', 'desc')
      .execute();
  }

  /**
   * Whether the reporter may see the user, as on `GET /users/{id}`: a live
   * profile that hasn't blocked the reporter. A user the reporter blocked
   * can still be reported. The profile is locked `FOR KEY SHARE`, so a
   * check that waited for a concurrent `DELETE /me` reads `deleted_at` again
   * after it, and `block_user` leaves no block next to the deleted account.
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
      .forKeyShare('u')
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
