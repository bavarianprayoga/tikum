import { Kysely, PostgresDialect, sql, type Transaction } from 'kysely';
import { Pool } from 'pg';
import type { Database } from '../../src/database/executor.js';

/** The local Supabase Postgres, connected as `postgres` like the API (docs/backend/architecture.md § Testing). */
export const db = new Kysely<Database>({
  dialect: new PostgresDialect({
    pool: new Pool({ connectionString: process.env.DATABASE_URL, max: 4 }),
  }),
});

/** Runs `test` in a transaction that is always rolled back, so tests leave no rows behind. */
export async function rolledBack(
  test: (trx: Transaction<Database>) => Promise<void>,
): Promise<void> {
  const trx = await db.startTransaction().execute();
  try {
    await test(trx);
  } finally {
    await trx.rollback().execute();
  }
}

/** Inserts an Auth user and its profile; returns the user id. */
export async function createUser(
  trx: Transaction<Database>,
  username: string,
): Promise<string> {
  const { id } = await sql<{ id: string }>`
    insert into auth.users (id) values (gen_random_uuid()) returning id
  `
    .execute(trx)
    .then((result) => result.rows[0]);
  await trx
    .insertInto('profiles')
    .values({ id, username, name: username })
    .execute();
  return id;
}

/**
 * Switches the rest of the transaction to the `authenticated` role with the
 * user's JWT claims, as PostgREST and Realtime do before evaluating RLS
 * (Supabase: Row Level Security § auth.uid()).
 */
export async function actAs(
  trx: Transaction<Database>,
  userId: string,
): Promise<void> {
  const claims = JSON.stringify({ sub: userId, role: 'authenticated' });
  await sql`select set_config('request.jwt.claims', ${claims}, true)`.execute(
    trx,
  );
  await sql`set local role authenticated`.execute(trx);
}
