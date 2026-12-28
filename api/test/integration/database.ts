import {
  Kysely,
  PostgresDialect,
  sql,
  type Insertable,
  type Transaction,
} from 'kysely';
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

// Fixtures in province 99, which doesn't exist, around (0, 90) in the Indian
// Ocean, far from every seeded area. Along the equator 0.01° of longitude is
// 1.113 km (WGS 84).
const point = (lng: number) =>
  sql<string>`extensions.st_point(${lng}, 0, 4326)::extensions.geography`;
export const DISTRICT = '99.96.01';
export type SessionOverrides = Partial<
  Omit<Insertable<Database['sessions']>, 'location'>
> & { location?: ReturnType<typeof point> };

/** The district and one area of it; returns the area's id. */
export async function fixtureArea(trx: Transaction<Database>): Promise<number> {
  await trx
    .insertInto('districts')
    .values({
      code: DISTRICT,
      name: 'Kecamatan Uji',
      city: 'Kota Uji',
      city_type: 'kota',
      city_label: 'Test City',
      center: point(90),
    })
    .execute();
  const { id } = await trx
    .insertInto('areas')
    .values({
      code: `${DISTRICT}.1001`,
      district_code: DISTRICT,
      name: 'Kelurahan Uji',
      district: 'Kecamatan Uji',
      city: 'Kota Uji',
      boundary: sql<string>`extensions.st_multi(extensions.st_expand(${point(90)}::extensions.geometry, 0.01))`,
    })
    .returning('id')
    .executeTakeFirstOrThrow();
  return id;
}

/** A complete published session at (0, 90.01), with its host as the last to join; returns its id. */
export async function insertSession(
  trx: Transaction<Database>,
  host_id: string,
  area_id: number,
  overrides: SessionOverrides = {},
): Promise<string> {
  const start = new Date(overrides.start_time ?? '2036-12-20T09:00:00Z');
  const { id } = await trx
    .insertInto('sessions')
    .values({
      host_id,
      status: 'open',
      name: 'Padel for Beginners',
      category_id: 1,
      area_id,
      start_time: start,
      end_time: new Date(start.getTime() + 2 * 3600e3),
      confirmation_deadline: new Date(start.getTime() - 3600e3),
      place_name: 'Padel Point',
      address: 'Jl. Uji 1',
      location: point(90.01),
      fee_type: 'split_total',
      fee_amount: 300000,
      min_participants: 2,
      max_participants: 10,
      privacy: 'open',
      ...overrides,
    })
    .returning('id')
    .executeTakeFirstOrThrow();
  if (overrides.status !== 'draft')
    await join(trx, id, host_id, 'joined', '2026-11-10T07:00:00Z');
  return id;
}

export async function join(
  trx: Transaction<Database>,
  session_id: string,
  user_id: string,
  status: 'joined' | 'left' = 'joined',
  joined_at = '2026-11-10T00:00:00Z',
): Promise<void> {
  await trx
    .insertInto('participations')
    .values({ session_id, user_id, status, joined_at })
    .execute();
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
