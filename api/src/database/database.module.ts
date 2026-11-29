import { Global, Logger, Module, OnApplicationShutdown } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { Kysely, PostgresDialect } from 'kysely';
import { Pool } from 'pg';
import type { AppConfigService } from '../config/env.js';
import type { Database } from './database.types.js';

@Global()
@Module({
  providers: [
    {
      provide: Pool,
      inject: [ConfigService],
      useFactory: (config: AppConfigService) => {
        const pool = new Pool({
          connectionString: config.get('DATABASE_URL', { infer: true }),
          max: 10,
        });
        // An idle client that loses its connection emits 'error' on the pool;
        // without a listener that crashes the process (node-postgres: Pool events).
        pool.on('error', (error) =>
          new Logger('Pool').error(`Idle client error: ${error.message}`),
        );
        return pool;
      },
    },
    {
      provide: Kysely,
      inject: [Pool],
      useFactory: (pool: Pool) =>
        new Kysely<Database>({ dialect: new PostgresDialect({ pool }) }),
    },
  ],
  exports: [Pool, Kysely],
})
export class DatabaseModule implements OnApplicationShutdown {
  constructor(private readonly db: Kysely<Database>) {}

  // Kysely's PostgresDriver ends the pool when it is destroyed.
  async onApplicationShutdown(): Promise<void> {
    await this.db.destroy();
  }
}
