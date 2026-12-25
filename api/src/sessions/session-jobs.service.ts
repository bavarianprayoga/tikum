import { Injectable, OnApplicationBootstrap } from '@nestjs/common';
import { Kysely } from 'kysely';
import type { Database, Executor } from '../database/executor.js';
import type { SessionJobData } from '../jobs/job-scheduler.js';
import { JobsService } from '../jobs/jobs.service.js';
import { NotificationsService } from '../notifications/notifications.service.js';
import { SessionRepository } from './data/session.repository.js';
import type { ReminderKind, Session } from './domain/session.js';

export type ReminderJobData = SessionJobData & { kind: ReminderKind };

/**
 * Handlers of the session queues (docs/backend/jobs.md § Session jobs). They
 * live here, with the sessions they change, and register their workers with
 * `JobsModule`, which sessions also schedule through: the module graph stays
 * sessions → jobs.
 *
 * Each handler locks the session, does nothing when the job is stale
 * (`expected_at` isn't the session's current instant) or the session isn't in
 * the status the transition starts from, and otherwise writes the transition
 * and its notifications in one transaction (jobs.md § Idempotency). Only
 * database errors throw, and pg-boss retries them. The session always
 * exists: only drafts are deleted, and drafts have no jobs; a published
 * session's participations and chat room reference it `on delete restrict`.
 */
@Injectable()
export class SessionJobsService implements OnApplicationBootstrap {
  constructor(
    private readonly db: Kysely<Database>,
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
  }

  /**
   * `session-confirmation-deadline`: pending requests expire first, so the
   * minimum is checked on the final participants. A leave since the deadline
   * has confirmed a session at its minimum already
   * (jobs.md § session-confirmation-deadline).
   */
  confirmationDeadline(data: SessionJobData): Promise<void> {
    return this.db.transaction().execute(async (trx) => {
      const session = (await this.sessions.findForUpdate(
        trx,
        data.session_id,
      ))!;
      const outcome = session.resolveDeadline(new Date(data.expected_at));
      if (outcome === null) return;
      if (outcome !== 'already_confirmed')
        await this.sessions.update(trx, session);
      const invitees = await this.expirePending(trx, session);
      switch (outcome) {
        case 'confirmed':
          await this.notifyConfirmed(trx, session);
          return;
        case 'cancelled':
          await this.cancelBySystem(trx, session, invitees);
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
    return this.db.transaction().execute(async (trx) => {
      const session = (await this.sessions.findForUpdate(
        trx,
        data.session_id,
      ))!;
      await this.resolveStart(trx, session, new Date(data.expected_at));
    });
  }

  /**
   * `session-end`: `confirmed` → `finished`, without a notification. Each
   * queue has its own worker, so after an outage past the end this can run
   * before `session-start`: a session still `open` goes through its start
   * first, and that job then finds nothing to do.
   */
  end(data: SessionJobData): Promise<void> {
    return this.db.transaction().execute(async (trx) => {
      const session = (await this.sessions.findForUpdate(
        trx,
        data.session_id,
      ))!;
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
    return this.db.transaction().execute(async (trx) => {
      const session = (await this.sessions.findForUpdate(
        trx,
        data.session_id,
      ))!;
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
   * The start's transition: a session still `open` either missed its
   * deadline job and has its minimum, and is confirmed as the deadline would
   * have, or is under the minimum and is cancelled.
   */
  private async resolveStart(
    trx: Executor,
    session: Session,
    expectedAt: Date,
  ): Promise<void> {
    const outcome = session.resolveStart(expectedAt);
    if (outcome === null) return;
    await this.sessions.update(trx, session);
    if (outcome === 'cancelled') {
      await this.cancelBySystem(trx, session, []);
      return;
    }
    await this.expirePending(trx, session);
    await this.notifyConfirmed(trx, session);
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

  /** The joined participants, the host among them, get the confirmation `session_updated`. */
  private async notifyConfirmed(trx: Executor, session: Session) {
    await this.notifications.notify(
      trx,
      {
        type: 'session_updated',
        change: 'confirmed',
        session: session.toNotice(),
        actorId: null,
      },
      await this.sessions.participantIds(trx, session.id),
    );
  }

  /**
   * A system cancellation (`cancel_reason = 'under_minimum'`): the chat is
   * archived without a system message, and the joined participants, the host
   * among them, any remaining requesters and the pending invitees get
   * `session_cancelled`. `expiredInvitees`: those whose invitation the
   * deadline job expired just before.
   */
  private async cancelBySystem(
    trx: Executor,
    session: Session,
    expiredInvitees: readonly string[],
  ) {
    const { requesters, invitees } = await this.sessions.close(
      trx,
      session,
      null,
    );
    const joined = await this.sessions.participantIds(trx, session.id);
    await this.notifications.notify(
      trx,
      {
        type: 'session_cancelled',
        by: 'under_minimum',
        session: session.toNotice(),
        actorId: null,
      },
      [...joined, ...requesters, ...expiredInvitees, ...invitees],
    );
  }
}
