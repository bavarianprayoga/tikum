import type { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { StorageClient } from '@supabase/storage-js';
import { importJWK, SignJWT, type JWK } from 'jose';
import { Kysely, sql, type Updateable } from 'kysely';
import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { PgBoss } from 'pg-boss';
import request from 'supertest';
import type { App } from 'supertest/types.js';
import { AppModule } from '../src/app.module.js';
import { setupApp } from '../src/app.setup.js';
import type { Database, Executor } from '../src/database/executor.js';
import { ResponseSchemaInterceptor } from './response-schema.interceptor.js';

export const SUPABASE_URL = process.env.SUPABASE_URL!;
export const SECRET_KEY = process.env.SUPABASE_SECRET_KEY!;
export const storage = new StorageClient(`${SUPABASE_URL}/storage/v1`, {
  apikey: SECRET_KEY,
});
export const HOUR = 60 * 60 * 1000;
/** The contract's example pin in Pondok Aren, whose area is Pondok Jaya (`nearArea`). */
export const PIN = { lat: -6.2722, lng: 106.7183 };

export interface TestUser {
  id: string;
  email: string;
  username: string;
  token: string;
}

// Set by `startApp`. The files of a worker share this module and run in turn.
export let app: INestApplication<App>;
export let db: Kysely<Database>;
export let nearArea: number;
/** Every user the file created: `stopApp` deletes them and their rows, and empties the list for the next file. */
const users: TestUser[] = [];

/** Boots the API as `main.ts` does, with `fakes` in place of outside services. */
export async function startApp(
  ...fakes: [provider: object, fake: object][]
): Promise<void> {
  const builder = Test.createTestingModule({ imports: [AppModule] });
  for (const [provider, fake] of fakes)
    builder.overrideProvider(provider).useValue(fake);
  app = (await builder.compile()).createNestApplication();
  setupApp(app);
  app.useGlobalInterceptors(new ResponseSchemaInterceptor());
  await app.init();
  db = app.get(Kysely);
  nearArea = await areaId('36.74.03.1004');
}

/**
 * `startApp` without its workers: they run what the other files queue as well,
 * so a file with an outage of its own would fail those jobs.
 */
export async function startAppWithoutWorkers(
  ...fakes: Parameters<typeof startApp>
): Promise<void> {
  const work = vi.spyOn(PgBoss.prototype, 'work').mockResolvedValue('');
  await startApp(...fakes);
  work.mockRestore();
}

export const areaId = (code: string) =>
  db
    .selectFrom('areas')
    .select('id')
    .where('code', '=', code)
    .executeTakeFirstOrThrow()
    .then((area) => area.id);

/**
 * Any bcrypt hash, of the lowest cost. Auth stores a `password_hash` as it is;
 * a user created with a password, or with neither, costs it about 150 ms of
 * CPU to hash one.
 */
const PASSWORD_HASH =
  '$2b$04$g2GJ52.6z/hVi8TJUe7lnuptzuWW7PgF8kpM3q2x.sgq.BASYgzKq';

const auth = (method: string, path: string, body?: object) =>
  fetch(`${SUPABASE_URL}/auth/v1/${path}`, {
    method,
    headers: { apikey: SECRET_KEY, 'content-type': 'application/json' },
    body: JSON.stringify(body),
  });

/** Creates a user through the Auth admin API, not signed in. */
export async function createAuthUser(
  email = `e2e-${randomUUID()}@example.com`,
  confirmed = true,
): Promise<TestUser> {
  const { id } = (await auth('POST', 'admin/users', {
    email,
    password_hash: PASSWORD_HASH,
    email_confirm: confirmed,
  }).then((r) => r.json())) as { id: string };
  return track(id, email);
}

/** Signs a user in through Auth, with a magic link; returns the access token. */
export async function signIn({ email }: TestUser): Promise<string> {
  const link = (await auth('POST', 'admin/generate_link', {
    type: 'magiclink',
    email,
  }).then((r) => r.json())) as { hashed_token: string };
  const session = (await auth('POST', 'verify', {
    type: 'magiclink',
    token_hash: link.hashed_token,
  }).then((r) => r.json())) as { access_token: string };
  return session.access_token;
}

function track(id: string, email: string): TestUser {
  const user = { id, email, username: `u${id.slice(0, 8)}`, token: '' };
  users.push(user);
  return user;
}

/**
 * The rows `createAuthUser` leaves, inserted directly: the suite makes about
 * 700 users, and Auth takes three requests to create one and sign it in.
 * account.e2e-spec.ts compares the rows and the token with Auth's own.
 */
export async function createUser(
  email = `e2e-${randomUUID()}@example.com`,
): Promise<TestUser> {
  const id = randomUUID();
  await sql`
    with created as (
      insert into auth.users (instance_id, id, aud, role, email,
        encrypted_password, email_confirmed_at, confirmation_token,
        recovery_token, email_change_token_new, email_change,
        raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
      values ('00000000-0000-0000-0000-000000000000', ${id}, 'authenticated',
        'authenticated', ${email}, ${PASSWORD_HASH}, now(), '', '', '', '',
        '{"provider": "email", "providers": ["email"]}',
        '{"email_verified": true}', now(), now())
      returning id, email
    )
    insert into auth.identities (provider_id, user_id, identity_data, provider,
      last_sign_in_at, created_at, updated_at)
    select id, id, jsonb_build_object('sub', id, 'email', email,
      'email_verified', false, 'phone_verified', false), 'email', now(), now(), now()
    from created
  `.execute(db);
  return track(id, email);
}

/** The key the local Auth signs with (docs/backend/architecture.md § Local signing keys). */
const [{ key_ops: _, use: __, ...signingKey }] = JSON.parse(
  readFileSync(
    new URL('../../supabase/signing_keys.json', import.meta.url),
    'utf8',
  ),
) as [JWK];

/** A confirmed, signed-in user without a profile, with a token like Auth's. */
export async function signUp(email?: string): Promise<TestUser> {
  const user = await createUser(email);
  user.token = await new SignJWT({
    email: user.email,
    phone: '',
    app_metadata: { provider: 'email', providers: ['email'] },
    user_metadata: { email_verified: true },
    role: 'authenticated',
    aal: 'aal1',
    amr: [{ method: 'otp', timestamp: Math.floor(Date.now() / 1000) }],
    session_id: randomUUID(),
    is_anonymous: false,
  })
    .setProtectedHeader({ alg: 'ES256', kid: signingKey.kid, typ: 'JWT' })
    .setIssuer(`${SUPABASE_URL}/auth/v1`)
    .setSubject(user.id)
    .setAudience('authenticated')
    .setIssuedAt()
    .setExpirationTime('1h')
    .sign(await importJWK(signingKey, 'ES256'));
  return user;
}

/** A signed-in user who finished onboarding. */
export async function onboarded(
  profile: {
    username?: string;
    name?: string;
    home_district_code?: string;
    interest_category_ids?: number[];
  } = {},
): Promise<TestUser> {
  const user = Object.assign(await signUp(), profile);
  await as(user)
    .post('/v1/me', { username: user.username, name: 'Test', ...profile })
    .expect(201);
  return user;
}

export function as(caller: TestUser) {
  const agent = request(app.getHttpServer());
  const bearer = { Authorization: `Bearer ${caller.token}` };
  return {
    get: (url: string, query: object = {}) =>
      agent.get(url).query(query).set(bearer),
    post: (url: string, body?: object) =>
      agent.post(url).set(bearer).send(body),
    patch: (url: string, body: object) =>
      agent.patch(url).set(bearer).send(body),
    put: (url: string, body: object) => agent.put(url).set(bearer).send(body),
    delete: (url: string) => agent.delete(url).set(bearer),
  };
}

/** Deletes what the file's users left, children first: most foreign keys restrict. */
export async function stopApp(): Promise<void> {
  try {
    if (users.length) await deleteUsers(users.splice(0).map((u) => u.id));
  } finally {
    await app.close();
  }
}

async function deleteUsers(ids: string[]): Promise<void> {
  const sessions = db
    .selectFrom('sessions')
    .select('id')
    .where('host_id', 'in', ids);
  const rooms = db
    .selectFrom('chat_rooms')
    .select('id')
    .where((eb) =>
      eb.or([eb('created_by', 'in', ids), eb('session_id', 'in', sessions)]),
    );
  // An object's path starts with its user, session or chat room.
  const { rows: objects } = await sql<{ bucket_id: string; name: string }>`
    select bucket_id, name from storage.objects
    where split_part(name, '/', 1) in (
      select unnest(${ids}::text[])
      union select id::text from (${sessions}) as s
      union select id::text from (${rooms}) as r
    )
  `.execute(db);
  for (const { bucket_id, name } of objects)
    await storage.from(bucket_id).remove([name]);
  // Or another file's session is recommended to one of them meanwhile.
  await db.deleteFrom('user_interests').where('user_id', 'in', ids).execute();
  await db
    .deleteFrom('reports')
    .where((eb) =>
      eb.or([eb('reporter_id', 'in', ids), eb('offender_id', 'in', ids)]),
    )
    .execute();
  await db
    .deleteFrom('moderation_decisions')
    .where('offender_id', 'in', ids)
    .execute();
  await db
    .deleteFrom('notifications')
    .where((eb) =>
      eb.or([
        eb('user_id', 'in', ids),
        eb('actor_id', 'in', ids),
        eb('session_id', 'in', sessions),
      ]),
    )
    .execute();
  await sql`
    delete from pgboss.job where data->>'session_id' in
      (select id::text from sessions where host_id in (${sql.join(ids)}))
  `.execute(db);
  await db.deleteFrom('messages').where('chat_room_id', 'in', rooms).execute();
  await db.deleteFrom('chat_rooms').where('id', 'in', rooms).execute();
  for (const table of [
    'participations',
    'join_requests',
    'invitations',
  ] as const)
    await db.deleteFrom(table).where('session_id', 'in', sessions).execute();
  // Replacements reference the sessions they replaced.
  await db
    .updateTable('sessions')
    .set({ rescheduled_from_id: null })
    .where('host_id', 'in', ids)
    .execute();
  await db.deleteFrom('sessions').where('host_id', 'in', ids).execute();
  await db
    .deleteFrom('friendships')
    .where((eb) =>
      eb.or([eb('requester_id', 'in', ids), eb('addressee_id', 'in', ids)]),
    )
    .execute();
  await db
    .deleteFrom('blocks')
    .where((eb) =>
      eb.or([eb('blocker_id', 'in', ids), eb('blocked_id', 'in', ids)]),
    )
    .execute();
  await db
    .deleteFrom('notification_settings')
    .where('user_id', 'in', ids)
    .execute();
  await sql`delete from auth.users where id = any(${ids}::uuid[])`.execute(db);
}

/** Waits until `connections` others are blocked by locks `trx` holds. */
export async function untilBlockedBy(
  trx: Executor,
  connections = 1,
): Promise<void> {
  const { rows } = await sql<{
    pid: number;
  }>`select pg_backend_pid() as pid`.execute(trx);
  await vi.waitFor(async () => {
    const { rows: blocked } =
      await sql`select 1 from pg_stat_activity where ${rows[0].pid} = any(pg_blocking_pids(pid))`.execute(
        db,
      );
    expect(blocked.length).toBeGreaterThanOrEqual(connections);
  });
}

/** Uploads 8 bytes with the token of `POST /uploads`; returns the path. */
export async function upload(
  caller: TestUser,
  body: { purpose: string; content_type: string; [field: string]: string },
): Promise<string> {
  const { body: signed } = await as(caller)
    .post('/v1/uploads', body)
    .expect(201);
  const contentType = body.content_type;
  const { error } = await storage
    .from(signed.bucket)
    .uploadToSignedUrl(
      signed.path,
      signed.token,
      new Blob([new Uint8Array(8)], { type: contentType }),
      { contentType },
    );
  expect(error).toBeNull();
  return signed.path as string;
}

export const uploadCover = (host: TestUser, session_id: string) =>
  upload(host, {
    purpose: 'session_cover',
    content_type: 'image/png',
    session_id,
  });

/** Two hours, starting `ahead` hours from now on the hour. */
export function times(ahead: number, hours = 2) {
  const start = new Date(Date.now() + ahead * HOUR);
  start.setUTCMinutes(0, 0, 0);
  return {
    start_time: start.toISOString(),
    end_time: new Date(start.getTime() + hours * HOUR).toISOString(),
  };
}

/** A complete `POST /sessions` body: an open, free session starting in 3 days. */
export const sessionBody = (overrides: object = {}) => ({
  id: randomUUID(),
  status: 'open',
  name: 'Badminton Doubles',
  category_id: 1,
  ...times(72),
  place_name: 'GOR Bintaro',
  address: 'Jl. Bintaro Utama 3A, Pondok Karya, Pondok Aren, Tangerang Selatan',
  location: PIN,
  area_id: nearArea,
  fee_type: 'free',
  min_participants: 2,
  max_participants: 10,
  privacy: 'open',
  auto_cancel: false,
  ...overrides,
});

export async function createSession(host: TestUser, overrides: object = {}) {
  const { body } = await as(host)
    .post('/v1/sessions', sessionBody(overrides))
    .expect(201);
  return body as { id: string; [field: string]: unknown };
}

/** `.expect(code('NOT_FOUND'))`: the error's `code`. */
export const code =
  (expected: string) =>
  ({ body }: { body: { code: string } }) =>
    expect(body.code).toBe(expected);

/** Inserts a friendship from `a` to `b`; returns its id. */
export const befriend = (
  a: { id: string },
  b: { id: string },
  status = 'accepted',
) =>
  db
    .insertInto('friendships')
    .values({ requester_id: a.id, addressee_id: b.id, status })
    .returning('id')
    .executeTakeFirstOrThrow()
    .then((f) => f.id);

export const block = (blocker: TestUser, blocked: TestUser) =>
  db
    .insertInto('blocks')
    .values({ blocker_id: blocker.id, blocked_id: blocked.id })
    .execute();

export const participate = (
  session_id: string,
  user: TestUser,
  status = 'joined',
) =>
  db
    .insertInto('participations')
    .values({ session_id, user_id: user.id, status, joined_at: new Date() })
    .execute();

export const askToJoin = (
  session_id: string,
  user: TestUser,
  status = 'pending',
  requested_at = new Date(),
) =>
  db
    .insertInto('join_requests')
    .values({ session_id, user_id: user.id, status, requested_at })
    .execute();

export const invite = (session_id: string, user: TestUser) =>
  db
    .insertInto('invitations')
    .values({
      session_id,
      user_id: user.id,
      source: 'friend',
      status: 'pending',
    })
    .execute();

/** `POST /sessions/{id}/invitations` for one friend; returns the invitation's id. */
export async function inviteFriend(
  host: TestUser,
  session_id: string,
  friend: TestUser,
): Promise<string> {
  await as(host)
    .post(`/v1/sessions/${session_id}/invitations`, { user_ids: [friend.id] })
    .expect(204);
  const { body } = await as(friend)
    .get(`/v1/sessions/${session_id}`)
    .expect(200);
  return body.my_invitation.id as string;
}

export const setSession = (
  id: string,
  values: Updateable<Database['sessions']>,
) => db.updateTable('sessions').set(values).where('id', '=', id).execute();

export const softDelete = (user: TestUser) =>
  db
    .updateTable('profiles')
    .set({ deleted_at: new Date() })
    .where('id', '=', user.id)
    .execute();

/** The friendship rows between two users, whoever asked. */
export const pair = (a: TestUser, b: TestUser) =>
  db
    .selectFrom('friendships')
    .selectAll()
    .where('requester_id', 'in', [a.id, b.id])
    .where('addressee_id', 'in', [a.id, b.id])
    .execute();

/**
 * The session's notifications without `session_recommended`, which
 * publishing sends to whoever lives near `PIN` with the interest, other
 * files' users included (notifications.e2e-spec.ts tests it on its own).
 */
export const notificationsOf = (sessionId: string) =>
  db
    .selectFrom('notifications')
    .select(['user_id', 'actor_id', 'type', 'content'])
    .where('session_id', '=', sessionId)
    .where('type', '<>', 'session_recommended')
    .orderBy('type')
    .orderBy('user_id')
    .execute();

export const statusOf = (sessionId: string) =>
  db
    .selectFrom('sessions')
    .select(['status', 'cancel_reason'])
    .where('id', '=', sessionId)
    .executeTakeFirstOrThrow();

export const sessionJobs = (sessionId: string) =>
  sql<{ name: string; singleton_key: string; start_after: Date }>`
    select name, singleton_key, start_after from pgboss.job
    where data->>'session_id' = ${sessionId} order by name, singleton_key
  `
    .execute(db)
    .then((result) => result.rows);

export const membersOf = (roomId: string) =>
  db
    .selectFrom('chat_members')
    .select('user_id')
    .where('chat_room_id', '=', roomId)
    .execute()
    .then((rows) => rows.map((r) => r.user_id).sort());

export const roomOf = (sessionId: string) =>
  db
    .selectFrom('chat_rooms')
    .select('id')
    .where('session_id', '=', sessionId)
    .executeTakeFirstOrThrow();
