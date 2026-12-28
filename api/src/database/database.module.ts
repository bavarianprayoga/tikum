import {
  Global,
  Logger,
  Module,
  OnApplicationShutdown,
  OnModuleInit,
} from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { Kysely, PostgresDialect } from 'kysely';
import { Pool } from 'pg';
import type { AppConfigService } from '../config/env.js';
import type { Database } from './executor.js';

// As many as an app launch uses at once (docs/backend/database.md § Connections).
const MIN_CONNECTIONS = 6;

const WARM_UP = `SELECT extensions.st_dwithin(
  'SRID=4326;POINT(106.8 -6.2)'::extensions.geography,
  'SRID=4326;POINT(106.9 -6.2)'::extensions.geography,
  1000
)`;

/** Also pg-boss's pool's (jobs.module.ts). */
export const POOL_IDLE_SETTINGS = {
  idleTimeoutMillis: 300_000,
  keepAlive: true,
  keepAliveInitialDelayMillis: 30_000,
};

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
          // docs/backend/database.md § Connections: limits.
          connectionTimeoutMillis: 5_000,
          // Connections stay open between requests: a new one through the
          // session pooler (TCP, TLS, SCRAM, the `SET` below) costs 25-40 ms
          // and sometimes over 1 s. `min` keeps that many from idling out
          // (pg-pool: Pool) and the rest close after 5 min idle. No
          // `maxLifetimeSeconds`: these open together, so they would expire
          // together, and pg-pool reopens nothing until a request needs it.
          // TCP keepalive after 30 s idle keeps an unused connection open
          // across NAT and firewall idle timeouts and detects a dead one.
          min: MIN_CONNECTIONS,
          ...POOL_IDLE_SETTINGS,
          // Supavisor's session pooler drops startup parameters, so the
          // `statement_timeout` client options and `options: '-c …'` would
          // leave the server defaults; a `SET` on the session holds. The pool
          // awaits `onConnect` before handing the client out, and when it
          // rejects it ends the client and fails that checkout with the
          // error, so it is never an unhandled rejection (node-postgres:
          // Pool, `onConnect`).
          onConnect: (client) =>
            client.query(
              "SET statement_timeout = '10s'; SET idle_in_transaction_session_timeout = '15s'",
            ),
        });
        // A client that loses its connection emits 'error', on the pool while
        // it is idle and on itself while it is checked out. Without a listener
        // that crashes the process (node-postgres: Pool events, `pool.connect`).
        // The request using it fails, and the pool drops the client on release.
        const logger = new Logger('Pool');
        pool.on('error', (error) =>
          logger.error(`Idle client error: ${error.message}`),
        );
        const logBusy = (error: Error) =>
          logger.error(`Busy client error: ${error.message}`);
        pool.on('acquire', (client) => client.on('error', logBusy));
        pool.on('release', (_, client) => client.off('error', logBusy));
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
export class DatabaseModule implements OnModuleInit, OnApplicationShutdown {
  constructor(
    private readonly pool: Pool,
    private readonly db: Kysely<Database>,
  ) {}

  // `min` opens no connections, so they are opened here, before the app
  // listens and its health check passes. Not in the factory: creating the app
  // without initialising it (src/openapi.ts) connects to nothing. Each runs a
  // PostGIS statement, because the first one on a connection loads PostGIS and
  // its catalogue data, which Home would otherwise wait for.
  async onModuleInit(): Promise<void> {
    const clients = await Promise.all(
      Array.from({ length: MIN_CONNECTIONS }, async () => {
        const client = await this.pool.connect();
        await client.query(WARM_UP);
        return client;
      }),
    );
    for (const client of clients) client.release();
  }

  // Kysely's PostgresDriver ends the pool when it is destroyed.
  async onApplicationShutdown(): Promise<void> {
    await this.db.destroy();
  }
}
