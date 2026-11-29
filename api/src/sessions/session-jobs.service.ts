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
   * minimum is checked on the final participants (design decision 6.1).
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
      const requesters = await this.sessions.expirePending(trx, session.id);
      const notice = { session: session.toNotice(), actorId: null };
      await this.notifications.notify(
        trx,
        { ...notice, type: 'request_expired' },
        requesters,
      );
      switch (outcome) {
        case 'confirmed':
          await this.notifications.notify(
            trx,
            { ...notice, type: 'session_updated', change: 'confirmed' },
            await this.sessions.participantIds(trx, session.id, 'joined'),
          );
          return;
        case 'cancelled':
          await this.cancelBySystem(trx, session);
          return;
        case 'under_minimum':
          await this.notifications.notify(
            trx,
            { ...notice, type: 'under_minimum' },
            [session.hostId],
          );
          return;
        case 'already_confirmed':
          return;
      }
    });
  }

  /** `session-start`: a session still `open` is under the minimum and is cancelled. */
  start(data: SessionJobData): Promise<void> {
    return this.db.transaction().execute(async (trx) => {
      const session = (await this.sessions.findForUpdate(
        trx,
        data.session_id,
      ))!;
      if (!session.cancelAtStart(new Date(data.expected_at))) return;
      await this.sessions.update(trx, session);
      await this.cancelBySystem(trx, session);
    });
  }

  /** `session-end`: `confirmed` → `finished`, without a notification. */
  end(data: SessionJobData): Promise<void> {
    return this.db.transaction().execute(async (trx) => {
      const session = (await this.sessions.findForUpdate(
        trx,
        data.session_id,
      ))!;
      if (!session.finish(new Date(data.expected_at))) return;
      await this.sessions.update(trx, session);
    });
  }

  /**
   * `session-reminder` at `now`. Recipients are read now, so someone who
   * joined after the reminder was due doesn't get it. A reminder already
   * created at or after `expected_at` means this job ran before (a retry
   * after its commit), so it isn't sent twice.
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
        await this.notifications.sentSince(
          trx,
          session.id,
          'session_reminder',
          expectedAt,
        )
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
        await this.sessions.participantIds(trx, session.id, 'joined'),
      );
    });
  }

  /**
   * A system cancellation (`cancel_reason = 'under_minimum'`): the chat is
   * archived without a system message, and the joined participants, the host
   * among them, and any remaining requesters get `session_cancelled`.
   */
  private async cancelBySystem(trx: Executor, session: Session) {
    const requesters = await this.sessions.closeForCancel(trx, session, null);
    const joined = await this.sessions.participantIds(
      trx,
      session.id,
      'joined',
    );
    await this.notifications.notify(
      trx,
      {
        type: 'session_cancelled',
        by: 'under_minimum',
        session: session.toNotice(),
        actorId: null,
      },
      [...joined, ...requesters],
    );
  }
}
