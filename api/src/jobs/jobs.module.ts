import { Module } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import type { PoolConfig } from 'pg';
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
 * (jobs.md § Setup). pg-boss spreads its whole configuration into
 * `pg.Pool` (its `DbDefault`), so the idle settings of Kysely's pool apply to
 * it too: without them its connections close after 10 s idle and each poll
 * after a quiet spell reconnects through the session pooler
 * (docs/backend/database.md § Connections: limits).
 */
/** pg's pool options, which pg-boss's own options don't declare. */
const poolSettings: Pick<
  PoolConfig,
  'idleTimeoutMillis' | 'keepAlive' | 'keepAliveInitialDelayMillis'
> = {
  idleTimeoutMillis: 300_000,
  keepAlive: true,
  keepAliveInitialDelayMillis: 30_000,
};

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
          ...poolSettings,
        }),
    },
    JobsService,
    { provide: JobScheduler, useClass: PgBossJobScheduler },
  ],
  exports: [JobsService, JobScheduler],
})
export class JobsModule {}
