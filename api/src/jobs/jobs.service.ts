import {
  BeforeApplicationShutdown,
  Injectable,
  Logger,
  OnModuleInit,
} from '@nestjs/common';
import { captureException } from '@sentry/nestjs';
import { PgBoss } from 'pg-boss';
import { captureOncePerMinute } from '../common/error-tracking.js';
import {
  DELIVERY_QUEUES,
  MAINTENANCE_QUEUES,
  SESSION_QUEUES,
  type AccountQueue,
  type DeliveryQueue,
  type MaintenanceQueue,
  type SessionQueue,
} from './job-scheduler.js';

/**
 * The retry policies (docs/backend/jobs.md § Retry policy). Retention keeps
 * pg-boss's defaults: finished jobs 7 days, unstarted ones 14 days after they
 * became due. A delivery job expires after 360 s: firebase-admin's own
 * retries can hold one send for up to 315 s, and an expired job is retried
 * while its handler is still sending, which pushes twice.
 */
const SESSION_QUEUE_OPTIONS = {
  retryLimit: 5,
  retryDelay: 30,
  retryBackoff: true,
  expireInSeconds: 300,
};
const DELIVERY_QUEUE_OPTIONS = {
  retryLimit: 3,
  retryDelay: 10,
  retryBackoff: true,
  expireInSeconds: 360,
  notify: true,
};
/** About 12 h of retries, so a Supabase Auth outage of hours is ridden out. */
const AUTH_USER_DELETE_QUEUE_OPTIONS = {
  retryLimit: 18,
  retryDelay: 30,
  retryBackoff: true,
  retryDelayMax: 3600,
  expireInSeconds: 60,
  notify: true,
};
const MAINTENANCE_QUEUE_OPTIONS = {
  retryLimit: 1,
  retryDelay: 600,
  retryBackoff: false,
  expireInSeconds: 1800,
  notify: true,
};

/**
 * Delivery workers (jobs.md § Setup): 5 per queue and process, so a change
 * that notifies many people isn't delivered one job at a time. A new job's
 * NOTIFY wakes them, and they poll every 30 s (pg-boss's default for a
 * `notify` queue) as a backstop. Every 0.5 s (pg-boss's minimum) applies only
 * while the listener is down.
 */
const DELIVERY_WORKERS = 5;
const DELIVERY_WORK_OPTIONS = { pollingIntervalSeconds: 0.5 };

/**
 * Session workers and `account-withdrawal`'s poll every 30 s: their jobs are
 * due at a future instant, which no NOTIFY announces, and running up to 30 s
 * late is acceptable (jobs.md § Setup).
 */
const SESSION_WORK_OPTIONS = { pollingIntervalSeconds: 30 };

/**
 * `session-overdue` runs once a day and its NOTIFY wakes the worker, so the
 * backstop poll is hourly: every 30 s it would add to the hosted project's
 * egress (jobs.md § Setup).
 */
const SESSION_OVERDUE_WORK_OPTIONS = { notifyPollingIntervalSeconds: 3600 };

/**
 * Owns the `PgBoss` lifecycle and its workers. Modules that own a queue's
 * data register their handler with `work()` from `onApplicationBootstrap`,
 * which Nest calls after every `onModuleInit`, so pg-boss has started by then
 * (NestJS: lifecycle events).
 */
@Injectable()
export class JobsService implements OnModuleInit, BeforeApplicationShutdown {
  private readonly logger = new Logger('Jobs');
  /** When a pg-boss `error` event last went to Sentry. */
  private bossErrorSentAt = 0;

  constructor(private readonly boss: PgBoss) {}

  /** Creates or migrates the `pgboss` schema, then the queues and the schedules. */
  async onModuleInit(): Promise<void> {
    // Without a listener an 'error' event crashes the process.
    this.boss.on('error', (error) => {
      this.logger.error(error);
      // While the database is down every worker's poll fails, so Sentry gets
      // at most one of these a minute.
      if (Date.now() - this.bossErrorSentAt < 60_000) return;
      this.bossErrorSentAt = Date.now();
      captureException(error);
    });
    // Handler overruns, slow queries, backlogs, clock skew and the like. Most
    // carry their `type` in `data`, and the per-queue ones the `queue`; the
    // rest of `data` can hold job ids and query parameters.
    this.boss.on('warning', ({ message, data }) => {
      const { type, queue } = data as { type?: string; queue?: string };
      const fields = [type && `type=${type}`, queue && `queue=${queue}`];
      this.logger.warn([message, ...fields.filter(Boolean)].join(' '));
    });
    await this.boss.start();
    // createQueue leaves a queue that exists as it is, so updateQueue also
    // applies the options to it. It changes only the options it's given: one
    // taken out of a policy keeps its old value. A job takes its queue's
    // options when it's inserted.
    for (const [names, options] of [
      [[...SESSION_QUEUES, 'account-withdrawal'], SESSION_QUEUE_OPTIONS],
      [DELIVERY_QUEUES, DELIVERY_QUEUE_OPTIONS],
      [['auth-user-delete'], AUTH_USER_DELETE_QUEUE_OPTIONS],
      [MAINTENANCE_QUEUES, MAINTENANCE_QUEUE_OPTIONS],
    ] as const)
      for (const name of names) {
        await this.boss.createQueue(name, options);
        await this.boss.updateQueue(name, options);
      }
    // Daily, in WIB (jobs.md § Time zone). One schedule per queue name: every
    // start rewrites the same row instead of adding one (pg-boss: scheduling).
    const tz = 'Asia/Jakarta';
    await this.boss.schedule('storage-orphans', '0 3 * * *', null, { tz });
    await this.boss.schedule('session-overdue', '0 9 * * *', null, { tz });
    this.logger.log(
      `pg-boss started with ${[...SESSION_QUEUES, ...DELIVERY_QUEUES, 'auth-user-delete', 'account-withdrawal', ...MAINTENANCE_QUEUES].join(', ')}`,
    );
  }

  /**
   * Runs `handler` for each job of `queue`, one job per fetch. A throw fails
   * the attempt and pg-boss retries it by the queue's policy; it's logged
   * first, since pg-boss only records it in `pgboss.job.output`. With Firebase
   * down every push fails the same way, so Sentry gets each message at most
   * once a minute.
   *
   * After a job a worker fetches again at once instead of at its next poll,
   * until a fetch finds nothing (jobs.md § Setup). `notifyWorker` wakes one
   * worker by id and `localConcurrency` returns only the first one's, so each
   * worker is its own `boss.work`.
   */
  async work<T>(
    queue: SessionQueue | DeliveryQueue | AccountQueue | MaintenanceQueue,
    handler: (data: T) => Promise<void>,
  ): Promise<void> {
    const delivery = (DELIVERY_QUEUES as readonly string[]).includes(queue);
    const future =
      (SESSION_QUEUES as readonly string[]).includes(queue) ||
      queue === 'account-withdrawal';
    for (let i = 0; i < (delivery ? DELIVERY_WORKERS : 1); i++) {
      const workerId: string = await this.boss.work<T>(
        queue,
        {
          batchSize: 1,
          ...(delivery && DELIVERY_WORK_OPTIONS),
          ...(future && SESSION_WORK_OPTIONS),
          ...(queue === 'session-overdue' && SESSION_OVERDUE_WORK_OPTIONS),
        },
        async ([job]) => {
          try {
            await handler(job.data);
          } catch (error) {
            this.logger.warn(
              `${queue} job ${job.id} failed: ${error instanceof Error ? error.message : String(error)}`,
            );
            captureOncePerMinute(error, { queue, job_id: job.id });
            throw error;
          } finally {
            this.boss.notifyWorker(workerId);
          }
        },
      );
    }
  }

  /**
   * Before `onApplicationShutdown`, where `DatabaseModule` ends the Kysely
   * pool: running handlers finish on it first. `graceful` waits for them,
   * up to pg-boss's 30-second default.
   */
  async beforeApplicationShutdown(): Promise<void> {
    await this.boss.stop({ graceful: true });
  }
}
