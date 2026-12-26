import { ConfigModule } from '@nestjs/config';
import { Test, type TestingModule } from '@nestjs/testing';
import { Pool } from 'pg';
import { envSchema } from '../../src/config/env.js';
import { DatabaseModule } from '../../src/database/database.module.js';

describe('DatabaseModule', () => {
  let moduleRef: TestingModule;

  beforeAll(async () => {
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

  afterAll(() => moduleRef.close());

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
});
