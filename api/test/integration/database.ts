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

/** A complete session in a district and area of province 99, which doesn't exist, so they can't collide with seeded rows; returns its id. */
export async function createSession(
  trx: Transaction<Database>,
  host_id: string,
  status: 'open' | 'finished' | 'cancelled',
): Promise<string> {
  const center = sql<string>`extensions.st_point(106.72, -6.27, 4326)::extensions.geography`;
  await trx
    .insertInto('districts')
    .values({
      code: '99.90.01',
      name: 'Kecamatan Uji',
      city: 'Kota Uji',
      city_type: 'kota',
      city_label: 'Test City',
      center,
    })
    .onConflict((oc) => oc.doNothing())
    .execute();
  const area = await trx
    .insertInto('areas')
    .values({
      code: '99.90.01.1001',
      district_code: '99.90.01',
      name: 'Kelurahan Uji',
      district: 'Kecamatan Uji',
      city: 'Kota Uji',
      boundary: sql<string>`extensions.st_multi(extensions.st_expand(${center}::extensions.geometry, 0.01))`,
    })
    .onConflict((oc) =>
      oc.column('code').doUpdateSet({ name: 'Kelurahan Uji' }),
    )
    .returning('id')
    .executeTakeFirstOrThrow();
  const { id } = await trx
    .insertInto('sessions')
    .values({
      host_id,
      status,
      cancel_reason: status === 'cancelled' ? 'Rain' : null,
      name: 'Padel for Beginners',
      category_id: 1,
      area_id: area.id,
      start_time: '2026-11-20T09:00:00Z',
      end_time: '2026-11-20T11:00:00Z',
      confirmation_deadline: '2026-11-19T09:00:00Z',
      place_name: 'Padel Point',
      address: 'Jl. Pondok Karya 1',
      location: center,
      fee_type: 'free',
      min_participants: 2,
      max_participants: 4,
      privacy: 'open',
    })
    .returning('id')
    .executeTakeFirstOrThrow();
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
