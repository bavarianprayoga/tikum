import {
  BeforeApplicationShutdown,
  Injectable,
  Logger,
  OnModuleInit,
} from '@nestjs/common';
import { PgBoss } from 'pg-boss';
import {
  DELIVERY_QUEUES,
  SESSION_QUEUES,
  type DeliveryQueue,
  type MaintenanceQueue,
  type SessionQueue,
} from './job-scheduler.js';

/**
 * The retry policies (docs/backend/jobs.md § Retry policy). Retention keeps
 * pg-boss's defaults: finished jobs 7 days, unstarted ones 14 days after they
 * became due.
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
  expireInSeconds: 60,
};
const STORAGE_ORPHANS_QUEUE_OPTIONS = {
  retryLimit: 1,
  retryDelay: 600,
  retryBackoff: false,
  expireInSeconds: 1800,
};

/**
 * Delivery workers (jobs.md § Setup): 5 per queue and process, each polling
 * every 0.5 s (pg-boss's minimum), so a change that notifies many people
 * isn't delivered one job per 2-second poll.
 */
const DELIVERY_WORK_OPTIONS = {
  localConcurrency: 5,
  pollingIntervalSeconds: 0.5,
};

/**
 * Owns the `PgBoss` lifecycle and its workers. Modules that own a queue's
 * data register their handler with `work()` from `onApplicationBootstrap`,
 * which Nest calls after every `onModuleInit`, so pg-boss has started by then
 * (NestJS: lifecycle events).
 */
@Injectable()
export class JobsService implements OnModuleInit, BeforeApplicationShutdown {
  private readonly logger = new Logger('Jobs');

  constructor(private readonly boss: PgBoss) {}

  /** Creates or migrates the `pgboss` schema, then the queues and the `storage-orphans` schedule. */
  async onModuleInit(): Promise<void> {
    // Without a listener an 'error' event crashes the process.
    this.boss.on('error', (error) => this.logger.error(error));
    await this.boss.start();
    for (const name of SESSION_QUEUES)
      await this.boss.createQueue(name, SESSION_QUEUE_OPTIONS);
    for (const name of DELIVERY_QUEUES)
      await this.boss.createQueue(name, DELIVERY_QUEUE_OPTIONS);
    await this.boss.createQueue(
      'storage-orphans',
      STORAGE_ORPHANS_QUEUE_OPTIONS,
    );
    // Daily at 03:00 WIB (jobs.md § Time zone). One schedule per queue name:
    // every start rewrites the same row instead of adding one (pg-boss: scheduling).
    await this.boss.schedule('storage-orphans', '0 3 * * *', null, {
      tz: 'Asia/Jakarta',
    });
    this.logger.log(
      `pg-boss started with ${[...SESSION_QUEUES, ...DELIVERY_QUEUES, 'storage-orphans'].join(', ')}`,
    );
  }

  /**
   * Runs `handler` for each job of `queue`, one job per fetch. A throw fails
   * the attempt and pg-boss retries it by the queue's policy; it's logged
   * first, since pg-boss only records it in `pgboss.job.output`.
   */
  async work<T>(
    queue: SessionQueue | DeliveryQueue | MaintenanceQueue,
    handler: (data: T) => Promise<void>,
  ): Promise<void> {
    const delivery = (DELIVERY_QUEUES as readonly string[]).includes(queue);
    await this.boss.work<T>(
      queue,
      { batchSize: 1, ...(delivery && DELIVERY_WORK_OPTIONS) },
      async ([job]) => {
        try {
          await handler(job.data);
        } catch (error) {
          this.logger.warn(
            `${queue} job ${job.id} failed: ${error instanceof Error ? error.message : String(error)}`,
          );
          throw error;
        }
      },
    );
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
