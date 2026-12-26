import { Module } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { PgBoss } from 'pg-boss';
import type { AppConfigService } from '../config/env.js';
import { POOL_IDLE_SETTINGS } from '../database/database.module.js';
import { PgBossJobScheduler } from './infra/pg-boss-job-scheduler.js';
import { JobScheduler } from './job-scheduler.js';
import { JobsService } from './jobs.service.js';

const POOL_SETTINGS = {
  ...POOL_IDLE_SETTINGS,
  // pg-pool's default maximum, so no connection idles out and is reopened
  // (docs/backend/database.md § Connections).
  min: 10,
};

/**
 * pg-boss with its own pool on `DATABASE_URL`: its schema migration runs
 * multi-statement queries, which Kysely returns no rows for
 * (docs/backend/jobs.md § Scheduling inside a transaction). `useListenNotify`
 * holds one more connection to LISTEN on, which the session pooler allows
 * (jobs.md § Setup). pg-boss spreads its whole configuration into `pg.Pool`
 * (its `DbDefault`), so it takes pool settings its types don't list.
 */
@Module({
  providers: [
    {
      provide: PgBoss,
      inject: [ConfigService],
      useFactory: (config: AppConfigService) =>
        new PgBoss({
          connectionString: config.get('DATABASE_URL', { infer: true }),
          schema: 'pgboss',
          useListenNotify: true,
          // Fewer housekeeping reads while idle, against the hosted project's
          // egress limit (jobs.md § Setup).
          // The flow resolver only unblocks jobs created with `dependsOn`,
          // which nothing here uses. Lower this if something does: such a job
          // could wait an hour or more after its parent completes.
          flowIntervalSeconds: 3600,
          // The maximum. The one schedule may start up to 40 s later.
          cronWorkerIntervalSeconds: 45,
          // Queue options change only at startup, through `updateQueue`,
          // which refreshes the queue's cache entry itself.
          queueCacheIntervalSeconds: 3600,
          ...POOL_SETTINGS,
        }),
    },
    JobsService,
    { provide: JobScheduler, useClass: PgBossJobScheduler },
  ],
  exports: [JobsService, JobScheduler],
})
export class JobsModule {}
