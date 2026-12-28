import { Injectable, OnApplicationBootstrap } from '@nestjs/common';
import { captureException } from '@sentry/nestjs';
import { Kysely } from 'kysely';
import type { Database, Executor } from '../database/executor.js';
import type { SessionJobData } from '../jobs/job-scheduler.js';
import { JobsService } from '../jobs/jobs.service.js';
import { NotificationsService } from '../notifications/notifications.service.js';
import { SessionRepository } from './data/session.repository.js';
import type { ReminderKind, Session } from './domain/session.js';
import { SessionsService } from './sessions.service.js';

/**
 * `session-overdue` reports a session this long after its end: `session-end`
 * runs within half a minute of it, and its retries take up to 31 minutes.
 */
const OVERDUE_AFTER_MS = 60 * 60 * 1000;

export type ReminderJobData = SessionJobData & { kind: ReminderKind };

/**
 * Handlers of the session queues (docs/backend/jobs.md § Session jobs), here
 * so the module graph stays sessions → jobs. Each locks the session, does
 * nothing when the job is stale or the transition doesn't apply (§
 * Idempotency), and otherwise writes the transition and its notifications in
 * one transaction. The session always exists: only drafts are deleted, and
 * drafts have no jobs.
 */
@Injectable()
export class SessionJobsService implements OnApplicationBootstrap {
  constructor(
    private readonly db: Kysely<Database>,
    private readonly sessionsService: SessionsService,
    private readonly sessions: SessionRepository,
    private readonly notifications: NotificationsService,
    private readonly jobs: JobsService,
  ) {}

  async onApplicationBootstrap(): Promise<void> {
    await this.jobs.work<SessionJobData>(
      'session-confirmation-deadline',
      (data) => this.confirmationDeadline(data),
    );
    await this.jobs.work<SessionJobData>('session-start', (data) =>
      this.start(data),
    );
    await this.jobs.work<SessionJobData>('session-end', (data) =>
      this.end(data),
    );
    await this.jobs.work<ReminderJobData>('session-reminder', (data) =>
      this.reminder(data, new Date()),
    );
    await this.jobs.work('session-overdue', () => this.reportOverdue());
  }

  /**
   * `session-confirmation-deadline`: pending requests expire first, so the
   * minimum is checked on the final participants. A leave since the deadline
   * has confirmed a session at its minimum already
   * (jobs.md § session-confirmation-deadline).
   */
  confirmationDeadline(data: SessionJobData): Promise<void> {
    return this.locked(data, async (trx, session) => {
      const outcome = session.resolveDeadline(new Date(data.expected_at));
      if (outcome === null) return;
      if (outcome !== 'already_confirmed')
        await this.sessions.update(trx, session);
      const invitees = await this.expirePending(trx, session);
      switch (outcome) {
        case 'confirmed':
          await this.sessionsService.notifyConfirmed(trx, session);
          return;
        case 'cancelled':
          await this.sessionsService.closeCancelled(
            trx,
            session,
            'under_minimum',
            invitees,
          );
          return;
        case 'under_minimum':
          await this.notifications.notify(
            trx,
            {
              type: 'under_minimum',
              session: session.toNotice(),
              actorId: null,
            },
            [session.hostId],
          );
          return;
        case 'already_confirmed':
          return;
      }
    });
  }

  /** `session-start` (jobs.md § session-start). */
  start(data: SessionJobData): Promise<void> {
    return this.locked(data, (trx, session) =>
      this.resolveStart(trx, session, new Date(data.expected_at)),
    );
  }

  /**
   * `session-end`: `confirmed` → `finished`, without a notification. Each
   * queue has its own worker, so after an outage past the end this can run
   * before `session-start`: a session still `open` goes through its start
   * first, and that job then finds nothing to do.
   */
  end(data: SessionJobData): Promise<void> {
    return this.locked(data, async (trx, session) => {
      await this.resolveStart(trx, session, session.toState().startTime!);
      if (!session.finish(new Date(data.expected_at))) return;
      await this.sessions.update(trx, session);
    });
  }

  /**
   * `session-reminder` at `now`. `deadline_3h` and `attendance` go to the
   * host, the start reminders to every participant joined now, not at the
   * reminder's instant: someone who joined since gets it, someone who left
   * doesn't.
   * `attendance` needs a participant the host hasn't marked. The reminder is
   * recorded in the same transaction, so a retry after its commit sends
   * nothing.
   */
  reminder(data: ReminderJobData, now: Date): Promise<void> {
    return this.locked(data, async (trx, session) => {
      const expectedAt = new Date(data.expected_at);
      if (!session.isReminderDue(data.kind, expectedAt, now)) return;
      if (
        data.kind === 'attendance' &&
        !(await this.sessions.hasUnmarkedAttendance(trx, session.id))
      )
        return;
      if (
        !(await this.sessions.recordReminder(
          trx,
          session.id,
          data.kind,
          expectedAt,
        ))
      )
        return;
      await this.notifications.notify(
        trx,
        {
          type: 'session_reminder',
          kind: data.kind,
          session: session.toNotice(),
          actorId: null,
        },
        data.kind === 'deadline_3h' || data.kind === 'attendance'
          ? [session.hostId]
          : await this.sessions.participantIds(trx, session.id),
      );
    });
  }

  /**
   * `session-overdue`: one Sentry event while any session should have ended
   * but hasn't. Sentry mails only about a new issue, so the latest session
   * names the issue, and another stuck one opens the next.
   */
  async reportOverdue(): Promise<void> {
    const ids = await this.sessions.unfinishedSince(
      this.db,
      new Date(Date.now() - OVERDUE_AFTER_MS),
    );
    if (ids.length === 0) return;
    captureException(
      new Error(`${ids.length} sessions are past their end, latest ${ids[0]}`),
      { fingerprint: ['session-overdue', ids[0]] },
    );
  }

  /** Runs a handler in a transaction that has locked the job's session. */
  private locked(
    data: SessionJobData,
    handle: (trx: Executor, session: Session) => Promise<void>,
  ): Promise<void> {
    return this.db.transaction().execute(async (trx) => {
      const session = await this.sessions.findForUpdate(trx, data.session_id);
      await handle(trx, session!);
    });
  }

  private async resolveStart(
    trx: Executor,
    session: Session,
    expectedAt: Date,
  ): Promise<void> {
    const outcome = session.resolveStart(expectedAt);
    if (outcome === null) return;
    await this.sessions.update(trx, session);
    if (outcome === 'cancelled') {
      await this.sessionsService.closeCancelled(trx, session, 'under_minimum');
      return;
    }
    await this.expirePending(trx, session);
    await this.sessionsService.notifyConfirmed(trx, session);
  }

  /**
   * The deadline's expiry: pending requests and invitations become
   * `expired`, and each requester gets `request_expired`. Returns the
   * invitees, who are told only of a cancellation.
   */
  private async expirePending(
    trx: Executor,
    session: Session,
  ): Promise<string[]> {
    const { requesters, invitees } = await this.sessions.expirePending(
      trx,
      session.id,
    );
    await this.notifications.notify(
      trx,
      { type: 'request_expired', session: session.toNotice(), actorId: null },
      requesters,
    );
    return invitees;
  }
}
