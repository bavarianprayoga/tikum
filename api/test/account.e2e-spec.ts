import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { StorageClient } from '@supabase/storage-js';
import { Kysely, sql } from 'kysely';
import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AppModule } from '../src/app.module.js';
import { setupApp } from '../src/app.setup.js';
import type { Database } from '../src/database/executor.js';

const SUPABASE_URL = process.env.SUPABASE_URL!;
const SECRET_KEY = process.env.SUPABASE_SECRET_KEY!;
// Not a real Kemendagri code, so it can't collide with imported districts.
const DISTRICT = {
  code: '99.99.01',
  name: 'Kecamatan Uji',
  city: 'Kota Uji',
  city_label: 'Test City',
};
const storage = new StorageClient(`${SUPABASE_URL}/storage/v1`, {
  apikey: SECRET_KEY,
});

interface TestUser {
  id: string;
  email: string;
  token: string;
}

/** Creates a confirmed user through the Auth admin API and signs it in. */
async function signUp(): Promise<TestUser> {
  const email = `e2e-${randomUUID()}@example.com`;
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
  const users: TestUser[] = [];

  async function user(): Promise<TestUser> {
    const created = await signUp();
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
    await app.init();
    db = app.get(Kysely);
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
        text_size: 'default',
        theme: 'dark',
        message_permission: 'everyone',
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
      await as(second)
        .post('/v1/me', { username: username.toUpperCase(), name: 'Second' })
        .expect(409)
        .expect(({ body }) => expect(body.code).toBe('USERNAME_TAKEN'));
      await as(second).get('/v1/me').expect(404);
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
          theme: 'system',
          interest_category_ids: [4],
        })
        .expect(200);
      expect(body).toMatchObject({
        username: `p${caller.id.slice(0, 8)}`,
        name: 'After',
        home_district: null,
        theme: 'system',
        interests: [{ id: 4, name: 'Food & Drinks', slug: 'food_drinks' }],
      });

      await as(caller)
        .patch('/v1/me', { interest_category_ids: [] })
        .expect(200)
        .expect(({ body }) => expect(body.interests).toEqual([]));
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
    it('lists the 8 defaults, updates one pair and rejects unsupported pairs', async () => {
      const caller = await onboarded();
      const defaults = [
        { channel: 'push', type: 'session_updates', is_enabled: true },
        { channel: 'email', type: 'session_updates', is_enabled: true },
        { channel: 'push', type: 'reminders', is_enabled: true },
        { channel: 'email', type: 'reminders', is_enabled: false },
        { channel: 'push', type: 'invitations', is_enabled: true },
        { channel: 'email', type: 'invitations', is_enabled: true },
        { channel: 'push', type: 'messages', is_enabled: true },
        { channel: 'push', type: 'recommendations', is_enabled: false },
      ];
      await as(caller)
        .get('/v1/me/notification-settings')
        .expect(200, { items: defaults });

      await as(caller)
        .put('/v1/me/notification-settings', {
          items: [{ channel: 'email', type: 'reminders', is_enabled: true }],
        })
        .expect(200, {
          items: defaults.map((s) =>
            s.channel === 'email' && s.type === 'reminders'
              ? { ...s, is_enabled: true }
              : s,
          ),
        });

      await as(caller)
        .put('/v1/me/notification-settings', {
          items: [{ channel: 'email', type: 'messages', is_enabled: true }],
        })
        .expect(400)
        .expect(({ body }) => expect(body.code).toBe('CHANNEL_NOT_SUPPORTED'));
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
  });
});
