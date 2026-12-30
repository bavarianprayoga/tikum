import { ConfigModule } from '@nestjs/config';
import { Test, type TestingModule } from '@nestjs/testing';
import { Kysely, sql } from 'kysely';
import { Pool } from 'pg';
import { envSchema } from '../../src/config/env.js';
import { DatabaseModule } from '../../src/database/database.module.js';

describe('DatabaseModule', () => {
  let moduleRef: TestingModule;

  // Its own pool for each test: one of them loses a connection.
  beforeEach(async () => {
    moduleRef = await Test.createTestingModule({
      imports: [
        ConfigModule.forRoot({
          isGlobal: true,
          ignoreEnvFile: true,
          validationSchema: envSchema,
        }),
        DatabaseModule,
      ],
    }).compile();
    await moduleRef.init();
  });

  afterEach(() => moduleRef.close());

  it('opens its minimum of 6 connections on init, and leaves them idle', () => {
    const pool = moduleRef.get(Pool);
    expect(pool.totalCount).toBe(6);
    expect(pool.idleCount).toBe(6);
  });

  it("sets the statement and idle-in-transaction limits on each of the pool's connections", async () => {
    const client = await moduleRef.get(Pool).connect();
    try {
      const statement = await client.query<{ statement_timeout: string }>(
        'SHOW statement_timeout',
      );
      const idle = await client.query<{
        idle_in_transaction_session_timeout: string;
      }>('SHOW idle_in_transaction_session_timeout');
      expect(statement.rows[0].statement_timeout).toBe('10s');
      expect(idle.rows[0].idle_in_transaction_session_timeout).toBe('15s');
    } finally {
      client.release();
    }
  });

  // An 'error' event nobody listens to would crash the process, and fails this run.
  it('fails only the transaction whose connection is lost, and drops that connection', async () => {
    const pool = moduleRef.get(Pool);
    const db = moduleRef.get<Kysely<unknown>>(Kysely);
    const open = pool.totalCount;
    await expect(
      db.transaction().execute(async (trx) => {
        const { rows } = await sql<{
          pid: number;
        }>`select pg_backend_pid() as pid`.execute(trx);
        await sql`select pg_terminate_backend(${rows[0].pid})`.execute(db);
        await sql`select pg_sleep(0.1)`.execute(db);
        await sql`select 1`.execute(trx);
      }),
    ).rejects.toThrow();
    expect(pool.totalCount).toBe(open - 1);
    await sql`select 1`.execute(db);
  });
});
