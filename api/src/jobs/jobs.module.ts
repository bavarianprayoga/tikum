import { Module } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { PgBoss } from 'pg-boss';
import type { AppConfigService } from '../config/env.js';
import { PgBossJobScheduler } from './infra/pg-boss-job-scheduler.js';
import { JobScheduler } from './job-scheduler.js';
import { JobsService } from './jobs.service.js';

/**
 * pg-boss with its own pool on `DATABASE_URL`: its schema migration runs
 * multi-statement queries, which Kysely returns no rows for
 * (docs/backend/jobs.md § Scheduling inside a transaction). `useListenNotify`
 * holds one more connection to LISTEN on, which the session pooler allows
 * (jobs.md § Setup).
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
        }),
    },
    JobsService,
    { provide: JobScheduler, useClass: PgBossJobScheduler },
  ],
  exports: [JobsService, JobScheduler],
})
export class JobsModule {}
