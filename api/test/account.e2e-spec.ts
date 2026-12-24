import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { StorageClient } from '@supabase/storage-js';
import { Kysely, sql, type Transaction } from 'kysely';
import { randomBytes, randomUUID } from 'node:crypto';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AppModule } from '../src/app.module.js';
import { setupApp } from '../src/app.setup.js';
import { ResponseSchemaInterceptor } from './response-schema.interceptor.js';
import type { Database } from '../src/database/executor.js';
import { AuthAdmin } from '../src/users/domain/auth-admin.js';

const SUPABASE_URL = process.env.SUPABASE_URL!;
const SECRET_KEY = process.env.SUPABASE_SECRET_KEY!;
// Not a real Kemendagri code, so it can't collide with imported districts.
const DISTRICT = {
  code: '99.99.01',
  name: 'Kecamatan Uji',
  city: 'Kota Uji',
  city_label: 'Test City',
};
const HOUR = 60 * 60 * 1000;
const PIN = { lat: -6.2722, lng: 106.7183 };
const storage = new StorageClient(`${SUPABASE_URL}/storage/v1`, {
  apikey: SECRET_KEY,
});

interface TestUser {
  id: string;
  email: string;
  token: string;
}

/** Creates a confirmed user through the Auth admin API and signs it in. */
async function signUp(
  email = `e2e-${randomUUID()}@example.com`,
): Promise<TestUser> {
  const password = `pw-${randomUUID()}`;
  const headers = { apikey: SECRET_KEY, 'content-type': 'application/json' };
  const created = await fetch(`${SUPABASE_URL}/auth/v1/admin/users`, {
    method: 'POST',
    headers,
    body: JSON.stringify({ email, password, email_confirm: true }),
  }).then((r) => r.json() as Promise<{ id: string }>);
  const session = await fetch(
    `${SUPABASE_URL}/auth/v1/token?grant_type=password`,
    { method: 'POST', headers, body: JSON.stringify({ email, password }) },
  ).then((r) => r.json() as Promise<{ access_token: string }>);
  return { id: created.id, email, token: session.access_token };
}

describe('Account (e2e)', () => {
  let app: INestApplication<App>;
  let db: Kysely<Database>;
  let nearArea: number;
  const users: TestUser[] = [];
  // POST /sessions asks Google for the pin's area; no test calls Google.

  async function user(email?: string): Promise<TestUser> {
    const created = await signUp(email);
    users.push(created);
    return created;
  }

  function as(caller: TestUser) {
    const agent = request(app.getHttpServer());
    const auth = { Authorization: `Bearer ${caller.token}` };
    return {
      get: (url: string) => agent.get(url).set(auth),
      post: (url: string, body?: object) =>
        agent.post(url).set(auth).send(body),
      patch: (url: string, body: object) =>
        agent.patch(url).set(auth).send(body),
      put: (url: string, body: object) => agent.put(url).set(auth).send(body),
      delete: (url: string) => agent.delete(url).set(auth),
    };
  }

  /** A caller who finished onboarding. */
  async function onboarded(): Promise<TestUser> {
    const caller = await user();
    await as(caller)
      .post('/v1/me', { username: `u${caller.id.slice(0, 8)}`, name: 'Test' })
      .expect(201);
    return caller;
  }

  /** A published session starting in 3 days, `open` unless `privacy` says otherwise. */
  async function publish(host: TestUser, privacy = 'open'): Promise<string> {
    const start = new Date(Date.now() + 72 * HOUR);
    start.setUTCMinutes(0, 0, 0);
    const { body } = await as(host)
      .post('/v1/sessions', {
        status: 'open',
        name: 'Badminton Doubles',
        category_id: 1,
        start_time: start.toISOString(),
        end_time: new Date(start.getTime() + 2 * HOUR).toISOString(),
        place_name: 'GOR Bintaro',
        address: 'Jl. Bintaro Utama 3A',
        location: PIN,
        area_id: nearArea,
        fee_type: 'free',
        min_participants: 2,
        max_participants: 10,
        privacy,
        auto_cancel: false,
      })
      .expect(201);
    return body.id as string;
  }

  /**
   * Holds the lock `DELETE /me` takes on the user's profile in a transaction
   * on another connection, starts `send`, waits until it's blocked on that
   * transaction, then runs `change` in it and commits. `send`'s response.
   */
  async function behindProfileLock(
    userId: string,
    send: () => request.Test,
    change: (trx: Transaction<Database>) => Promise<unknown>,
  ): Promise<request.Response> {
    let response!: Promise<request.Response>;
    await db.transaction().execute(async (trx) => {
      await trx
        .selectFrom('profiles')
        .select('id')
        .where('id', '=', userId)
        .forNoKeyUpdate()
        .execute();
      const { rows } = await sql<{
        pid: number;
      }>`select pg_backend_pid() as pid`.execute(trx);
      response = send().then((r) => r);
      await vi.waitFor(async () => {
        const { rows: waiting } =
          await sql`select 1 from pg_stat_activity where ${rows[0].pid} = any(pg_blocking_pids(pid))`.execute(
            db,
          );
        expect(waiting).toHaveLength(1);
      });
      await change(trx);
    });
    return response;
  }

  /**
   * Holds the session's row lock on another connection, starts `sends` one
   * by one, each once the ones before it wait behind that lock, directly or
   * for each other, then lets go. Their responses, in the order sent.
   */
  async function behindSessionLock(
    sessionId: string,
    sends: (() => request.Test)[],
  ): Promise<request.Response[]> {
    const responses: Promise<request.Response>[] = [];
    await db.transaction().execute(async (trx) => {
      await trx
        .selectFrom('sessions')
        .select('id')
        .where('id', '=', sessionId)
        .forUpdate()
        .execute();
      const { rows } = await sql<{
        pid: number;
      }>`select pg_backend_pid() as pid`.execute(trx);
      for (const send of sends) {
        responses.push(send().then((r) => r));
        await vi.waitFor(async () => {
          const { rows: waiting } = await sql`with recursive waiting as (
              select pid from pg_stat_activity
              where ${rows[0].pid} = any(pg_blocking_pids(pid))
              union
              select a.pid from pg_stat_activity a
              join waiting w on w.pid = any(pg_blocking_pids(a.pid))
            ) select pid from waiting`.execute(db);
          expect(waiting).toHaveLength(responses.length);
        });
      }
    });
    return Promise.all(responses);
  }

  /**
   * What the user still has in upcoming sessions, which `DELETE /me` leaves:
   * `joined` participations, requests, pending invitations and chats.
   */
  async function leftOf(user: TestUser): Promise<number> {
    const { rows } = await sql<{ n: number }>`select count(*)::int as n from (
        select session_id from participations
        where user_id = ${user.id} and status = 'joined'
        union all
        select session_id from join_requests where user_id = ${user.id}
        union all
        select session_id from invitations
        where user_id = ${user.id} and status = 'pending'
        union all
        select r.session_id from chat_members m
        join chat_rooms r on r.id = m.chat_room_id
        where m.user_id = ${user.id}
      ) l join sessions s on s.id = l.session_id
      where s.status in ('open', 'confirmed')`.execute(db);
    return rows[0].n;
  }

  async function uploadAvatar(caller: TestUser): Promise<string> {
    const { body } = await as(caller)
      .post('/v1/uploads', { purpose: 'avatar', content_type: 'image/png' })
      .expect(201);
    const { error } = await storage
      .from(body.bucket)
      .uploadToSignedUrl(
        body.path,
        body.token,
        new Blob([new Uint8Array(8)], { type: 'image/png' }),
        {
          contentType: 'image/png',
        },
      );
    expect(error).toBeNull();
    return body.path;
  }

  beforeAll(async () => {
    const moduleFixture = await Test.createTestingModule({
      imports: [AppModule],
    }).compile();
    app = moduleFixture.createNestApplication();
    setupApp(app);
    app.useGlobalInterceptors(new ResponseSchemaInterceptor());
    await app.init();
    db = app.get(Kysely);
    nearArea = await db
      .selectFrom('areas')
      .select('id')
      .where('code', '=', '36.74.03.1004')
      .executeTakeFirstOrThrow()
      .then((a) => a.id);
    await db
      .insertInto('districts')
      .values({
        ...DISTRICT,
        city_type: 'kota',
        center: sql<string>`extensions.st_point(106.72, -6.27, 4326)::extensions.geography`,
      })
      .onConflict((oc) => oc.doNothing())
      .execute();
  });

  afterAll(async () => {
    const ids = users.map((u) => u.id);
    const { data: avatars } = await Promise.all(
      ids.map((id) => storage.from('avatars').list(id)),
    ).then((lists) => ({
      data: lists.flatMap((l, i) =>
        (l.data ?? []).map((f) => `${ids[i]}/${f.name}`),
      ),
    }));
    if (avatars.length) await storage.from('avatars').remove(avatars);
    const sessions = (
      await db
        .selectFrom('sessions')
        .select('id')
        .where('host_id', 'in', ids)
        .execute()
    ).map((s) => s.id);
    await db
      .deleteFrom('notifications')
      .where((eb) =>
        eb.or([
          eb('user_id', 'in', ids),
          eb('actor_id', 'in', ids),
          ...(sessions.length ? [eb('session_id', 'in', sessions)] : []),
        ]),
      )
      .execute();
    if (sessions.length) {
      await sql`delete from pgboss.job where data->>'session_id' in (${sql.join(sessions)})`.execute(
        db,
      );
      const rooms = db
        .selectFrom('chat_rooms')
        .select('id')
        .where('session_id', 'in', sessions);
      await db
        .deleteFrom('messages')
        .where('chat_room_id', 'in', rooms)
        .execute();
      await db
        .deleteFrom('chat_rooms')
        .where('session_id', 'in', sessions)
        .execute();
      for (const table of [
        'participations',
        'join_requests',
        'invitations',
      ] as const)
        await db
          .deleteFrom(table)
          .where('session_id', 'in', sessions)
          .execute();
      await db.deleteFrom('sessions').where('id', 'in', sessions).execute();
    }
    const rooms = db
      .selectFrom('chat_rooms')
      .select('id')
      .where('created_by', 'in', ids);
    await db
      .deleteFrom('messages')
      .where('chat_room_id', 'in', rooms)
      .execute();
    await db.deleteFrom('chat_rooms').where('created_by', 'in', ids).execute();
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
    // notification_settings restricts the cascade from auth.users → profiles.
    await db
      .deleteFrom('notification_settings')
      .where('user_id', 'in', ids)
      .execute();
    for (const id of ids)
      await fetch(`${SUPABASE_URL}/auth/v1/admin/users/${id}`, {
        method: 'DELETE',
        headers: { apikey: SECRET_KEY },
      });
    await db
      .deleteFrom('districts')
      .where('code', '=', DISTRICT.code)
      .execute();
    await app.close();
  });

  describe('authentication and profile guard', () => {
    it('answers 401 UNAUTHENTICATED without a token or with a bad one', async () => {
      const server = request(app.getHttpServer());
      await server
        .get('/v1/me/notification-settings')
        .expect(401)
        .expect(({ body }) => expect(body.code).toBe('UNAUTHENTICATED'));
      await server
        .get('/v1/me/notification-settings')
        .set('Authorization', 'Bearer not-a-jwt')
        .expect(401)
        .expect(({ body }) => expect(body.code).toBe('UNAUTHENTICATED'));
    });

    it('answers 404 PROFILE_NOT_FOUND from GET /me and 403 PROFILE_REQUIRED elsewhere before onboarding', async () => {
      const caller = await user();
      await as(caller)
        .get('/v1/me')
        .expect(404)
        .expect(({ body }) => expect(body.code).toBe('PROFILE_NOT_FOUND'));
      await as(caller)
        .patch('/v1/me', { name: 'X' })
        .expect(403)
        .expect(({ body }) => expect(body.code).toBe('PROFILE_REQUIRED'));
    });

    it('serves GET /categories without a profile', async () => {
      const caller = await user();
      const { body, headers } = await as(caller)
        .get('/v1/categories')
        .expect(200);
      expect(body.items).toHaveLength(7);
      expect(body.items[0]).toEqual({ id: 1, name: 'Sports', slug: 'sports' });
      expect(headers['cache-control']).toBe('private, max-age=86400');
    });

    it('answers 401 UNAUTHENTICATED for a deleted profile, also on GET /me', async () => {
      const caller = await onboarded();
      await db
        .updateTable('profiles')
        .set({ deleted_at: new Date() })
        .where('id', '=', caller.id)
        .execute();
      await as(caller).get('/v1/me').expect(401);
      await as(caller).get('/v1/me/notification-settings').expect(401);
    });
  });

  describe('POST /me', () => {
    it('creates the profile with the defaults and answers 409 PROFILE_EXISTS on a repeat', async () => {
      const caller = await user();
      const username = `Alvin${caller.id.slice(0, 6)}`;
      const body = {
        username,
        name: '  Alvin  ',
        home_district_code: DISTRICT.code,
        interest_category_ids: [2, 1],
      };

      const { body: me } = await as(caller).post('/v1/me', body).expect(201);
      expect(me).toEqual({
        id: caller.id,
        username: username.toLowerCase(),
        name: 'Alvin',
        email: caller.email,
        photo_path: null,
        photo_url: null,
        home_district: DISTRICT,
        message_permission: 'everyone',
        friends_visibility: 'friends',
        last_seen_visibility: 'everyone',
        interests: [
          { id: 1, name: 'Sports', slug: 'sports' },
          { id: 2, name: 'Games', slug: 'games' },
        ],
        created_at: expect.stringMatching(/^\d{4}-\d\d-\d\dT.*\.\d{3}Z$/),
        hosted_count: 0,
        attended_count: 0,
        attendance_recorded_count: 0,
        friends_count: 0,
        unread_notification_count: 0,
        unread_chat_count: 0,
        message_request_count: 0,
      });
      await as(caller).get('/v1/me').expect(200, me);

      await as(caller)
        .post('/v1/me', body)
        .expect(409)
        .expect(({ body }) => expect(body.code).toBe('PROFILE_EXISTS'));
    });

    it('answers 409 USERNAME_TAKEN for a username in use in another case', async () => {
      const first = await user();
      const username = `taken${first.id.slice(0, 6)}`;
      await as(first).post('/v1/me', { username, name: 'First' }).expect(201);

      const second = await user();
      const { body } = await as(second)
        .post('/v1/me', { username: username.toUpperCase(), name: 'Second' })
        .expect(409);
      expect(body.code).toBe('USERNAME_TAKEN');
      await as(second).get('/v1/me').expect(404);

      // The suggestion is the username plus digits, and free: it creates.
      expect(body.suggestion).toMatch(new RegExp(`^${username}\\d{2,4}$`));
      await as(second)
        .post('/v1/me', { username: body.suggestion, name: 'Second' })
        .expect(201);
    });

    it.each([
      ['an unknown key', { max_participant: 3 }, []],
      [
        'an unknown district',
        { home_district_code: '99.99.99' },
        ['home_district_code'],
      ],
      [
        'an unknown category',
        { interest_category_ids: [1, 999] },
        ['interest_category_ids'],
      ],
      [
        'duplicate categories',
        { interest_category_ids: [1, 1] },
        ['interest_category_ids'],
      ],
      ['a malformed username', { username: '_alvin' }, ['username']],
      // Zero-width space, Hangul filler and braille blank: `trim` keeps them.
      ['an invisible name', { name: '\u200b\u3164\u2800' }, ['name']],
    ])('answers 400 VALIDATION_FAILED for %s', async (_case, extra, path) => {
      const caller = await user();
      await as(caller)
        .post('/v1/me', {
          username: `v${caller.id.slice(0, 8)}`,
          name: 'V',
          ...extra,
        })
        .expect(400)
        .expect(({ body }) => {
          expect(body.code).toBe('VALIDATION_FAILED');
          expect(body.issues).toContainEqual(expect.objectContaining({ path }));
        });
      await as(caller).get('/v1/me').expect(404);
    });
  });

  describe('PATCH /me', () => {
    it('changes only the sent fields, clears null ones and replaces the interests', async () => {
      const caller = await user();
      await as(caller)
        .post('/v1/me', {
          username: `p${caller.id.slice(0, 8)}`,
          name: 'Before',
          home_district_code: DISTRICT.code,
          interest_category_ids: [1, 2],
        })
        .expect(201);

      const { body } = await as(caller)
        .patch('/v1/me', {
          name: 'After',
          home_district_code: null,
          message_permission: 'friends',
          friends_visibility: 'nobody',
          last_seen_visibility: 'friends',
          interest_category_ids: [4],
        })
        .expect(200);
      expect(body).toMatchObject({
        username: `p${caller.id.slice(0, 8)}`,
        name: 'After',
        home_district: null,
        message_permission: 'friends',
        friends_visibility: 'nobody',
        last_seen_visibility: 'friends',
        interests: [{ id: 4, name: 'Food & Drinks', slug: 'food_drinks' }],
      });

      await as(caller)
        .patch('/v1/me', { interest_category_ids: [] })
        .expect(200)
        .expect(({ body }) => expect(body.interests).toEqual([]));
    });

    it('keeps the interests a PATCH /me it waited for committed', async () => {
      const caller = await onboarded();
      // ProfileGuard doesn't wait for the row lock when last_seen_at is fresh.
      await db
        .updateTable('profiles')
        .set({ last_seen_at: new Date() })
        .where('id', '=', caller.id)
        .execute();
      const { status, body } = await behindProfileLock(
        caller.id,
        () => as(caller).patch('/v1/me', { name: 'Renamed' }),
        (trx) =>
          trx
            .insertInto('user_interests')
            .values({ user_id: caller.id, category_id: 4 })
            .execute(),
      );
      expect(status).toBe(200);
      expect(body).toMatchObject({
        name: 'Renamed',
        interests: [{ id: 4, name: 'Food & Drinks', slug: 'food_drinks' }],
      });
    });

    it('records any request as activity in last_seen_at, at most once a minute', async () => {
      const caller = await onboarded();
      const setSeen = (at: ReturnType<typeof sql<Date>>) =>
        db
          .updateTable('profiles')
          .set({ last_seen_at: at })
          .where('id', '=', caller.id)
          .execute();
      const seen = () =>
        db
          .selectFrom('profiles')
          .select(
            sql<boolean>`last_seen_at > now() - interval '5 seconds'`.as('now'),
          )
          .where('id', '=', caller.id)
          .executeTakeFirstOrThrow()
          .then((r) => r.now);

      await setSeen(sql`now() - interval '61 seconds'`);
      await as(caller).get('/v1/chats').expect(200);
      expect(await seen()).toBe(true);

      await setSeen(sql`now() - interval '30 seconds'`);
      await as(caller).get('/v1/chats').expect(200);
      expect(await seen()).toBe(false);
    });

    it('answers 400 VALIDATION_FAILED for an unknown key such as language', async () => {
      const caller = await onboarded();
      await as(caller)
        .patch('/v1/me', { language: 'en' })
        .expect(400)
        .expect(({ body }) => expect(body.code).toBe('VALIDATION_FAILED'));
    });

    it('answers 400 INVALID_FILE_PATH for another user’s avatar or a missing object', async () => {
      const owner = await onboarded();
      const caller = await onboarded();
      const foreign = await uploadAvatar(owner);

      for (const photo_path of [
        foreign,
        `${caller.id}/${randomUUID()}.png`,
        `${caller.id}/../${foreign}`,
      ])
        await as(caller)
          .patch('/v1/me', { photo_path })
          .expect(400)
          .expect(({ body }) => expect(body.code).toBe('INVALID_FILE_PATH'));
    });

    it('sets an uploaded avatar, returns its public URL and deletes the replaced one', async () => {
      const caller = await onboarded();
      const first = await uploadAvatar(caller);

      const { body } = await as(caller)
        .patch('/v1/me', { photo_path: first })
        .expect(200);
      expect(body.photo_path).toBe(first);
      expect(body.photo_url).toBe(
        `${SUPABASE_URL}/storage/v1/object/public/avatars/${first}`,
      );
      expect((await fetch(body.photo_url)).status).toBe(200);

      const second = await uploadAvatar(caller);
      await as(caller).patch('/v1/me', { photo_path: second }).expect(200);
      await expect(
        storage.from('avatars').exists(first),
      ).resolves.toMatchObject({
        data: false,
      });

      await as(caller)
        .patch('/v1/me', { photo_path: null })
        .expect(200)
        .expect(({ body }) =>
          expect(body).toMatchObject({ photo_path: null, photo_url: null }),
        );
      await expect(
        storage.from('avatars').exists(second),
      ).resolves.toMatchObject({
        data: false,
      });
    });
  });

  describe('POST /uploads', () => {
    it('answers 400 VALIDATION_FAILED for unsupported types and missing extra fields', async () => {
      const caller = await onboarded();
      await as(caller)
        .post('/v1/uploads', { purpose: 'avatar', content_type: 'video/mp4' })
        .expect(400);
      await as(caller)
        .post('/v1/uploads', {
          purpose: 'chat_media',
          content_type: 'image/png',
        })
        .expect(400);
    });
  });

  describe('notification settings', () => {
    it('lists the 5 defaults, updates one type and rejects a channel', async () => {
      const caller = await onboarded();
      const defaults = [
        { type: 'session_updates', is_enabled: true },
        { type: 'reminders', is_enabled: true },
        { type: 'invitations', is_enabled: true },
        { type: 'messages', is_enabled: true },
        { type: 'recommendations', is_enabled: false },
      ];
      await as(caller)
        .get('/v1/me/notification-settings')
        .expect(200, { items: defaults });

      await as(caller)
        .put('/v1/me/notification-settings', {
          items: [{ type: 'recommendations', is_enabled: true }],
        })
        .expect(200, {
          items: defaults.map((s) =>
            s.type === 'recommendations' ? { ...s, is_enabled: true } : s,
          ),
        });

      await as(caller)
        .put('/v1/me/notification-settings', {
          items: [{ channel: 'push', type: 'messages', is_enabled: false }],
        })
        .expect(400)
        .expect(({ body }) => expect(body.code).toBe('VALIDATION_FAILED'));
    });
  });

  describe('device tokens', () => {
    it('moves a token to the last user who registers it; only the holder removes it', async () => {
      const first = await onboarded();
      const second = await onboarded();
      const token = `fcm-${randomUUID()}:APA91b`;
      const holder = () =>
        db
          .selectFrom('device_tokens')
          .select('user_id')
          .where('token', '=', token)
          .execute();

      await as(first).put('/v1/me/device-token', { token }).expect(204);
      await as(second).put('/v1/me/device-token', { token }).expect(204);
      await expect(holder()).resolves.toEqual([{ user_id: second.id }]);

      await as(first)
        .delete(`/v1/me/device-token/${encodeURIComponent(token)}`)
        .expect(204);
      await expect(holder()).resolves.toEqual([{ user_id: second.id }]);

      await as(second)
        .delete(`/v1/me/device-token/${encodeURIComponent(token)}`)
        .expect(204);
      await expect(holder()).resolves.toEqual([]);
      await as(second).delete('/v1/me/device-token/unknown').expect(204);
    });

    it('answers 400 for a token too long for the unique index', async () => {
      await as(await onboarded())
        .put('/v1/me/device-token', {
          token: randomBytes(3000).toString('base64url'),
        })
        .expect(400)
        .expect(({ body }) =>
          expect(body.issues).toEqual([
            expect.objectContaining({ path: ['token'], code: 'too_big' }),
          ]),
        );
    });
  });

  describe('DELETE /me', () => {
    it('cancels hosted sessions, leaves the others, deletes the social rows and anonymises the profile', async () => {
      const caller = await onboarded();
      const guest = await onboarded();
      const otherHost = await onboarded();
      const friend = await onboarded();
      const blocked = await onboarded();
      const username = `u${caller.id.slice(0, 8)}`;

      const photo = await uploadAvatar(caller);
      await as(caller)
        .patch('/v1/me', { photo_path: photo, interest_category_ids: [1] })
        .expect(200);
      await as(caller)
        .put('/v1/me/device-token', { token: `token-${caller.id}` })
        .expect(204);
      await db
        .insertInto('friendships')
        .values({
          requester_id: friend.id,
          addressee_id: caller.id,
          status: 'accepted',
        })
        .execute();
      await db
        .insertInto('blocks')
        .values({ blocker_id: caller.id, blocked_id: blocked.id })
        .execute();

      const hosted = await publish(caller);
      await as(guest).post(`/v1/sessions/${hosted}/join`).expect(200);
      const joined = await publish(otherHost);
      await as(caller).post(`/v1/sessions/${joined}/join`).expect(200);
      const requested = await publish(otherHost, 'request');
      await as(caller).post(`/v1/sessions/${requested}/join`).expect(200);
      const invitedTo = await publish(otherHost);
      await db
        .insertInto('invitations')
        .values({
          session_id: invitedTo,
          user_id: caller.id,
          source: 'friend',
          status: 'pending',
        })
        .execute();

      await as(caller).delete('/v1/me').expect(204);

      // The hosted session is cancelled as the host would, with the reserved reason.
      const cancelled = await as(guest)
        .get(`/v1/sessions/${hosted}`)
        .expect(200);
      expect(cancelled.body).toMatchObject({
        status: 'cancelled',
        cancel_reason: 'account_deleted',
      });
      const hostedRoom = await db
        .selectFrom('chat_rooms')
        .select('id')
        .where('session_id', '=', hosted)
        .executeTakeFirstOrThrow();
      const notices = await db
        .selectFrom('notifications')
        .select(['user_id', 'type', 'content'])
        .where('session_id', 'in', [hosted, joined])
        .where('type', 'in', ['participant_left', 'session_cancelled'])
        .orderBy('type')
        .execute();
      expect(notices).toEqual([
        {
          user_id: otherHost.id,
          type: 'participant_left',
          content: 'Deleted user left Badminton Doubles.',
        },
        {
          user_id: guest.id,
          type: 'session_cancelled',
          content: 'The host cancelled Badminton Doubles.',
        },
      ]);

      // The joined session is left, the request withdrawn, the invitation expired.
      const participations = await db
        .selectFrom('participations')
        .select(['session_id', 'status'])
        .where('user_id', '=', caller.id)
        .where('session_id', '<>', hosted)
        .execute();
      expect(participations).toEqual([{ session_id: joined, status: 'left' }]);
      const requests = await db
        .selectFrom('join_requests')
        .select('session_id')
        .where('user_id', '=', caller.id)
        .execute();
      expect(requests).toEqual([]);
      const invitation = await db
        .selectFrom('invitations')
        .select('status')
        .where('session_id', '=', invitedTo)
        .executeTakeFirstOrThrow();
      expect(invitation.status).toBe('expired');

      // The messages stay, sent by a deleted user.
      const joinedRoom = await db
        .selectFrom('chat_rooms')
        .select('id')
        .where('session_id', '=', joined)
        .executeTakeFirstOrThrow();
      const { body: messages } = await as(otherHost)
        .get(`/v1/chats/${joinedRoom.id}/messages`)
        .expect(200);
      expect(
        messages.items.filter(
          (m: { sender: { id: string } }) => m.sender.id === caller.id,
        ),
      ).toEqual([
        expect.objectContaining({
          event: 'left_session',
          sender: expect.objectContaining({
            name: 'Deleted user',
            photo_url: null,
          }),
        }),
        expect.objectContaining({ event: 'joined_session' }),
      ]);
      const members = await db
        .selectFrom('chat_members')
        .select('chat_room_id')
        .where('user_id', '=', caller.id)
        .execute();
      expect(members).toEqual([{ chat_room_id: hostedRoom.id }]);

      for (const table of [
        'device_tokens',
        'notification_settings',
        'user_interests',
        'notifications',
      ] as const) {
        const rows = await db
          .selectFrom(table)
          .select('user_id')
          .where('user_id', '=', caller.id)
          .execute();
        expect(rows).toEqual([]);
      }
      const social = await db
        .selectFrom('friendships')
        .select('id')
        .where((eb) =>
          eb.or([
            eb('requester_id', '=', caller.id),
            eb('addressee_id', '=', caller.id),
          ]),
        )
        .unionAll(
          db
            .selectFrom('blocks')
            .select('id')
            .where((eb) =>
              eb.or([
                eb('blocker_id', '=', caller.id),
                eb('blocked_id', '=', caller.id),
              ]),
            ),
        )
        .execute();
      expect(social).toEqual([]);

      const profile = await db
        .selectFrom('profiles')
        .select([
          'username',
          'name',
          'photo_path',
          'last_seen_at',
          'deleted_at',
        ])
        .where('id', '=', caller.id)
        .executeTakeFirstOrThrow();
      expect(profile).toEqual({
        username: `deleted-${caller.id.replaceAll('-', '').slice(0, 12)}`,
        name: 'Deleted user',
        photo_path: null,
        last_seen_at: null,
        deleted_at: expect.any(Date),
      });

      // The transaction queued auth-user-delete, whose worker soft-deletes
      // the Auth user; the avatar is removed after the commit.
      await vi.waitFor(
        async () => {
          const { rows: jobs } = await sql<{ state: string }>`
            select state from pgboss.job
            where name = 'auth-user-delete' and data->>'user_id' = ${caller.id}
          `.execute(db);
          expect(jobs).toEqual([{ state: 'completed' }]);
        },
        { timeout: 5_000 },
      );
      const { rows: auth } = await sql<{
        deleted_at: Date | null;
      }>`select deleted_at from auth.users where id = ${caller.id}`.execute(db);
      expect(auth[0].deleted_at).toEqual(expect.any(Date));
      const { data: exists } = await storage.from('avatars').exists(photo);
      expect(exists).toBe(false);
      // A retried job ends: Auth accepts a second soft delete, and a user
      // it no longer has counts as done.
      const authAdmin = app.get(AuthAdmin);
      await expect(
        authAdmin.softDeleteUser(caller.id),
      ).resolves.toBeUndefined();
      await expect(
        authAdmin.softDeleteUser(randomUUID()),
      ).resolves.toBeUndefined();

      // The remaining token stops working, and search no longer finds the user.
      await as(caller)
        .get('/v1/me')
        .expect(401)
        .expect(({ body }) => expect(body.code).toBe('UNAUTHENTICATED'));
      await as(caller).delete('/v1/me').expect(401);
      for (const q of [username, 'Deleted user']) {
        const { body } = await as(friend)
          .get(`/v1/users?q=${encodeURIComponent(q)}`)
          .expect(200);
        expect(body.items).toEqual([]);
      }
    });

    it('takes the name out of the notifications others got, an earlier name too', async () => {
      const caller = await onboarded();
      const other = await onboarded();
      const third = await onboarded();
      const session = await publish(other, 'request');
      await as(caller).post(`/v1/sessions/${session}/join`).expect(200);
      await as(third).post(`/v1/sessions/${session}/join`).expect(200);
      await as(caller).patch('/v1/me', { name: 'Raka left' }).expect(200);
      await as(caller).post('/v1/friends', { user_id: other.id }).expect(201);

      await as(caller).delete('/v1/me').expect(204);

      const contents = async (tab: string) => {
        const { body } = await as(other)
          .get(`/v1/notifications?tab=${tab}`)
          .expect(200);
        return body.items.map((n: { content: string }) => n.content);
      };
      expect(await contents('friends')).toEqual([
        'Deleted user sent you a friend request.',
      ]);
      expect(await contents('sessions')).toEqual([
        'Test asked to join Badminton Doubles.',
        'Deleted user asked to join Badminton Doubles.',
      ]);
    });

    it('frees the username and the email for a new account', async () => {
      const caller = await onboarded();
      const username = `u${caller.id.slice(0, 8)}`;
      await as(caller).delete('/v1/me').expect(204);

      // auth-user-delete runs after the commit; its soft delete obfuscates
      // the email, so the lookup no longer finds the account.
      await vi.waitFor(
        async () => {
          await request(app.getHttpServer())
            .post('/v1/accounts/lookup')
            .send({ email: caller.email })
            .expect(200, { account: 'none' });
        },
        { timeout: 5_000 },
      );
      const next = await user(caller.email);
      await as(next)
        .post('/v1/me', { username, name: 'Next' })
        .expect(201)
        .expect(({ body }) =>
          expect(body).toMatchObject({ username, email: caller.email }),
        );
    });

    it.each([
      [
        'PATCH /me',
        (caller: TestUser) => as(caller).patch('/v1/me', { name: 'Back' }),
      ],
      ['DELETE /me', (caller: TestUser) => as(caller).delete('/v1/me')],
      [
        'POST /sessions/{id}/join',
        (caller: TestUser, session: string) =>
          as(caller).post(`/v1/sessions/${session}/join`),
      ],
    ])(
      'answers 401 to a %s that passed ProfileGuard before a deletion committed',
      async (_route, send) => {
        const session = await publish(await onboarded());
        const caller = await onboarded();
        // ProfileGuard doesn't wait for the row lock when last_seen_at is fresh.
        await db
          .updateTable('profiles')
          .set({ last_seen_at: new Date() })
          .where('id', '=', caller.id)
          .execute();
        let response!: Promise<request.Response>;
        await db.transaction().execute(async (trx) => {
          await trx
            .selectFrom('profiles')
            .select('id')
            .where('id', '=', caller.id)
            .forUpdate()
            .execute();
          const { rows } = await sql<{
            pid: number;
          }>`select pg_backend_pid() as pid`.execute(trx);
          response = send(caller, session).then((r) => r);
          await vi.waitFor(async () => {
            const { rows: waiting } =
              await sql`select 1 from pg_stat_activity where ${rows[0].pid} = any(pg_blocking_pids(pid))`.execute(
                db,
              );
            expect(waiting).toHaveLength(1);
          });
          await trx
            .updateTable('profiles')
            .set({ name: 'Deleted user', deleted_at: new Date() })
            .where('id', '=', caller.id)
            .execute();
        });

        const { status, body } = await response;
        expect(status).toBe(401);
        expect(body.code).toBe('UNAUTHENTICATED');
        const profile = await db
          .selectFrom('profiles')
          .select('name')
          .where('id', '=', caller.id)
          .executeTakeFirstOrThrow();
        expect(profile.name).toBe('Deleted user');
        expect(await leftOf(caller)).toBe(0);
      },
    );
  });

  describe('requests to a user whose DELETE /me commits while they wait', () => {
    const befriend = (a: TestUser, b: TestUser) =>
      db
        .insertInto('friendships')
        .values({
          requester_id: a.id,
          addressee_id: b.id,
          status: 'accepted',
        })
        .execute();

    it.each<
      [
        string,
        (caller: TestUser, target: TestUser) => Promise<() => request.Test>,
        number,
      ]
    >([
      [
        'POST /friends',
        async (caller, target) => () =>
          as(caller).post('/v1/friends', { user_id: target.id }),
        404,
      ],
      [
        'POST /blocks',
        async (caller, target) => () =>
          as(caller).post('/v1/blocks', { user_id: target.id }),
        404,
      ],
      [
        'POST /chats (direct)',
        async (caller, target) => () =>
          as(caller).post('/v1/chats', { type: 'direct', user_id: target.id }),
        404,
      ],
      [
        'POST /chats (group)',
        async (caller, target) => {
          await befriend(caller, target);
          return () =>
            as(caller).post('/v1/chats', {
              type: 'group',
              name: 'Crew',
              member_ids: [target.id],
            });
        },
        403,
      ],
      [
        'POST /chats/{id}/members',
        async (caller, target) => {
          const friend = await onboarded();
          await befriend(caller, friend);
          await befriend(caller, target);
          const { body } = await as(caller)
            .post('/v1/chats', {
              type: 'group',
              name: 'Crew',
              member_ids: [friend.id],
            })
            .expect(201);
          return () =>
            as(caller).post(`/v1/chats/${body.id}/members`, {
              user_ids: [target.id],
            });
        },
        403,
      ],
      [
        'POST /sessions/{id}/invitations',
        async (caller, target) => {
          await befriend(caller, target);
          const id = await publish(caller);
          return () =>
            as(caller).post(`/v1/sessions/${id}/invitations`, {
              user_ids: [target.id],
            });
        },
        403,
      ],
    ])(
      'answers %s as after the deletion and leaves nothing for the user',
      async (_route, prepare, expected) => {
        const caller = await onboarded();
        const target = await onboarded();
        const send = await prepare(caller, target);
        // As DELETE /me does: anonymise the locked row, drop the friendships.
        const { status, body } = await behindProfileLock(
          target.id,
          send,
          async (trx) => {
            await trx
              .deleteFrom('friendships')
              .where((eb) =>
                eb.or([
                  eb('requester_id', '=', target.id),
                  eb('addressee_id', '=', target.id),
                ]),
              )
              .execute();
            await trx
              .updateTable('profiles')
              .set({ name: 'Deleted user', deleted_at: new Date() })
              .where('id', '=', target.id)
              .execute();
          },
        );
        expect(status).toBe(expected);
        if (expected === 403)
          expect(body).toMatchObject({
            code: 'NOT_FRIENDS',
            user_ids: [target.id],
          });
        const left = await Promise.all(
          (
            [
              ['friendships', 'addressee_id'],
              ['blocks', 'blocked_id'],
              ['chat_members', 'user_id'],
              ['invitations', 'user_id'],
            ] as const
          ).map(([table, column]) =>
            db
              .selectFrom(table)
              .select(sql<number>`count(*)::int`.as('n'))
              .where(column, '=', target.id)
              .executeTakeFirstOrThrow()
              .then((r) => r.n),
          ),
        );
        expect(left).toEqual([0, 0, 0, 0]);
      },
    );
  });

  /**
   * The deletion waits for the session behind a request that writes to it,
   * or the request waits behind the deletion. Either way both end, without a
   * deadlock, and the deleted account is out of the session.
   */
  describe('DELETE /me at the same time as a request to a session the user is in', () => {
    const remove = (user: TestUser) => () => as(user).delete('/v1/me');

    async function requested(host: TestUser, user: TestUser) {
      const id = await publish(host, 'request');
      await as(user).post(`/v1/sessions/${id}/join`).expect(200);
      return id;
    }

    async function joined(host: TestUser, user: TestUser) {
      const id = await publish(host);
      await as(user).post(`/v1/sessions/${id}/join`).expect(200);
      return id;
    }

    async function invited(host: TestUser, user: TestUser) {
      const id = await publish(host);
      await db
        .insertInto('invitations')
        .values({
          session_id: id,
          user_id: user.id,
          source: 'friend',
          status: 'pending',
        })
        .execute();
      return id;
    }

    const approve = (host: TestUser, user: TestUser, id: string) => () =>
      as(host).patch(`/v1/sessions/${id}/participants/${user.id}`, {
        status: 'joined',
      });
    const join = (_host: TestUser, user: TestUser, id: string) => () =>
      as(user).post(`/v1/sessions/${id}/join`);
    const cancel = (host: TestUser, _user: TestUser, id: string) => () =>
      as(host).post(`/v1/sessions/${id}/cancel`, { reason: 'Rain' });
    const reschedule = (host: TestUser, _user: TestUser, id: string) => () =>
      as(host).post(`/v1/sessions/${id}/reschedule`, {
        start_time: new Date(Date.now() + 96 * HOUR).toISOString(),
        end_time: new Date(Date.now() + 98 * HOUR).toISOString(),
      });

    it.each([
      ['the host approving', requested, approve, 200],
      ['the user joining', (host: TestUser) => publish(host), join, 200],
      ['the user joining with an invitation', invited, join, 200],
      ['the host cancelling', joined, cancel, 200],
      ['the host rescheduling', joined, reschedule, 201],
    ] as const)('%s before it', async (_what, prepare, action, expected) => {
      const host = await onboarded();
      const user = await onboarded();
      const id = await prepare(host, user);
      const responses = await behindSessionLock(id, [
        action(host, user, id),
        remove(user),
      ]);
      expect(responses.map((r) => r.status)).toEqual([expected, 204]);
      expect(await leftOf(user)).toBe(0);
    });

    // The deletion waits only for sessions the user is in already.
    it.each([
      ['the host approving', requested, approve, 404],
      ['the host cancelling', joined, cancel, 200],
      ['the host rescheduling', joined, reschedule, 201],
    ] as const)('%s after it', async (_what, prepare, action, expected) => {
      const host = await onboarded();
      const user = await onboarded();
      const id = await prepare(host, user);
      const responses = await behindSessionLock(id, [
        remove(user),
        action(host, user, id),
      ]);
      expect(responses.map((r) => r.status)).toEqual([204, expected]);
      expect(await leftOf(user)).toBe(0);
    });

    it('refuses a join that waited for a suspension', async () => {
      const id = await publish(await onboarded());
      const user = await onboarded();
      const { status, body } = await behindProfileLock(
        user.id,
        () => as(user).post(`/v1/sessions/${id}/join`),
        (trx) =>
          trx
            .updateTable('profiles')
            .set({ suspended_until: new Date(Date.now() + 24 * HOUR) })
            .where('id', '=', user.id)
            .execute(),
      );
      expect(status).toBe(403);
      expect(body.code).toBe('ACCOUNT_SUSPENDED');
      expect(await leftOf(user)).toBe(0);
    });
  });

  // Last in the file: the rate limit test uses up this address's requests.
  describe('POST /accounts/lookup', () => {
    /**
     * An Auth user made through the admin API, deleted after the file. The
     * admin API gives every user a password, so `withoutPassword` clears it
     * as a Google sign-up leaves it.
     */
    async function authUser(
      confirmed: boolean,
      withoutPassword = false,
    ): Promise<string> {
      const email = `e2e-${randomUUID()}@example.com`;
      const { id } = await fetch(`${SUPABASE_URL}/auth/v1/admin/users`, {
        method: 'POST',
        headers: { apikey: SECRET_KEY, 'content-type': 'application/json' },
        body: JSON.stringify({
          email,
          password: `pw-${randomUUID()}`,
          email_confirm: confirmed,
        }),
      }).then((r) => r.json() as Promise<{ id: string }>);
      users.push({ id, email, token: '' });
      if (withoutPassword)
        await sql`update auth.users set encrypted_password = '' where id = ${id}`.execute(
          db,
        );
      return email;
    }

    const lookup = (email: string) =>
      request(app.getHttpServer()).post('/v1/accounts/lookup').send({ email });

    it('tells a password account, a Google-only one and none apart, without a token', async () => {
      const password = await authUser(true);
      const google = await authUser(true, true);
      const unconfirmed = await authUser(false);

      await lookup(` ${password.toUpperCase()} `)
        .expect(200)
        .expect(({ body }) => expect(body).toEqual({ account: 'password' }));
      await lookup(google)
        .expect(200)
        .expect(({ body }) => expect(body).toEqual({ account: 'google' }));
      // Signing up again sends the code to the same address.
      await lookup(unconfirmed)
        .expect(200)
        .expect(({ body }) => expect(body).toEqual({ account: 'none' }));
      await lookup('not-an-email')
        .expect(400)
        .expect(({ body }) => expect(body.code).toBe('VALIDATION_FAILED'));
    });

    it('answers 429 TOO_MANY_REQUESTS after 30 requests a minute from one address', async () => {
      const email = `e2e-${randomUUID()}@example.com`;
      const statuses: number[] = [];
      for (let i = 0; i < 31; i++) statuses.push((await lookup(email)).status);
      expect(statuses).toContain(429);
      await lookup(email)
        .expect(429)
        .expect(({ body }) => expect(body.code).toBe('TOO_MANY_REQUESTS'));
    });
  });
});
