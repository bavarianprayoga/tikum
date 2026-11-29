import {
  BeforeApplicationShutdown,
  Injectable,
  Logger,
  OnModuleInit,
} from '@nestjs/common';
import { PgBoss } from 'pg-boss';
import { SESSION_QUEUES, type SessionQueue } from './job-scheduler.js';

/**
 * The session jobs' retry policy (docs/backend/jobs.md § Retry policy).
 * Retention keeps pg-boss's defaults: finished jobs 7 days, unstarted ones 14
 * days after they became due.
 */
const SESSION_QUEUE_OPTIONS = {
  retryLimit: 5,
  retryDelay: 30,
  retryBackoff: true,
  expireInSeconds: 300,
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

  /** Creates or migrates the `pgboss` schema, then the session queues. */
  async onModuleInit(): Promise<void> {
    // Without a listener an 'error' event crashes the process.
    this.boss.on('error', (error) => this.logger.error(error));
    await this.boss.start();
    for (const name of SESSION_QUEUES)
      await this.boss.createQueue(name, SESSION_QUEUE_OPTIONS);
    this.logger.log(`pg-boss started with ${SESSION_QUEUES.join(', ')}`);
  }

  /**
   * Runs `handler` for each job of `queue`, one job per fetch. A throw fails
   * the attempt and pg-boss retries it by the queue's policy.
   */
  async work<T>(
    queue: SessionQueue,
    handler: (data: T) => Promise<void>,
  ): Promise<void> {
    await this.boss.work<T>(queue, { batchSize: 1 }, ([job]) =>
      handler(job.data),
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
