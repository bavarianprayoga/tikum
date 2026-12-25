import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { StorageClient } from '@supabase/storage-js';
import { Kysely, sql, type Updateable } from 'kysely';
import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AppModule } from '../src/app.module.js';
import { setupApp } from '../src/app.setup.js';
import { ResponseSchemaInterceptor } from './response-schema.interceptor.js';
import { AreaRepository } from '../src/reference/data/area.repository.js';
import type { Database } from '../src/database/executor.js';
import { SessionJobsService } from '../src/sessions/session-jobs.service.js';

const SUPABASE_URL = process.env.SUPABASE_URL!;
const SECRET_KEY = process.env.SUPABASE_SECRET_KEY!;
const storage = new StorageClient(`${SUPABASE_URL}/storage/v1`, {
  apikey: SECRET_KEY,
});
const HOUR = 60 * 60 * 1000;
// The contract's example pin in Pondok Aren. Pondok Jaya (seed code
// 36.74.03.1004) is the nearest area; Ciater in Serpong (36.74.01.1001) isn't
// among the 6 nearest.
const PIN = { lat: -6.2722, lng: 106.7183 };

interface TestUser {
  id: string;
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
  return { id: created.id, token: session.access_token };
}

describe('Sessions (e2e)', () => {
  let app: INestApplication<App>;
  let db: Kysely<Database>;
  let jobs: SessionJobsService;
  let nearArea: number;
  let farArea: number;
  const users: TestUser[] = [];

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

  async function onboarded(): Promise<TestUser> {
    const caller = await signUp();
    users.push(caller);
    await as(caller)
      .post('/v1/me', { username: `s${caller.id.slice(0, 8)}`, name: 'Test' })
      .expect(201);
    return caller;
  }

  /** The contract's example body, starting in 3 days. */
  function body(overrides: object = {}) {
    const start = new Date(Date.now() + 72 * HOUR);
    start.setUTCMinutes(0, 0, 0);
    return {
      status: 'open',
      name: 'Badminton Doubles',
      description: 'Friendly doubles, all levels welcome.',
      category_id: 1,
      custom_category: null,
      start_time: start.toISOString(),
      end_time: new Date(start.getTime() + 2 * HOUR).toISOString(),
      confirmation_deadline: null,
      place_id: 'ChIJexample',
      place_name: 'GOR Bintaro',
      address:
        'Jl. Bintaro Utama 3A, Pondok Karya, Pondok Aren, Tangerang Selatan',
      location: PIN,
      location_note: 'Court 3',
      area_id: nearArea,
      fee_type: 'split_total',
      fee_amount: 500000,
      min_participants: 5,
      max_participants: 10,
      reserved_slots: 0,
      privacy: 'request',
      auto_cancel: false,
      ...overrides,
    };
  }

  async function create(host: TestUser, overrides: object = {}) {
    const { body: session } = await as(host)
      .post('/v1/sessions', body(overrides))
      .expect(201);
    return session as { id: string; [key: string]: unknown };
  }

  async function uploadCover(host: TestUser, sessionId: string) {
    const { body: upload } = await as(host)
      .post('/v1/uploads', {
        purpose: 'session_cover',
        content_type: 'image/png',
        session_id: sessionId,
      })
      .expect(201);
    expect(upload.bucket).toBe('session-covers');
    expect(upload.path).toMatch(
      new RegExp(`^${sessionId}/[0-9a-f-]{36}\\.png$`),
    );
    const { error } = await storage
      .from(upload.bucket)
      .uploadToSignedUrl(
        upload.path,
        upload.token,
        new Blob([new Uint8Array(8)], { type: 'image/png' }),
        { contentType: 'image/png' },
      );
    expect(error).toBeNull();
    return upload.path as string;
  }

  const coverExists = async (path: string) =>
    (await storage.from('session-covers').exists(path)).data;

  async function participate(sessionId: string, user: TestUser) {
    await db
      .insertInto('participations')
      .values({
        session_id: sessionId,
        user_id: user.id,
        status: 'joined',
        joined_at: new Date(),
      })
      .execute();
  }

  async function askToJoin(
    sessionId: string,
    user: TestUser,
    status: 'pending' | 'rejected' = 'pending',
    requestedAt = new Date(),
  ) {
    await db
      .insertInto('join_requests')
      .values({
        session_id: sessionId,
        user_id: user.id,
        status,
        requested_at: requestedAt,
      })
      .execute();
  }

  const joinRequestsOf = (sessionId: string) =>
    db
      .selectFrom('join_requests')
      .select(['user_id', 'status'])
      .where('session_id', '=', sessionId)
      .execute();

  // session_recommended is left out: publishing sends it to whoever lives
  // near PIN with the interest, including other files' users
  // (notifications.e2e-spec.ts tests it on its own).
  const notificationsOf = (sessionId: string) =>
    db
      .selectFrom('notifications')
      .select(['user_id', 'actor_id', 'type', 'content'])
      .where('session_id', '=', sessionId)
      .where('type', '<>', 'session_recommended')
      .orderBy('type')
      .orderBy('user_id')
      .execute();

  const sessionJobs = (sessionId: string) =>
    sql<{ name: string; singleton_key: string; start_after: Date }>`
      select name, singleton_key, start_after from pgboss.job
      where data->>'session_id' = ${sessionId} order by name, singleton_key
    `
      .execute(db)
      .then((result) => result.rows);

  /** The `notification-delivery` jobs of the session's notifications, by notification id. */
  const deliveryJobs = (sessionId: string) =>
    sql<{ notification_id: string }>`
      select j.data->>'notification_id' as notification_id from pgboss.job j
      join notifications n on n.id::text = j.data->>'notification_id'
      where j.name = 'notification-delivery' and n.session_id = ${sessionId}
    `
      .execute(db)
      .then((result) => result.rows.map((r) => r.notification_id).sort());

  const notificationIds = (sessionId: string) =>
    db
      .selectFrom('notifications')
      .select('id')
      .where('session_id', '=', sessionId)
      .execute()
      .then((rows) => rows.map((r) => r.id).sort());

  const statusOf = (sessionId: string) =>
    db
      .selectFrom('sessions')
      .select(['status', 'cancel_reason'])
      .where('id', '=', sessionId)
      .executeTakeFirstOrThrow();

  beforeAll(async () => {
    const moduleFixture = await Test.createTestingModule({
      imports: [AppModule],
    }).compile();
    app = moduleFixture.createNestApplication();
    setupApp(app);
    app.useGlobalInterceptors(new ResponseSchemaInterceptor());
    await app.init();
    db = app.get(Kysely);
    jobs = app.get(SessionJobsService);
    const area = (code: string) =>
      db
        .selectFrom('areas')
        .select('id')
        .where('code', '=', code)
        .executeTakeFirstOrThrow()
        .then((a) => a.id);
    nearArea = await area('36.74.03.1004');
    farArea = await area('36.74.01.1001');
  });

  afterAll(async () => {
    const ids = users.map((u) => u.id);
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
      await db
        .deleteFrom('participations')
        .where('session_id', 'in', sessions)
        .execute();
      await db
        .deleteFrom('join_requests')
        .where('session_id', 'in', sessions)
        .execute();
      await db
        .deleteFrom('invitations')
        .where('session_id', 'in', sessions)
        .execute();
      await db.deleteFrom('sessions').where('id', 'in', sessions).execute();
      const covers = (
        await Promise.all(
          sessions.map((id) => storage.from('session-covers').list(id)),
        )
      ).flatMap((l, i) =>
        (l.data ?? []).map((f) => `${sessions[i]}/${f.name}`),
      );
      if (covers.length) await storage.from('session-covers').remove(covers);
    }
    await db.deleteFrom('blocks').where('blocker_id', 'in', ids).execute();
    await db
      .deleteFrom('friendships')
      .where((eb) =>
        eb.or([eb('requester_id', 'in', ids), eb('addressee_id', 'in', ids)]),
      )
      .execute();
    await db.deleteFrom('participations').where('user_id', 'in', ids).execute();
    await db.deleteFrom('join_requests').where('user_id', 'in', ids).execute();
    await db
      .deleteFrom('notification_settings')
      .where('user_id', 'in', ids)
      .execute();
    for (const id of ids)
      await fetch(`${SUPABASE_URL}/auth/v1/admin/users/${id}`, {
        method: 'DELETE',
        headers: { apikey: SECRET_KEY },
      });
    await app.close();
  });

  describe('POST /sessions', () => {
    it('publishes with the host joined, the session chat and the host as member', async () => {
      const host = await onboarded();
      const input = body();
      const { body: session } = await as(host)
        .post('/v1/sessions', input)
        .expect(201);

      expect(session).toMatchObject({
        status: 'open',
        name: 'Badminton Doubles',
        category: { id: 1, name: 'Sports', slug: 'sports' },
        start_time: input.start_time,
        // The default for a start 72 h away: 24 h before it.
        confirmation_deadline: new Date(
          new Date(input.start_time).getTime() - 24 * HOUR,
        ).toISOString(),
        location: PIN,
        area: {
          id: nearArea,
          name: 'Pondok Jaya',
          district: 'Pondok Aren',
          district_code: '36.74.03',
          city: 'Tangerang Selatan',
          city_label: 'South Tangerang',
        },
        cover_photo_path: null,
        cover_photo_url: null,
        cancel_reason: null,
        host: { id: host.id, is_friend: false },
        joined_count: 1,
        available_slots: 9,
        fee_per_person: { min: 50000, max: 100000, current: 100000 },
        is_host: true,
        my_participation_status: 'joined',
        my_invitation: null,
        friends_going: [],
        friends_going_count: 0,
        participants_preview: [expect.objectContaining({ id: host.id })],
        chat_room_id: expect.any(String),
        rescheduled_to: null,
        rescheduled_from: null,
        replacement_changes: null,
      });

      await expect(
        db
          .selectFrom('participations')
          .select(['user_id', 'status', 'joined_at'])
          .where('session_id', '=', session.id)
          .execute(),
      ).resolves.toEqual([
        { user_id: host.id, status: 'joined', joined_at: expect.any(Date) },
      ]);
      await expect(
        db
          .selectFrom('chat_rooms')
          .select(['id', 'type', 'created_by'])
          .where('session_id', '=', session.id)
          .execute(),
      ).resolves.toEqual([
        {
          id: session.chat_room_id,
          type: 'session',
          created_by: host.id,
        },
      ]);
      await expect(
        db
          .selectFrom('chat_members')
          .select('user_id')
          .where('chat_room_id', '=', session.chat_room_id)
          .execute(),
      ).resolves.toEqual([{ user_id: host.id }]);
    });

    it('answers 400 VALIDATION_FAILED with every failing rule on its path', async () => {
      const host = await onboarded();
      const { body: error } = await as(host)
        .post(
          '/v1/sessions',
          body({
            name: null,
            category_id: 7,
            start_time: new Date(Date.now() + HOUR / 2).toISOString(),
            end_time: new Date(Date.now() + 2 * HOUR).toISOString(),
            fee_type: 'per_person',
            fee_amount: 500,
            min_participants: 8,
            max_participants: 6,
            reserved_slots: 6,
          }),
        )
        .expect(400);
      expect(error.code).toBe('VALIDATION_FAILED');
      expect(error.issues.map((i: { path: string[] }) => i.path[0])).toEqual([
        'name',
        'custom_category',
        'start_time',
        'fee_amount',
        'min_participants',
        'reserved_slots',
      ]);

      await as(host)
        .post('/v1/sessions', body({ max_participant: 3 }))
        .expect(400)
        .expect(({ body }) =>
          expect(body.issues[0].code).toBe('unrecognized_keys'),
        );

      // `fee_amount` is an `integer` column: a larger value would fail the insert.
      await as(host)
        .post('/v1/sessions', body({ fee_amount: 2 ** 31 }))
        .expect(400)
        .expect(({ body }) =>
          expect(body.issues).toEqual([
            expect.objectContaining({ path: ['fee_amount'], code: 'too_big' }),
          ]),
        );

      // `text` columns with no limit of their own, returned in every list.
      await as(host)
        .post(
          '/v1/sessions',
          body({ place_name: 'x'.repeat(201), address: 'x'.repeat(501) }),
        )
        .expect(400)
        .expect(({ body }) =>
          expect(body.issues).toEqual([
            expect.objectContaining({ path: ['place_name'], code: 'too_big' }),
            expect.objectContaining({ path: ['address'], code: 'too_big' }),
          ]),
        );
    });

    it('answers 400 AREA_NOT_NEAR_PIN for an area outside the 6 nearest, after the other rules', async () => {
      const host = await onboarded();
      await as(host)
        .post('/v1/sessions', body({ area_id: farArea }))
        .expect(400)
        .expect(({ body }) => expect(body.code).toBe('AREA_NOT_NEAR_PIN'));
      // Drafts are checked when both the pin and the area are set.
      await as(host)
        .post('/v1/sessions', {
          status: 'draft',
          location: PIN,
          area_id: farArea,
        })
        .expect(400)
        .expect(({ body }) => expect(body.code).toBe('AREA_NOT_NEAR_PIN'));
      await as(host)
        .post('/v1/sessions', body({ area_id: farArea, name: null }))
        .expect(400)
        .expect(({ body }) => expect(body.code).toBe('VALIDATION_FAILED'));
    });

    it('checks a draft’s area when an edit moves the pin or the area, not on other edits', async () => {
      const host = await onboarded();
      const draft = await create(host, { status: 'draft' });
      for (const patch of [
        { area_id: farArea },
        { location: { lat: -6.6, lng: 106.8 } },
      ])
        await as(host)
          .patch(`/v1/sessions/${draft.id}`, patch)
          .expect(400)
          .expect(({ body }) => expect(body.code).toBe('AREA_NOT_NEAR_PIN'));

      // A pair saved under an earlier rule (the area Google named) stays.
      await db
        .updateTable('sessions')
        .set({ area_id: farArea })
        .where('id', '=', draft.id)
        .execute();
      await as(host)
        .patch(`/v1/sessions/${draft.id}`, { name: 'Renamed', status: 'open' })
        .expect(200)
        .expect(({ body }) => expect(body.area.id).toBe(farArea));
    });

    it('saves a draft without chat or participation, hidden from others', async () => {
      const host = await onboarded();
      const other = await onboarded();
      const { body: draft } = await as(host)
        .post('/v1/sessions', { status: 'draft', name: 'Someday' })
        .expect(201);
      expect(draft).toMatchObject({
        status: 'draft',
        name: 'Someday',
        category: null,
        area: null,
        location: null,
        joined_count: 0,
        available_slots: null,
        fee_per_person: null,
        my_participation_status: null,
        chat_room_id: null,
      });
      await expect(
        db
          .selectFrom('chat_rooms')
          .select('id')
          .where('session_id', '=', draft.id)
          .execute(),
      ).resolves.toEqual([]);

      for (const call of [
        as(other).get(`/v1/sessions/${draft.id}`),
        as(other).patch(`/v1/sessions/${draft.id}`, { name: 'Mine' }),
        as(other).delete(`/v1/sessions/${draft.id}`),
        as(other).post('/v1/uploads', {
          purpose: 'session_cover',
          content_type: 'image/png',
          session_id: draft.id,
        }),
      ])
        await call
          .expect(404)
          .expect(({ body }) => expect(body.code).toBe('NOT_FOUND'));
    });

    describe('with a client id', () => {
      /** Everything creating the session wrote. */
      const written = async (id: string) => ({
        sessions: await db
          .selectFrom('sessions')
          .selectAll()
          .where('id', '=', id)
          .execute(),
        participations: await db
          .selectFrom('participations')
          .selectAll()
          .where('session_id', '=', id)
          .execute(),
        rooms: await db
          .selectFrom('chat_rooms')
          .selectAll()
          .where('session_id', '=', id)
          .execute(),
        jobs: await sql`
          select id, name from pgboss.job
          where data->>'session_id' = ${id} order by id
        `
          .execute(db)
          .then((result) => result.rows),
        notifications: await notificationIds(id),
      });

      it('answers a repeat 200 with the session and creates nothing else', async () => {
        const host = await onboarded();
        // Lives at the pin with an interest no other test publishes in, so
        // this session is the only one recommended to them.
        const neighbour = await onboarded();
        await db
          .updateTable('profiles')
          .set({ home_district_code: '36.74.03' })
          .where('id', '=', neighbour.id)
          .execute();
        await db
          .insertInto('user_interests')
          .values({ user_id: neighbour.id, category_id: 3 })
          .execute();

        const id = randomUUID();
        const input = body({ category_id: 3 });
        const { body: session } = await as(host)
          .post('/v1/sessions', { ...input, id })
          .expect(201);
        expect(session.id).toBe(id);
        const before = await written(id);
        expect(before.rooms).toHaveLength(1);
        expect(before.jobs.length).toBeGreaterThan(0);
        expect(before.notifications.length).toBeGreaterThan(0);

        // The same body in another notation.
        await as(host)
          .post('/v1/sessions', {
            ...input,
            id: id.toUpperCase(),
            name: ` ${input.name} `,
            start_time: input.start_time.replace('Z', '+00:00'),
          })
          .expect(200, session);
        expect(await written(id)).toEqual(before);

        const draft = { id: randomUUID(), status: 'draft', name: 'Someday' };
        const { body: saved } = await as(host)
          .post('/v1/sessions', draft)
          .expect(201);
        await as(host).post('/v1/sessions', draft).expect(200, saved);
      });

      it('answers 409 SESSION_ID_CONFLICT for another body or host and leaves the session as it was', async () => {
        const host = await onboarded();
        const other = await onboarded();
        const input = { ...body(), id: randomUUID() };
        await as(host).post('/v1/sessions', input).expect(201);
        const before = await written(input.id);

        for (const [caller, sent] of [
          [host, { ...input, name: 'Futsal' }],
          [other, input],
        ] as const)
          await as(caller)
            .post('/v1/sessions', sent)
            .expect(409)
            .expect(({ body }) =>
              expect(body.code).toBe('SESSION_ID_CONFLICT'),
            );
        expect(await written(input.id)).toEqual(before);
      });

      it('answers a repeat that the clock would refuse by now', async () => {
        const host = await onboarded();
        const input = { ...body(), id: randomUUID() };
        await as(host).post('/v1/sessions', input).expect(201);

        // Half an hour before the start.
        const start = new Date(Date.now() + HOUR / 2);
        const times = {
          start_time: start.toISOString(),
          end_time: new Date(start.getTime() + HOUR).toISOString(),
        };
        await db
          .updateTable('sessions')
          .set({
            ...times,
            confirmation_deadline: new Date(start.getTime() - 24 * HOUR),
          })
          .where('id', '=', input.id)
          .execute();
        await as(host)
          .post('/v1/sessions', { ...input, ...times })
          .expect(200)
          .expect(({ body }) => expect(body.id).toBe(input.id));
      });

      it('creates one session from two concurrent requests, both answered with it', async () => {
        const host = await onboarded();
        // Both requests are past the lookup of the id when the areas answer.
        let arrive: () => void;
        const bothArrived = new Promise<void>((resolve) => (arrive = resolve));
        const areas = app.get(AreaRepository);
        const nearby = areas.nearby.bind(areas);
        const spy = vi
          .spyOn(areas, 'nearby')
          .mockImplementation(async (...args) => {
            if (spy.mock.calls.length === 2) arrive();
            await bothArrived;
            return nearby(...args);
          });
        const input = { ...body(), id: randomUUID() };
        const responses = await Promise.all([
          as(host).post('/v1/sessions', input),
          as(host).post('/v1/sessions', input),
        ]);
        spy.mockRestore();
        expect(responses.map((r) => r.status).sort((a, b) => a - b)).toEqual([
          200, 201,
        ]);
        expect(responses[0].body).toEqual(responses[1].body);
        const rows = await written(input.id);
        expect(rows.participations).toHaveLength(1);
        expect(rows.rooms).toHaveLength(1);
      });
    });
  });

  describe('GET /sessions/{id}', () => {
    it('answers 404 across a block in either direction and for unknown ids', async () => {
      const host = await onboarded();
      const blocked = await onboarded();
      const blocker = await onboarded();
      const session = await create(host);
      await db
        .insertInto('blocks')
        .values([
          { blocker_id: host.id, blocked_id: blocked.id },
          { blocker_id: blocker.id, blocked_id: host.id },
        ])
        .execute();

      await as(blocked).get(`/v1/sessions/${session.id}`).expect(404);
      await as(blocker).get(`/v1/sessions/${session.id}`).expect(404);
      await as(blocked)
        .patch(`/v1/sessions/${session.id}`, { name: 'X' })
        .expect(404);
      await as(host).get(`/v1/sessions/${randomUUID()}`).expect(404);
      await as(host)
        .get('/v1/sessions/not-a-uuid')
        .expect(400)
        .expect(({ body }) => expect(body.code).toBe('VALIDATION_FAILED'));
    });

    it('measures distance_km from lat/lng', async () => {
      const host = await onboarded();
      const viewer = await onboarded();
      const session = await create(host);
      const { body: seen } = await as(viewer)
        .get(`/v1/sessions/${session.id}?lat=-6.2722&lng=106.7273`)
        .expect(200);
      expect(seen).toMatchObject({
        distance_km: 1,
        is_host: false,
        my_participation_status: null,
        chat_room_id: null,
      });
      await as(viewer).get(`/v1/sessions/${session.id}?lat=-6.27`).expect(400);
    });
  });

  describe('PATCH /sessions/{id}', () => {
    it('publishes a draft on its merged state, with the effects of POST', async () => {
      const host = await onboarded();
      const { name: _name, status: _status, ...rest } = body();
      const { body: draft } = await as(host)
        .post('/v1/sessions', { status: 'draft', ...rest })
        .expect(201);

      await as(host)
        .patch(`/v1/sessions/${draft.id}`, { status: 'open' })
        .expect(400)
        .expect(({ body }) =>
          expect(body.issues).toEqual([
            expect.objectContaining({ path: ['name'], code: 'custom' }),
          ]),
        );
      await as(host)
        .get(`/v1/sessions/${draft.id}`)
        .expect(200)
        .expect(({ body }) => expect(body.status).toBe('draft'));

      const { body: published } = await as(host)
        .patch(`/v1/sessions/${draft.id}`, {
          name: 'Badminton Doubles',
          status: 'open',
        })
        .expect(200);
      expect(published).toMatchObject({
        id: draft.id,
        status: 'open',
        joined_count: 1,
        chat_room_id: expect.any(String),
      });

      // The app sends it again when the answer was lost.
      const jobsBefore = await sessionJobs(draft.id);
      const notifiedBefore = await notificationIds(draft.id);
      await as(host)
        .patch(`/v1/sessions/${draft.id}`, {
          name: 'Badminton Doubles',
          status: 'open',
        })
        .expect(200)
        .expect(({ body }) =>
          expect(body).toEqual({
            ...published,
            updated_at: expect.any(String),
          }),
        );
      expect(await sessionJobs(draft.id)).toEqual(jobsBefore);
      expect(await notificationIds(draft.id)).toEqual(notifiedBefore);
    });

    it('saves regular edits and treats current values as unchanged', async () => {
      const host = await onboarded();
      const session = await create(host);
      const { body: edited } = await as(host)
        .patch(`/v1/sessions/${session.id}`, {
          name: 'Doubles Night',
          location_note: 'Court 4',
          max_participants: 12,
          fee_amount: 400000,
          reserved_slots: 2,
          place_name: 'GOR Bintaro',
          location: PIN,
        })
        .expect(200);
      expect(edited).toMatchObject({
        name: 'Doubles Night',
        location_note: 'Court 4',
        max_participants: 12,
        fee_amount: 400000,
        reserved_slots: 2,
        available_slots: 9,
      });
      expect(new Date(edited.updated_at).getTime()).toBeGreaterThan(
        new Date(session.updated_at as string).getTime(),
      );
    });

    it('answers 403 NOT_HOST for another host’s session and 409 SESSION_NOT_EDITABLE once cancelled', async () => {
      const host = await onboarded();
      const other = await onboarded();
      const session = await create(host);
      for (const call of [
        as(other).patch(`/v1/sessions/${session.id}`, { name: 'Mine' }),
        as(other).post(`/v1/sessions/${session.id}/cancel`, { reason: 'No' }),
        as(other).delete(`/v1/sessions/${session.id}`),
        as(other).post('/v1/uploads', {
          purpose: 'session_cover',
          content_type: 'image/png',
          session_id: session.id,
        }),
      ])
        await call
          .expect(403)
          .expect(({ body }) => expect(body.code).toBe('NOT_HOST'));

      await as(host)
        .post(`/v1/sessions/${session.id}/cancel`, { reason: 'Rain' })
        .expect(200);
      await as(host)
        .patch(`/v1/sessions/${session.id}`, { name: 'Late' })
        .expect(409)
        .expect(({ body }) => expect(body.code).toBe('SESSION_NOT_EDITABLE'));
      await as(host)
        .post('/v1/uploads', {
          purpose: 'session_cover',
          content_type: 'image/png',
          session_id: session.id,
        })
        .expect(409)
        .expect(({ body }) => expect(body.code).toBe('SESSION_NOT_EDITABLE'));
    });

    it('answers 409 DEADLINE_PASSED for a deadline edit after the deadline, and confirms on reaching the minimum', async () => {
      const host = await onboarded();
      const session = await create(host, {
        min_participants: 3,
        confirmation_deadline: new Date(Date.now() + 24 * HOUR).toISOString(),
      });
      await db
        .updateTable('sessions')
        .set({ confirmation_deadline: new Date(Date.now() - HOUR) })
        .where('id', '=', session.id)
        .execute();

      await as(host)
        .patch(`/v1/sessions/${session.id}`, {
          confirmation_deadline: new Date(Date.now() + 2 * HOUR).toISOString(),
        })
        .expect(409)
        .expect(({ body }) => expect(body.code).toBe('DEADLINE_PASSED'));
      await as(host)
        .patch(`/v1/sessions/${session.id}`, { reserved_slots: 2 })
        .expect(200)
        .expect(({ body }) => expect(body.status).toBe('confirmed'));
    });

    it('refuses a deadline edit whose deadline passes while it waits for the session', async () => {
      const host = await onboarded();
      const session = await create(host);
      const deadline = Date.now() + 1000;
      await db
        .updateTable('sessions')
        .set({ confirmation_deadline: new Date(deadline) })
        .where('id', '=', session.id)
        .execute();
      // The deadline job, which decides the session at its deadline.
      const job = await db.startTransaction().execute();
      try {
        await job
          .updateTable('sessions')
          .set({ deadline_outcome: 'under_minimum' })
          .where('id', '=', session.id)
          .execute();
        const edit = as(host)
          .patch(`/v1/sessions/${session.id}`, {
            confirmation_deadline: new Date(deadline + 2 * HOUR).toISOString(),
          })
          .then((response) => response);
        await new Promise((done) =>
          setTimeout(done, deadline + 100 - Date.now()),
        );
        await job.commit().execute();
        expect((await edit).body.code).toBe('DEADLINE_PASSED');
      } finally {
        if (!job.isCommitted) await job.rollback().execute();
      }
    });
  });

  describe('POST /sessions/{id}/cancel', () => {
    it('cancels, archives the chat with a system message and expires pending requests and invitations', async () => {
      const host = await onboarded();
      const requester = await onboarded();
      const joined = await onboarded();
      const invitee = await onboarded();
      const session = await create(host);
      await askToJoin(session.id, requester);
      await participate(session.id, joined);
      await db
        .insertInto('invitations')
        .values({
          session_id: session.id,
          user_id: invitee.id,
          source: 'friend',
          status: 'pending',
        })
        .execute();

      await as(host)
        .post(`/v1/sessions/${session.id}/cancel`, { reason: '' })
        .expect(400);
      // Stored as is, it would read "Removed by Tikum".
      await as(host)
        .post(`/v1/sessions/${session.id}/cancel`, { reason: ' removed ' })
        .expect(400);
      const { body: cancelled } = await as(host)
        .post(`/v1/sessions/${session.id}/cancel`, {
          reason: 'Court flooded after the rain.',
        })
        .expect(200);
      expect(cancelled).toMatchObject({
        status: 'cancelled',
        cancel_reason: 'Court flooded after the rain.',
        distance_km: null,
        joined_count: 2,
      });

      await expect(
        db
          .selectFrom('participations')
          .select(['user_id', 'status'])
          .where('session_id', '=', session.id)
          .where('user_id', '<>', host.id)
          .execute(),
      ).resolves.toEqual([{ user_id: joined.id, status: 'joined' }]);
      await expect(joinRequestsOf(session.id)).resolves.toEqual([
        { user_id: requester.id, status: 'expired' },
      ]);
      await expect(
        db
          .selectFrom('invitations')
          .select('status')
          .where('session_id', '=', session.id)
          .execute(),
      ).resolves.toEqual([{ status: 'expired' }]);
      await expect(
        db
          .selectFrom('messages')
          .select(['sender_id', 'kind', 'event', 'content'])
          .where('chat_room_id', '=', session.chat_room_id as string)
          .execute(),
      ).resolves.toEqual([
        {
          sender_id: host.id,
          kind: 'system',
          event: 'cancelled',
          content: null,
        },
      ]);

      // Joined participants, the former requester and the former invitee;
      // not the host, who acted.
      await expect(notificationsOf(session.id)).resolves.toEqual(
        [requester, joined, invitee]
          .map((u) => ({
            user_id: u.id,
            actor_id: host.id,
            type: 'session_cancelled',
            content: 'The host cancelled Badminton Doubles.',
          }))
          .sort((a, b) => a.user_id.localeCompare(b.user_id)),
      );

      await as(host)
        .post(`/v1/sessions/${session.id}/cancel`, { reason: 'Again' })
        .expect(409)
        .expect(({ body }) =>
          expect(body.code).toBe('SESSION_NOT_CANCELLABLE'),
        );
    });
  });

  describe('jobs and notifications', () => {
    const byUser = <T extends { user_id: string }>(rows: T[]) =>
      [...rows].sort((a, b) => a.user_id.localeCompare(b.user_id));

    it('schedules the deadline, start and end jobs and the reminders still ahead when publishing', async () => {
      const host = await onboarded();
      const input = body();
      const start = new Date(input.start_time).getTime();
      const { body: draft } = await as(host)
        .post('/v1/sessions', { ...input, status: 'draft' })
        .expect(201);
      await expect(sessionJobs(draft.id)).resolves.toEqual([]);

      await as(host)
        .patch(`/v1/sessions/${draft.id}`, { status: 'open' })
        .expect(200);
      const at = (ms: number) => new Date(start + ms);
      await expect(sessionJobs(draft.id)).resolves.toEqual([
        {
          name: 'session-confirmation-deadline',
          singleton_key: draft.id,
          start_after: at(-24 * HOUR),
        },
        {
          name: 'session-end',
          singleton_key: draft.id,
          start_after: at(2 * HOUR),
        },
        {
          name: 'session-reminder',
          singleton_key: `${draft.id}:attendance`,
          start_after: at(2 * HOUR),
        },
        {
          name: 'session-reminder',
          singleton_key: `${draft.id}:deadline_3h`,
          start_after: at(-27 * HOUR),
        },
        {
          name: 'session-reminder',
          singleton_key: `${draft.id}:start_1h`,
          start_after: at(-HOUR),
        },
        {
          name: 'session-reminder',
          singleton_key: `${draft.id}:start_24h`,
          start_after: at(-24 * HOUR),
        },
        { name: 'session-start', singleton_key: draft.id, start_after: at(0) },
      ]);

      // Starting in 2 hours: the deadline is in 1 hour, so only start_1h
      // and attendance are ahead.
      const reminderKeys = async (sessionId: string) =>
        (await sessionJobs(sessionId))
          .filter((j) => j.name === 'session-reminder')
          .map((j) => j.singleton_key);
      const soon = new Date(Date.now() + 2 * HOUR);
      const close = await create(host, {
        start_time: soon.toISOString(),
        end_time: new Date(soon.getTime() + HOUR).toISOString(),
      });
      await expect(reminderKeys(close.id)).resolves.toEqual([
        `${close.id}:attendance`,
        `${close.id}:start_1h`,
      ]);

      // Starting in 4 days: start_72h too.
      const later = new Date(Date.now() + 96 * HOUR);
      const far = await create(host, {
        start_time: later.toISOString(),
        end_time: new Date(later.getTime() + HOUR).toISOString(),
      });
      await expect(reminderKeys(far.id)).resolves.toEqual(
        ['attendance', 'deadline_3h', 'start_1h', 'start_24h', 'start_72h'].map(
          (kind) => `${far.id}:${kind}`,
        ),
      );
    });

    it('moves the deadline job and its reminder when the deadline is edited', async () => {
      const host = await onboarded();
      const session = await create(host);
      const deadline = new Date(
        new Date(session.start_time as string).getTime() - 10 * HOUR,
      );
      await as(host)
        .patch(`/v1/sessions/${session.id}`, {
          confirmation_deadline: deadline.toISOString(),
        })
        .expect(200);

      const queued = await sessionJobs(session.id);
      expect(queued).toHaveLength(7);
      expect(queued).toEqual(
        expect.arrayContaining([
          {
            name: 'session-confirmation-deadline',
            singleton_key: session.id,
            start_after: deadline,
          },
          {
            name: 'session-reminder',
            singleton_key: `${session.id}:deadline_3h`,
            start_after: new Date(deadline.getTime() - 3 * HOUR),
          },
        ]),
      );
    });

    it('notifies joined participants and pending requesters of an edit, not the host, and not for an edit that changes nothing', async () => {
      const host = await onboarded();
      const joined = await onboarded();
      const requester = await onboarded();
      const session = await create(host);
      await participate(session.id, joined);
      await askToJoin(session.id, requester);

      await as(host)
        .patch(`/v1/sessions/${session.id}`, { name: 'Doubles Night' })
        .expect(200);
      const expected = byUser([
        {
          user_id: joined.id,
          actor_id: host.id,
          type: 'session_updated',
          content: 'The host updated Doubles Night.',
        },
        {
          user_id: requester.id,
          actor_id: host.id,
          type: 'session_updated',
          content: 'The host updated Doubles Night.',
        },
      ]);
      await expect(notificationsOf(session.id)).resolves.toEqual(expected);
      const delivered = await deliveryJobs(session.id);
      expect(delivered).toHaveLength(2);
      expect(delivered).toEqual(await notificationIds(session.id));

      await as(host)
        .patch(`/v1/sessions/${session.id}`, {
          name: 'Doubles Night',
          location: PIN,
        })
        .expect(200);
      await expect(notificationsOf(session.id)).resolves.toEqual(expected);
      await expect(deliveryJobs(session.id)).resolves.toEqual(delivered);
    });

    /** A published session with a joined participant and a requester, its deadline 1 minute ago. */
    async function pastDeadline(overrides: object = {}) {
      const host = await onboarded();
      const joined = await onboarded();
      const requester = await onboarded();
      const session = await create(host, overrides);
      await participate(session.id, joined);
      await askToJoin(session.id, requester);
      const deadline = new Date(Date.now() - 60_000);
      await db
        .updateTable('sessions')
        .set({ confirmation_deadline: deadline })
        .where('id', '=', session.id)
        .execute();
      const data = {
        session_id: session.id,
        expected_at: deadline.toISOString(),
      };
      return { host, joined, requester, session, data };
    }

    it('confirms at the deadline, expires requests and notifies everyone joined, once', async () => {
      const { host, joined, requester, session, data } = await pastDeadline({
        min_participants: 2,
      });
      await jobs.confirmationDeadline(data);

      await expect(statusOf(session.id)).resolves.toEqual({
        status: 'confirmed',
        cancel_reason: null,
      });
      await expect(joinRequestsOf(session.id)).resolves.toEqual([
        { user_id: requester.id, status: 'expired' },
      ]);
      const rows = await notificationsOf(session.id);
      expect(rows).toEqual([
        {
          user_id: requester.id,
          actor_id: null,
          type: 'request_expired',
          content: 'Your request to join Badminton Doubles expired.',
        },
        ...byUser(
          [host, joined].map((u) => ({
            user_id: u.id,
            actor_id: null,
            type: 'session_updated',
            content: expect.stringMatching(
              /^Badminton Doubles is confirmed for \w{3} \d{1,2} \w{3} at \d{2}:00\.$/,
            ),
          })),
        ),
      ]);

      const delivered = await deliveryJobs(session.id);
      expect(delivered).toHaveLength(3);
      expect(delivered).toEqual(await notificationIds(session.id));

      await jobs.confirmationDeadline(data);
      await expect(notificationsOf(session.id)).resolves.toEqual(rows);
      await expect(deliveryJobs(session.id)).resolves.toEqual(delivered);
    });

    it('shows an invitee their invitation as expired after the deadline', async () => {
      const { session, data } = await pastDeadline({ min_participants: 2 });
      const guest = await onboarded();
      await db
        .insertInto('invitations')
        .values({
          session_id: session.id,
          user_id: guest.id,
          source: 'friend',
          status: 'pending',
        })
        .execute();
      await jobs.confirmationDeadline(data);

      await as(guest)
        .get(`/v1/sessions/${session.id}`)
        .expect(200)
        .expect(({ body }) =>
          expect(body).toMatchObject({
            status: 'confirmed',
            my_invitation: { status: 'expired' },
          }),
        );
    });

    it('only expires requests when an edit confirmed the session before the deadline job ran', async () => {
      const { requester, session, data } = await pastDeadline({
        min_participants: 2,
      });
      await db
        .updateTable('sessions')
        .set({ status: 'confirmed' })
        .where('id', '=', session.id)
        .execute();
      await jobs.confirmationDeadline(data);

      await expect(joinRequestsOf(session.id)).resolves.toEqual([
        { user_id: requester.id, status: 'expired' },
      ]);
      await expect(notificationsOf(session.id)).resolves.toEqual([
        expect.objectContaining({
          user_id: requester.id,
          type: 'request_expired',
        }),
      ]);
    });

    it('cancels below the minimum with auto_cancel, archiving the chat without a system message', async () => {
      const { host, joined, session, data } = await pastDeadline({
        auto_cancel: true,
      });
      const invitee = await onboarded();
      await db
        .insertInto('invitations')
        .values({
          session_id: session.id,
          user_id: invitee.id,
          source: 'friend',
          status: 'pending',
        })
        .execute();
      await jobs.confirmationDeadline(data);

      await expect(statusOf(session.id)).resolves.toEqual({
        status: 'cancelled',
        cancel_reason: 'under_minimum',
      });
      await expect(
        db
          .selectFrom('messages')
          .select('id')
          .where('chat_room_id', '=', session.chat_room_id as string)
          .execute(),
      ).resolves.toEqual([]);
      const cancelled = (await notificationsOf(session.id)).filter(
        (n) => n.type === 'session_cancelled',
      );
      // The invitee whose invitation the deadline expired is told too.
      expect(cancelled).toEqual(
        byUser(
          [host, joined, invitee].map((u) => ({
            user_id: u.id,
            actor_id: null,
            type: 'session_cancelled',
            content:
              "Badminton Doubles was cancelled because it didn't reach 5 participants.",
          })),
        ),
      );
    });

    it('keeps the session open below the minimum without auto_cancel and alerts the host, once', async () => {
      const { host, session, data } = await pastDeadline();
      await jobs.confirmationDeadline(data);
      // A run after the commit (the worker was killed before pg-boss marked
      // the job complete) alerts nobody again.
      await jobs.confirmationDeadline(data);

      await expect(statusOf(session.id)).resolves.toMatchObject({
        status: 'open',
      });
      const alerts = (await notificationsOf(session.id)).filter(
        (n) => n.type === 'under_minimum',
      );
      expect(alerts).toEqual([
        {
          user_id: host.id,
          actor_id: null,
          type: 'under_minimum',
          content:
            'Badminton Doubles has 2 of 5 minimum participants. Reschedule or cancel it.',
        },
      ]);
    });

    it('confirms a session at its minimum when someone leaves between the deadline and its job', async () => {
      const { host, joined, requester, session, data } = await pastDeadline({
        min_participants: 2,
        auto_cancel: true,
      });
      await as(joined)
        .post(`/v1/sessions/${session.id}/leave`, { reason: 'Sick' })
        .expect(200)
        .expect(({ body }) => expect(body.status).toBe('confirmed'));
      await jobs.confirmationDeadline(data);

      await expect(statusOf(session.id)).resolves.toEqual({
        status: 'confirmed',
        cancel_reason: null,
      });
      await expect(joinRequestsOf(session.id)).resolves.toEqual([
        { user_id: requester.id, status: 'expired' },
      ]);
      await expect(
        notificationsOf(session.id).then((rows) =>
          rows.filter((n) => n.type === 'session_updated'),
        ),
      ).resolves.toEqual([
        expect.objectContaining({ user_id: host.id, type: 'session_updated' }),
      ]);
    });

    it('counts a spot once when the host reserves the one a late leaver had, before the deadline job ran', async () => {
      // 2 of 3 at the deadline, and still 2 after both.
      const { host, joined, session, data } = await pastDeadline({
        min_participants: 3,
        auto_cancel: true,
      });
      await as(joined)
        .post(`/v1/sessions/${session.id}/leave`, { reason: 'Sick' })
        .expect(200);
      await as(host)
        .patch(`/v1/sessions/${session.id}`, { reserved_slots: 1 })
        .expect(200);
      await jobs.confirmationDeadline(data);

      await expect(statusOf(session.id)).resolves.toEqual({
        status: 'cancelled',
        cancel_reason: 'under_minimum',
      });
    });

    it('doesn’t count back who left before the deadline', async () => {
      const { joined, session, data } = await pastDeadline({
        min_participants: 2,
        auto_cancel: true,
      });
      await db
        .updateTable('participations')
        .set({ status: 'left', left_at: new Date(Date.now() - HOUR) })
        .where('session_id', '=', session.id)
        .where('user_id', '=', joined.id)
        .execute();
      await jobs.confirmationDeadline(data);

      await expect(statusOf(session.id)).resolves.toEqual({
        status: 'cancelled',
        cancel_reason: 'under_minimum',
      });
    });

    it('confirms at its start a session that reached its minimum but whose deadline job never ran', async () => {
      const host = await onboarded();
      const joined = await onboarded();
      const requester = await onboarded();
      const session = await create(host, { min_participants: 2 });
      await participate(session.id, joined);
      await askToJoin(session.id, requester);
      await jobs.start({
        session_id: session.id,
        expected_at: session.start_time as string,
      });

      await expect(statusOf(session.id)).resolves.toEqual({
        status: 'confirmed',
        cancel_reason: null,
      });
      await expect(notificationsOf(session.id)).resolves.toEqual([
        {
          user_id: requester.id,
          actor_id: null,
          type: 'request_expired',
          content: 'Your request to join Badminton Doubles expired.',
        },
        ...byUser(
          [host, joined].map((u) => ({
            user_id: u.id,
            actor_id: null,
            type: 'session_updated',
            content: expect.stringMatching(/^Badminton Doubles is confirmed /),
          })),
        ),
      ]);
      await jobs.end({
        session_id: session.id,
        expected_at: session.end_time as string,
      });
      await expect(statusOf(session.id)).resolves.toMatchObject({
        status: 'finished',
      });
    });

    it('finishes a session whose end runs before its start and deadline, as after an outage', async () => {
      const { requester, session, data } = await pastDeadline({
        min_participants: 2,
      });
      await jobs.end({
        session_id: session.id,
        expected_at: session.end_time as string,
      });
      await jobs.confirmationDeadline(data);
      await jobs.start({
        session_id: session.id,
        expected_at: session.start_time as string,
      });

      await expect(statusOf(session.id)).resolves.toEqual({
        status: 'finished',
        cancel_reason: null,
      });
      await expect(joinRequestsOf(session.id)).resolves.toEqual([
        { user_id: requester.id, status: 'expired' },
      ]);
    });

    it('cancels a session still open at its start without a system message, and leaves a cancelled one', async () => {
      const host = await onboarded();
      const joined = await onboarded();
      const session = await create(host);
      await participate(session.id, joined);
      const data = {
        session_id: session.id,
        expected_at: session.start_time as string,
      };
      await jobs.start(data);
      await jobs.start(data);

      await expect(statusOf(session.id)).resolves.toEqual({
        status: 'cancelled',
        cancel_reason: 'under_minimum',
      });
      await expect(
        db
          .selectFrom('messages')
          .select('id')
          .where('chat_room_id', '=', session.chat_room_id as string)
          .execute(),
      ).resolves.toEqual([]);
      await expect(notificationsOf(session.id)).resolves.toEqual(
        byUser(
          [host, joined].map((u) => ({
            user_id: u.id,
            actor_id: null,
            type: 'session_cancelled',
            content:
              "Badminton Doubles was cancelled because it didn't reach 5 participants.",
          })),
        ),
      );

      const byHost = await create(host);
      await as(host)
        .post(`/v1/sessions/${byHost.id}/cancel`, { reason: 'Rain' })
        .expect(200);
      await jobs.start({
        session_id: byHost.id,
        expected_at: byHost.start_time as string,
      });
      await expect(statusOf(byHost.id)).resolves.toEqual({
        status: 'cancelled',
        cancel_reason: 'Rain',
      });
    });

    it('reminds the host and joined participants once, and drops a reminder more than 15 minutes late', async () => {
      const host = await onboarded();
      const joined = await onboarded();
      const session = await create(host);
      await participate(session.id, joined);
      // start_24h became due a minute ago.
      const start = new Date(Date.now() + 24 * HOUR - 60_000);
      await db
        .updateTable('sessions')
        .set({
          start_time: start,
          end_time: new Date(start.getTime() + 2 * HOUR),
          confirmation_deadline: new Date(start.getTime() - HOUR),
        })
        .where('id', '=', session.id)
        .execute();
      const data = {
        session_id: session.id,
        expected_at: new Date(start.getTime() - 24 * HOUR).toISOString(),
        kind: 'start_24h' as const,
      };

      await jobs.reminder(data, new Date(Date.now() + 16 * 60_000));
      await expect(notificationsOf(session.id)).resolves.toEqual([]);

      await jobs.reminder(data, new Date());
      await jobs.reminder(data, new Date());
      const rows = await notificationsOf(session.id);
      expect(rows).toEqual(
        byUser([
          {
            user_id: host.id,
            actor_id: null,
            type: 'session_reminder',
            content: expect.stringMatching(
              /^Badminton Doubles starts \w{3} \d{1,2} \w{3} at \d{2}:\d{2}\.$/,
            ),
          },
          {
            user_id: joined.id,
            actor_id: null,
            type: 'session_reminder',
            content: expect.stringMatching(
              /^Badminton Doubles starts \w{3} \d{1,2} \w{3} at \d{2}:\d{2}\.$/,
            ),
          },
        ]),
      );
    });

    it('sends two reminder kinds due at the same instant, deadline_3h to the host only', async () => {
      const host = await onboarded();
      const joined = await onboarded();
      const session = await create(host);
      await participate(session.id, joined);
      // A deadline 21 hours before the start: deadline_3h and start_24h
      // both became due a minute ago.
      const start = new Date(Date.now() + 24 * HOUR - 60_000);
      await db
        .updateTable('sessions')
        .set({
          start_time: start,
          end_time: new Date(start.getTime() + 2 * HOUR),
          confirmation_deadline: new Date(start.getTime() - 21 * HOUR),
        })
        .where('id', '=', session.id)
        .execute();
      const expected_at = new Date(start.getTime() - 24 * HOUR).toISOString();

      for (const kind of ['deadline_3h', 'start_24h'] as const)
        await jobs.reminder(
          { session_id: session.id, expected_at, kind },
          new Date(),
        );
      const rows = await notificationsOf(session.id);
      expect(rows.map((r) => r.user_id).sort()).toEqual(
        [host.id, host.id, joined.id].sort(),
      );
      expect(
        new Set(rows.filter((r) => r.user_id === host.id).map((r) => r.content))
          .size,
      ).toBe(2);
    });

    it('reminds the host to mark attendance at the end while a participant has no mark', async () => {
      const host = await onboarded();
      const joined = await onboarded();
      const ended = async () => {
        const session = await create(host);
        await participate(session.id, joined);
        const end = new Date(Date.now() - 60_000);
        await db
          .updateTable('sessions')
          .set({
            status: 'confirmed',
            start_time: new Date(end.getTime() - 2 * HOUR),
            end_time: end,
            confirmation_deadline: new Date(end.getTime() - 3 * HOUR),
          })
          .where('id', '=', session.id)
          .execute();
        const data = {
          session_id: session.id,
          expected_at: end.toISOString(),
          kind: 'attendance' as const,
        };
        return { id: session.id, data };
      };

      const unmarked = await ended();
      await jobs.reminder(unmarked.data, new Date());
      await expect(notificationsOf(unmarked.id)).resolves.toEqual([
        {
          user_id: host.id,
          actor_id: null,
          type: 'session_reminder',
          content: 'Mark who came to Badminton Doubles.',
        },
      ]);

      const marked = await ended();
      await db
        .updateTable('participations')
        .set({ attended: true })
        .where('session_id', '=', marked.id)
        .where('user_id', '=', joined.id)
        .execute();
      await jobs.reminder(marked.data, new Date());
      await expect(notificationsOf(marked.id)).resolves.toEqual([]);
    });
  });

  describe('DELETE /sessions/{id}', () => {
    it('answers 409 NOT_A_DRAFT for a published session and deletes a draft', async () => {
      const host = await onboarded();
      const session = await create(host);
      await as(host)
        .delete(`/v1/sessions/${session.id}`)
        .expect(409)
        .expect(({ body }) => expect(body.code).toBe('NOT_A_DRAFT'));

      const { body: draft } = await as(host)
        .post('/v1/sessions', { status: 'draft' })
        .expect(201);
      await as(host).delete(`/v1/sessions/${draft.id}`).expect(204);
      await as(host).get(`/v1/sessions/${draft.id}`).expect(404);
    });
  });

  describe('cover photos', () => {
    it('creates a session with a cover uploaded before it, and takes a repeat with the same cover only', async () => {
      const host = await onboarded();
      const id = randomUUID();
      const cover = await uploadCover(host, id);
      const input = { ...body(), id, cover_photo_path: cover };
      const { body: session } = await as(host)
        .post('/v1/sessions', input)
        .expect(201);
      expect(session).toMatchObject({ id, cover_photo_path: cover });

      await as(host).post('/v1/sessions', input).expect(200, session);
      const another = await uploadCover(host, id);
      await as(host)
        .post('/v1/sessions', { ...input, cover_photo_path: another })
        .expect(409)
        .expect(({ body }) => expect(body.code).toBe('SESSION_ID_CONFLICT'));
      // What the app sends next: the whole changed form, to that session.
      const { id: _, ...form } = input;
      await as(host)
        .patch(`/v1/sessions/${id}`, {
          ...form,
          confirmation_deadline: session.confirmation_deadline,
          cover_photo_path: another,
        })
        .expect(200)
        .expect(({ body }) => expect(body.cover_photo_path).toBe(another));
      await expect(coverExists(cover)).resolves.toBe(false);

      // The cover of another session, one never uploaded, and no `id`.
      const newId = randomUUID();
      for (const sent of [
        { id: newId, cover_photo_path: another },
        { id: newId, cover_photo_path: `${newId}/${randomUUID()}.png` },
        { cover_photo_path: another },
      ])
        await as(host)
          .post('/v1/sessions', { ...body(), ...sent })
          .expect(400)
          .expect(({ body }) => expect(body.code).toBe('INVALID_FILE_PATH'));
      await as(host).get(`/v1/sessions/${newId}`).expect(404);
    });

    it('uploads a cover, sets it, deletes the replaced one and the draft’s cover on delete', async () => {
      const host = await onboarded();
      const other = await onboarded();
      const { body: draft } = await as(host)
        .post('/v1/sessions', { status: 'draft' })
        .expect(201);
      const first = await uploadCover(host, draft.id);

      const { body: withCover } = await as(host)
        .patch(`/v1/sessions/${draft.id}`, { cover_photo_path: first })
        .expect(200);
      expect(withCover).toMatchObject({
        cover_photo_path: first,
        cover_photo_url: `${SUPABASE_URL}/storage/v1/object/public/session-covers/${first}`,
      });
      expect((await fetch(withCover.cover_photo_url)).status).toBe(200);

      const second = await uploadCover(host, draft.id);
      await as(host)
        .patch(`/v1/sessions/${draft.id}`, { cover_photo_path: second })
        .expect(200);
      await expect(coverExists(first)).resolves.toBe(false);

      await as(host).delete(`/v1/sessions/${draft.id}`).expect(204);
      await expect(coverExists(second)).resolves.toBe(false);

      // Another session's folder, a missing object, a path outside the folder.
      const { body: otherDraft } = await as(other)
        .post('/v1/sessions', { status: 'draft' })
        .expect(201);
      const foreign = await uploadCover(other, otherDraft.id);
      const session = await create(host);
      for (const cover_photo_path of [
        foreign,
        `${session.id}/${randomUUID()}.png`,
        `${session.id}/../${foreign}`,
      ])
        await as(host)
          .patch(`/v1/sessions/${session.id}`, { cover_photo_path })
          .expect(400)
          .expect(({ body }) => expect(body.code).toBe('INVALID_FILE_PATH'));
    });
  });

  describe('GET /me/sessions', () => {
    it('lists upcoming, past and draft sessions with cursor pages', async () => {
      const host = await onboarded();
      const first = await create(host);
      const second = await create(host);
      const { body: draft } = await as(host)
        .post('/v1/sessions', { status: 'draft', name: 'Later' })
        .expect(201);

      const { body: page } = await as(host)
        .get('/v1/me/sessions?limit=1')
        .expect(200);
      expect(page.items).toHaveLength(1);
      expect(page.next_cursor).toEqual(expect.any(String));
      const { body: rest } = await as(host)
        .get(`/v1/me/sessions?limit=1&cursor=${page.next_cursor}`)
        .expect(200);
      expect(rest.next_cursor).toBeNull();
      expect(new Set([page.items[0].id, rest.items[0].id])).toEqual(
        new Set([first.id, second.id]),
      );

      await as(host)
        .get('/v1/me/sessions?scope=past')
        .expect(200, { items: [], next_cursor: null });
      await as(host)
        .get('/v1/me/sessions?scope=drafts')
        .expect(200)
        .expect(({ body }) =>
          expect(body.items.map((s: { id: string }) => s.id)).toEqual([
            draft.id,
          ]),
        );

      for (const query of ['cursor=garbage', 'limit=51', 'scope=all'])
        await as(host)
          .get(`/v1/me/sessions?${query}`)
          .expect(400)
          .expect(({ body }) => expect(body.code).toBe('VALIDATION_FAILED'));
    });
  });
  describe('participation', () => {
    const named = (user: TestUser, name: string) =>
      db
        .updateTable('profiles')
        .set({ name })
        .where('id', '=', user.id)
        .execute();

    const befriend = (a: TestUser, b: TestUser) =>
      db
        .insertInto('friendships')
        .values({ requester_id: a.id, addressee_id: b.id, status: 'accepted' })
        .execute();

    const setSession = (id: string, values: Updateable<Database['sessions']>) =>
      db.updateTable('sessions').set(values).where('id', '=', id).execute();

    const participationOf = (sessionId: string, user: TestUser) =>
      db
        .selectFrom('participations')
        .select(['status', 'joined_at', 'attended'])
        .where('session_id', '=', sessionId)
        .where('user_id', '=', user.id)
        .execute();

    const membersOf = (roomId: string) =>
      db
        .selectFrom('chat_members')
        .select('user_id')
        .where('chat_room_id', '=', roomId)
        .execute()
        .then((rows) => rows.map((r) => r.user_id).sort());

    const eventsOf = (roomId: string) =>
      db
        .selectFrom('messages')
        .select(['sender_id', 'kind', 'event', 'content'])
        .where('chat_room_id', '=', roomId)
        .orderBy('sent_at')
        .execute();

    const ofType = async (sessionId: string, ...types: string[]) =>
      (await notificationsOf(sessionId)).filter((n) => types.includes(n.type));

    const invitationsOf = (sessionId: string) =>
      db
        .selectFrom('invitations')
        .select(['id', 'user_id', 'source', 'status'])
        .where('session_id', '=', sessionId)
        .orderBy('sent_at')
        .execute();

    const join = (user: TestUser, sessionId: string) =>
      as(user).post(`/v1/sessions/${sessionId}/join`);
    const leave = (user: TestUser, sessionId: string, reason?: string) =>
      as(user).post(
        `/v1/sessions/${sessionId}/leave`,
        reason === undefined ? undefined : { reason },
      );
    const code =
      (expected: string) =>
      ({ body }: { body: { code: string } }) =>
        expect(body.code).toBe(expected);

    describe('POST /sessions/{id}/join', () => {
      it('joins an open session with chat membership, a joined_session message and participant_joined for the host', async () => {
        const host = await onboarded();
        const guest = await onboarded();
        await named(guest, 'Kevin');
        const session = await create(host, { privacy: 'open' });
        const room = session.chat_room_id as string;

        const { body } = await join(guest, session.id).expect(200);
        expect(body).toMatchObject({
          id: session.id,
          my_participation_status: 'joined',
          joined_count: 2,
          available_slots: 8,
          chat_room_id: room,
        });
        await expect(membersOf(room)).resolves.toEqual(
          [host.id, guest.id].sort(),
        );
        await expect(eventsOf(room)).resolves.toEqual([
          {
            sender_id: guest.id,
            kind: 'system',
            event: 'joined_session',
            content: null,
          },
        ]);
        const joined = [
          {
            user_id: host.id,
            actor_id: guest.id,
            type: 'participant_joined',
            content: 'Kevin joined Badminton Doubles.',
          },
        ];
        await expect(notificationsOf(session.id)).resolves.toEqual(joined);

        // A retry changes nothing and notifies nobody again.
        await join(guest, session.id)
          .expect(200)
          .expect(({ body }) => expect(body.joined_count).toBe(2));
        await expect(eventsOf(room)).resolves.toHaveLength(1);
        await expect(notificationsOf(session.id)).resolves.toEqual(joined);
      });

      it('requests to join a request session once, and the host gets join_request', async () => {
        const host = await onboarded();
        const guest = await onboarded();
        await named(guest, 'Kevin');
        const session = await create(host);

        for (let i = 0; i < 2; i++)
          await join(guest, session.id)
            .expect(200)
            .expect(({ body }) =>
              expect(body).toMatchObject({
                my_participation_status: 'pending',
                joined_count: 1,
                chat_room_id: null,
              }),
            );
        await expect(notificationsOf(session.id)).resolves.toEqual([
          {
            user_id: host.id,
            actor_id: guest.id,
            type: 'join_request',
            content: 'Kevin asked to join Badminton Doubles.',
          },
        ]);
        await expect(
          membersOf(session.chat_room_id as string),
        ).resolves.toEqual([host.id]);
      });

      it('checks visibility, the current state, then rules 3–7 in order', async () => {
        const host = await onboarded();
        const guest = await onboarded();
        const { body: draft } = await as(host)
          .post('/v1/sessions', { status: 'draft', name: 'Later' })
          .expect(201);
        await join(guest, draft.id).expect(404).expect(code('NOT_FOUND'));
        await join(guest, randomUUID()).expect(404);
        await join(guest, 'nope').expect(400);

        // One free spot taken by a reserved one, friend_only, and the guest
        // was rejected before.
        const session = await create(host, {
          privacy: 'friend_only',
          min_participants: 2,
          max_participants: 2,
          reserved_slots: 1,
        });
        await askToJoin(session.id, guest, 'rejected');
        // The host is joined already: 200 with the current state.
        await join(host, session.id)
          .expect(200)
          .expect(({ body }) =>
            expect(body).toMatchObject({
              my_participation_status: 'joined',
              join_error: null,
              joined_count: 1,
            }),
          );

        // The session says beforehand what the join answers.
        const joinError = async () =>
          (await as(guest).get(`/v1/sessions/${session.id}`).expect(200)).body
            .join_error;
        const refused = async (status: number, error: string) => {
          expect(await joinError()).toBe(error);
          await join(guest, session.id).expect(status).expect(code(error));
        };
        const deadline = session.confirmation_deadline as string;
        await setSession(session.id, {
          status: 'cancelled',
          cancel_reason: 'Rain',
          confirmation_deadline: new Date(Date.now() - HOUR),
        });
        await refused(409, 'SESSION_NOT_JOINABLE');
        await setSession(session.id, { status: 'open', cancel_reason: null });
        await refused(409, 'DEADLINE_PASSED');
        await setSession(session.id, { confirmation_deadline: deadline });
        await refused(403, 'NOT_FRIEND_OF_HOST');
        await befriend(host, guest);
        await refused(409, 'REQUEST_REJECTED');
        await db
          .deleteFrom('join_requests')
          .where('session_id', '=', session.id)
          .where('user_id', '=', guest.id)
          .execute();
        await refused(409, 'SESSION_FULL');
        await setSession(session.id, { reserved_slots: 0 });
        expect(await joinError()).toBeNull();
        await join(guest, session.id)
          .expect(200)
          .expect(({ body }) =>
            expect(body.my_participation_status).toBe('joined'),
          );
      });

      it('rejoins after leaving by updating the one row', async () => {
        const host = await onboarded();
        const guest = await onboarded();
        const session = await create(host, { privacy: 'open' });
        const room = session.chat_room_id as string;

        await join(guest, session.id).expect(200);
        await leave(guest, session.id, 'Misclick')
          .expect(200)
          .expect(({ body }) =>
            expect(body.my_participation_status).toBe('left'),
          );
        await join(guest, session.id)
          .expect(200)
          .expect(({ body }) =>
            expect(body.my_participation_status).toBe('joined'),
          );
        await expect(participationOf(session.id, guest)).resolves.toEqual([
          { status: 'joined', joined_at: expect.any(Date), attended: null },
        ]);
        await expect(membersOf(room)).resolves.toEqual(
          [host.id, guest.id].sort(),
        );
        expect((await eventsOf(room)).map((m) => m.event)).toEqual([
          'joined_session',
          'left_session',
          'joined_session',
        ]);
      });

      it('asks again after leaving, beside the participation that ended, and joining ends the request', async () => {
        const host = await onboarded();
        const guest = await onboarded();
        await befriend(host, guest);
        const session = await create(host);
        const status = async () =>
          (await as(guest).get(`/v1/sessions/${session.id}`).expect(200)).body
            .my_participation_status;
        const decide = (to: string) =>
          as(host)
            .patch(`/v1/sessions/${session.id}/participants/${guest.id}`, {
              status: to,
            })
            .expect(200);

        await join(guest, session.id).expect(200);
        await decide('joined');
        await expect(joinRequestsOf(session.id)).resolves.toEqual([]);
        await leave(guest, session.id, 'Misclick').expect(200);
        await join(guest, session.id).expect(200);
        expect(await status()).toBe('pending');
        await expect(participationOf(session.id, guest)).resolves.toMatchObject(
          [{ status: 'left' }],
        );

        // Withdrawn, they are who they were before: someone who left.
        await leave(guest, session.id).expect(200);
        expect(await status()).toBe('left');
        await join(guest, session.id).expect(200);
        await decide('rejected');
        // Leaving doesn't end a rejection.
        await leave(guest, session.id).expect(200);
        expect(await status()).toBe('rejected');
        await join(guest, session.id)
          .expect(409)
          .expect(({ body }) => expect(body.code).toBe('REQUEST_REJECTED'));

        // An invitation overrides the rejection, which is over for good.
        await as(host)
          .post(`/v1/sessions/${session.id}/invitations`, {
            user_ids: [guest.id],
          })
          .expect(201);
        await join(guest, session.id).expect(200);
        expect(await status()).toBe('joined');
        await leave(guest, session.id, 'Misclick').expect(200);
        await join(guest, session.id).expect(200);
        expect(await status()).toBe('pending');
      });

      it('lets exactly one of two concurrent joins take the last spot', async () => {
        const host = await onboarded();
        const first = await onboarded();
        const second = await onboarded();
        const session = await create(host, {
          privacy: 'open',
          min_participants: 2,
          max_participants: 2,
        });

        const responses = await Promise.all([
          join(first, session.id),
          join(second, session.id),
        ]);
        expect(responses.map((r) => r.status).sort((a, b) => a - b)).toEqual([
          200, 409,
        ]);
        expect(responses.find((r) => r.status === 409)!.body.code).toBe(
          'SESSION_FULL',
        );
        const joined = await db
          .selectFrom('participations')
          .select('user_id')
          .where('session_id', '=', session.id)
          .where('status', '=', 'joined')
          .execute();
        expect(joined).toHaveLength(2);
        await expect(
          membersOf(session.chat_room_id as string),
        ).resolves.toHaveLength(2);
      });

      it('joins a request session directly with a pending invitation and accepts it', async () => {
        const host = await onboarded();
        const guest = await onboarded();
        await befriend(host, guest);
        const session = await create(host);
        await as(host)
          .post(`/v1/sessions/${session.id}/invitations`, {
            user_ids: [guest.id],
          })
          .expect(201);

        await join(guest, session.id)
          .expect(200)
          .expect(({ body }) =>
            expect(body).toMatchObject({
              my_participation_status: 'joined',
              my_invitation: null,
            }),
          );
        await expect(invitationsOf(session.id)).resolves.toMatchObject([
          { user_id: guest.id, status: 'accepted' },
        ]);
        await expect(
          ofType(session.id, 'participant_joined', 'join_request'),
        ).resolves.toMatchObject([
          { user_id: host.id, type: 'participant_joined' },
        ]);
      });

      it('joins with a pending invitation after a rejection', async () => {
        const host = await onboarded();
        const guest = await onboarded();
        await befriend(host, guest);
        const session = await create(host);
        await askToJoin(session.id, guest, 'rejected');
        await join(guest, session.id)
          .expect(409)
          .expect(code('REQUEST_REJECTED'));
        await as(host)
          .post(`/v1/sessions/${session.id}/invitations`, {
            user_ids: [guest.id],
          })
          .expect(201);

        await as(guest)
          .get(`/v1/sessions/${session.id}`)
          .expect(200)
          .expect(({ body }) => expect(body.join_error).toBeNull());
        await join(guest, session.id)
          .expect(200)
          .expect(({ body }) =>
            expect(body.my_participation_status).toBe('joined'),
          );
        await expect(participationOf(session.id, guest)).resolves.toMatchObject(
          [{ status: 'joined', joined_at: expect.any(Date) }],
        );
        await expect(invitationsOf(session.id)).resolves.toMatchObject([
          { user_id: guest.id, status: 'accepted' },
        ]);
      });
    });

    describe('POST /sessions/{id}/leave', () => {
      it('leaves with a reason, telling the host and, when the split_total share rose, the remaining joined participants', async () => {
        const host = await onboarded();
        const stays = await onboarded();
        const goes = await onboarded();
        await named(goes, 'Bima');
        await named(stays, 'Sari');
        // 125000 split with a minimum of 2: 41667 each for 3, 62500 for 2.
        const session = await create(host, {
          privacy: 'open',
          fee_amount: 125000,
          min_participants: 2,
        });
        const room = session.chat_room_id as string;
        await join(stays, session.id).expect(200);
        await join(goes, session.id).expect(200);

        const { body } = await leave(goes, session.id, 'Got sick').expect(200);
        expect(body).toMatchObject({
          my_participation_status: 'left',
          joined_count: 2,
          chat_room_id: null,
          fee_per_person: { current: 62500 },
        });
        await expect(membersOf(room)).resolves.toEqual(
          [host.id, stays.id].sort(),
        );
        expect((await eventsOf(room)).at(-1)).toEqual({
          sender_id: goes.id,
          kind: 'system',
          event: 'left_session',
          content: null,
        });
        const byUser = <T extends { user_id: string }>(rows: T[]) =>
          [...rows].sort((a, b) => a.user_id.localeCompare(b.user_id));
        await expect(
          ofType(session.id, 'participant_left', 'price_changed'),
        ).resolves.toEqual([
          {
            user_id: host.id,
            actor_id: goes.id,
            type: 'participant_left',
            content: 'Bima left Badminton Doubles. Reason: Got sick',
          },
          ...byUser([
            {
              user_id: host.id,
              actor_id: goes.id,
              type: 'price_changed',
              content: 'Badminton Doubles now costs Rp62.5k per person.',
            },
            {
              user_id: stays.id,
              actor_id: goes.id,
              type: 'price_changed',
              content: 'Badminton Doubles now costs Rp62.5k per person.',
            },
          ]),
        ]);

        // Down to the minimum the share stays at fee / min_participants.
        await leave(stays, session.id, 'Misclick').expect(200);
        await expect(
          ofType(session.id, 'participant_left', 'price_changed'),
        ).resolves.toHaveLength(4);
        await expect(
          ofType(session.id, 'participant_left'),
        ).resolves.toContainEqual({
          user_id: host.id,
          actor_id: stays.id,
          type: 'participant_left',
          content: 'Sari left Badminton Doubles. Reason: Misclick',
        });
      });

      it('needs a reason, allows it after the deadline but not after the start, refuses a cancelled session and the host, withdraws a request, and changes nothing otherwise', async () => {
        const host = await onboarded();
        const joined = await onboarded();
        const requester = await onboarded();
        const stranger = await onboarded();
        const session = await create(host);
        await participate(session.id, joined);
        await join(requester, session.id).expect(200);

        await leave(requester, session.id)
          .expect(200)
          .expect(({ body }) =>
            expect(body.my_participation_status).toBeNull(),
          );
        await expect(joinRequestsOf(session.id)).resolves.toEqual([]);
        await expect(notificationsOf(session.id)).resolves.toMatchObject([
          { type: 'join_request' },
        ]);

        await leave(host, session.id)
          .expect(409)
          .expect(code('HOST_CANNOT_LEAVE'));
        await leave(stranger, session.id)
          .expect(200)
          .expect(({ body }) =>
            expect(body.my_participation_status).toBeNull(),
          );

        for (const reason of [undefined, '   '])
          await leave(joined, session.id, reason)
            .expect(400)
            .expect(code('VALIDATION_FAILED'));
        await setSession(session.id, {
          start_time: new Date(Date.now() - 60_000),
          end_time: new Date(Date.now() + HOUR),
          confirmation_deadline: new Date(Date.now() - 2 * HOUR),
        });
        await leave(joined, session.id, 'Late')
          .expect(409)
          .expect(code('SESSION_NOT_JOINABLE'));
        await setSession(session.id, {
          status: 'cancelled',
          cancel_reason: 'Rain',
        });
        await leave(joined, session.id, 'Rain')
          .expect(409)
          .expect(code('SESSION_NOT_JOINABLE'));
        await expect(
          participationOf(session.id, joined),
        ).resolves.toMatchObject([{ status: 'joined' }]);

        const late = await create(host);
        await participate(late.id, joined);
        await setSession(late.id, {
          confirmation_deadline: new Date(Date.now() - 60_000),
        });
        await leave(joined, late.id, 'Plans changed')
          .expect(200)
          .expect(({ body }) =>
            expect(body.my_participation_status).toBe('left'),
          );
        // A leave from the deadline on is an absence, which counts once the
        // session goes ahead.
        await expect(participationOf(late.id, joined)).resolves.toMatchObject([
          { status: 'left', attended: null },
        ]);
        const record = async () =>
          (await as(joined).get('/v1/me').expect(200)).body as {
            attended_count: number;
            attendance_recorded_count: number;
          };
        await expect(record()).resolves.toMatchObject({
          attended_count: 0,
          attendance_recorded_count: 0,
        });
        await setSession(late.id, { status: 'confirmed' });
        await expect(record()).resolves.toMatchObject({
          attended_count: 0,
          attendance_recorded_count: 1,
        });
        // One before the deadline isn't.
        const early = await create(host);
        await participate(early.id, joined);
        await leave(joined, early.id, 'Busy').expect(200);
        await setSession(early.id, { status: 'confirmed' });
        await expect(record()).resolves.toMatchObject({
          attendance_recorded_count: 1,
        });
      });
    });

    describe('GET /sessions/{id}/participants', () => {
      it('shows joined participants to everyone, and requests and invitations to the host only', async () => {
        const host = await onboarded();
        const guest = await onboarded();
        const requester = await onboarded();
        const earlier = await onboarded();
        const invitee = await onboarded();
        await befriend(host, invitee);
        const session = await create(host, { reserved_slots: 1 });
        await participate(session.id, guest);
        await join(requester, session.id).expect(200);
        // Requests are oldest first, not by username.
        await db
          .updateTable('profiles')
          .set({ username: `z${earlier.id.slice(0, 8)}` })
          .where('id', '=', earlier.id)
          .execute();
        await askToJoin(
          session.id,
          earlier,
          'pending',
          new Date(Date.now() - HOUR),
        );
        const { body: invited } = await as(host)
          .post(`/v1/sessions/${session.id}/invitations`, {
            user_ids: [invitee.id],
          })
          .expect(201);

        const { body } = await as(host)
          .get(`/v1/sessions/${session.id}/participants`)
          .expect(200);
        expect(body).toMatchObject({
          reserved_slots: 1,
          max_participants: 10,
          joined_count: 2,
        });
        expect(body.joined).toEqual([
          {
            user: expect.objectContaining({ id: host.id, is_friend: false }),
            status: 'joined',
            joined_at: expect.any(String),
            attended: null,
            is_host: true,
            attendance: { attended_count: 0, recorded_count: 0 },
            mutual_friends_count: 0,
          },
          expect.objectContaining({
            user: expect.objectContaining({ id: guest.id }),
            is_host: false,
          }),
        ]);
        expect(body.requests).toEqual([
          expect.objectContaining({
            user: expect.objectContaining({ id: earlier.id }),
          }),
          expect.objectContaining({
            user: expect.objectContaining({ id: requester.id }),
            status: 'pending',
            joined_at: null,
            attendance: { attended_count: 0, recorded_count: 0 },
          }),
        ]);
        expect(body.invited).toEqual([
          {
            invitation: {
              ...invited.items[0],
              invited_by: expect.objectContaining({ id: host.id }),
            },
            user: expect.objectContaining({ id: invitee.id, is_friend: true }),
          },
        ]);

        const { body: asGuest } = await as(guest)
          .get(`/v1/sessions/${session.id}/participants`)
          .expect(200);
        expect(asGuest).toMatchObject({ requests: [], invited: [] });
        expect(asGuest.joined).toHaveLength(2);

        const { body: draft } = await as(host)
          .post('/v1/sessions', { status: 'draft', name: 'Later' })
          .expect(201);
        await as(guest)
          .get(`/v1/sessions/${draft.id}/participants`)
          .expect(404);
      });
      it('gives the session host their record and each participant the mutual friends they share with the caller', async () => {
        const host = await onboarded();
        const other = await onboarded();
        const requester = await onboarded();
        const [shared1, shared2, hostOnly] = await Promise.all([
          onboarded(),
          onboarded(),
          onboarded(),
        ]);
        for (const friend of [shared1, shared2, hostOnly])
          await befriend(host, friend);
        await befriend(requester, shared1);
        await befriend(shared2, requester);

        // Hosted: 2 finished, 1 cancelled, and the open session below.
        for (const values of [
          { status: 'finished' },
          { status: 'finished' },
          { status: 'cancelled', cancel_reason: 'Rain' },
        ])
          await setSession((await create(host)).id, values);
        // As a participant elsewhere: attended 1 of 2 recorded; unrecorded
        // marks, the host's own marks and a late leave's absence on a
        // session that was then cancelled don't count.
        for (const [attended, status] of [
          [true, 'finished'],
          [false, 'confirmed'],
          [null, 'finished'],
          [false, 'cancelled'],
        ] as const) {
          const elsewhere = await create(other);
          await participate(elsewhere.id, host);
          await db
            .updateTable('participations')
            .set({ attended })
            .where('session_id', '=', elsewhere.id)
            .where('user_id', '=', host.id)
            .execute();
          await setSession(
            elsewhere.id,
            status === 'cancelled'
              ? { status, cancel_reason: 'Rain' }
              : { status },
          );
        }
        const session = await create(host);
        await db
          .updateTable('participations')
          .set({ attended: true })
          .where('session_id', '=', session.id)
          .where('user_id', '=', host.id)
          .execute();
        const record = {
          attendance: { attended_count: 1, recorded_count: 2 },
          hosted_count: 2,
        };

        const { body: seen } = await as(requester)
          .get(`/v1/sessions/${session.id}`)
          .expect(200);
        expect(seen.host).toEqual({
          id: host.id,
          username: expect.any(String),
          name: 'Test',
          photo_path: null,
          photo_url: null,
          relationship: 'none',
          is_friend: false,
          ...record,
        });
        // Mutations return the same Session.
        const { body: joined } = await join(requester, session.id).expect(200);
        expect(joined.host).toMatchObject(record);

        const { body } = await as(host)
          .get(`/v1/sessions/${session.id}/participants`)
          .expect(200);
        expect(body.joined).toEqual([
          expect.objectContaining({
            user: expect.objectContaining({ id: host.id }),
            mutual_friends_count: 0,
          }),
        ]);
        expect(body.requests).toEqual([
          expect.objectContaining({
            user: expect.objectContaining({ id: requester.id }),
            mutual_friends_count: 2,
          }),
        ]);

        // Other people in a session stay plain ProfileSummary.
        await as(host)
          .post(`/v1/sessions/${session.id}/invitations`, {
            user_ids: [shared1.id],
          })
          .expect(201);
        const { body: invited } = await as(shared1)
          .get(`/v1/sessions/${session.id}`)
          .expect(200);
        expect(invited.host).toMatchObject(record);
        expect(invited.my_invitation.invited_by).not.toHaveProperty(
          'hosted_count',
        );
        expect(invited.participants_preview[0]).not.toHaveProperty(
          'attendance',
        );
      });
    });

    describe('PATCH /sessions/{id}/participants/{user_id}', () => {
      it('approves under the capacity check and rejects, notifying the requester', async () => {
        const host = await onboarded();
        const first = await onboarded();
        const second = await onboarded();
        const session = await create(host, {
          min_participants: 2,
          max_participants: 2,
        });
        const room = session.chat_room_id as string;
        await join(first, session.id).expect(200);
        await join(second, session.id).expect(200);
        const decide = (user: TestUser, status: string, caller = host) =>
          as(caller).patch(
            `/v1/sessions/${session.id}/participants/${user.id}`,
            { status },
          );

        await decide(second, 'joined', first)
          .expect(403)
          .expect(code('NOT_HOST'));
        await decide(host, 'pending').expect(400);
        const { body } = await decide(first, 'joined').expect(200);
        expect(body).toMatchObject({
          user: { id: first.id },
          status: 'joined',
          joined_at: expect.any(String),
          is_host: false,
        });
        await expect(membersOf(room)).resolves.toEqual(
          [host.id, first.id].sort(),
        );
        await expect(eventsOf(room)).resolves.toMatchObject([
          { sender_id: first.id, event: 'joined_session' },
        ]);

        // Their request ended when they joined.
        await decide(first, 'joined')
          .expect(409)
          .expect(code('REQUEST_NOT_PENDING'));
        await decide(second, 'joined').expect(409).expect(code('SESSION_FULL'));
        await decide(second, 'rejected')
          .expect(200)
          .expect(({ body }) => expect(body.status).toBe('rejected'));
        await decide(second, 'joined')
          .expect(409)
          .expect(code('REQUEST_NOT_PENDING'));
        await join(second, session.id)
          .expect(409)
          .expect(code('REQUEST_REJECTED'));
        const stranger = await onboarded();
        await decide(stranger, 'joined').expect(404).expect(code('NOT_FOUND'));

        await expect(
          ofType(session.id, 'request_approved', 'request_rejected'),
        ).resolves.toEqual([
          {
            user_id: first.id,
            actor_id: host.id,
            type: 'request_approved',
            content: 'Your request to join Badminton Doubles was approved.',
          },
          {
            user_id: second.id,
            actor_id: host.id,
            type: 'request_rejected',
            content: 'Your request to join Badminton Doubles was declined.',
          },
        ]);
      });
    });

    describe('PUT /sessions/{id}/attendance', () => {
      it('records attendance from the start until 48 hours after the end, partially, with an issue per bad entry', async () => {
        const host = await onboarded();
        const guest = await onboarded();
        const other = await onboarded();
        const requester = await onboarded();
        const session = await create(host);
        await participate(session.id, guest);
        await participate(session.id, other);
        await askToJoin(session.id, requester);
        const record = (
          attendance: { user_id: string; attended: boolean | null }[],
          caller = host,
        ) =>
          as(caller).put(`/v1/sessions/${session.id}/attendance`, {
            attendance,
          });
        const timed = (endsAgo: number, status: string) => {
          const end = Date.now() - endsAgo;
          return setSession(session.id, {
            status,
            start_time: new Date(end - 2 * HOUR),
            end_time: new Date(end),
            confirmation_deadline: new Date(end - 3 * HOUR),
          });
        };

        await record([{ user_id: guest.id, attended: true }])
          .expect(409)
          .expect(code('ATTENDANCE_WINDOW_CLOSED'));
        await record([{ user_id: guest.id, attended: true }], guest)
          .expect(403)
          .expect(code('NOT_HOST'));

        // Ongoing: started an hour ago.
        await timed(-HOUR, 'confirmed');
        const { body } = await record([
          { user_id: guest.id, attended: true },
        ]).expect(200);
        expect(body.items).toEqual([
          expect.objectContaining({
            user: expect.objectContaining({ id: guest.id }),
            attended: true,
            attendance: { attended_count: 1, recorded_count: 1 },
          }),
        ]);
        await expect(participationOf(session.id, other)).resolves.toMatchObject(
          [{ attended: null }],
        );

        const { body: error } = await record([
          { user_id: host.id, attended: true },
          { user_id: guest.id, attended: null },
          { user_id: requester.id, attended: false },
        ]).expect(400);
        expect(error.code).toBe('VALIDATION_FAILED');
        expect(error.issues.map((i: { path: unknown[] }) => i.path)).toEqual([
          ['attendance', 0, 'user_id'],
          ['attendance', 2, 'user_id'],
        ]);
        await expect(participationOf(session.id, guest)).resolves.toMatchObject(
          [{ attended: true }],
        );
        await record([{ user_id: guest.id, attended: 'yes' as never }]).expect(
          400,
        );
        await record([])
          .expect(400)
          .expect(({ body }) =>
            expect(body.issues).toEqual([
              expect.objectContaining({
                path: ['attendance'],
                code: 'too_small',
              }),
            ]),
          );

        await timed(47 * HOUR, 'finished');
        await record([{ user_id: guest.id, attended: null }])
          .expect(200)
          .expect(({ body }) => expect(body.items[0].attended).toBeNull());
        await timed(49 * HOUR, 'finished');
        await record([{ user_id: guest.id, attended: true }])
          .expect(409)
          .expect(code('ATTENDANCE_WINDOW_CLOSED'));
      });
    });

    describe('POST /sessions/{id}/invitations', () => {
      it('invites friends, skipping those already involved, with an invitation notification each', async () => {
        const host = await onboarded();
        await named(host, 'Tika');
        const [fresh, joined, invited, requester, stranger] = await Promise.all(
          [1, 2, 3, 4, 5].map(() => onboarded()),
        );
        for (const friend of [fresh, joined, invited, requester])
          await befriend(host, friend);
        const session = await create(host);
        await participate(session.id, joined);
        await askToJoin(session.id, requester);
        const invite = (user_ids: string[], caller = host) =>
          as(caller).post(`/v1/sessions/${session.id}/invitations`, {
            user_ids,
          });
        await invite([invited.id]).expect(201);

        await invite([fresh.id, stranger.id, host.id])
          .expect(403)
          .expect(({ body }) =>
            expect(body).toMatchObject({
              code: 'NOT_FRIENDS',
              user_ids: [stranger.id, host.id],
            }),
          );
        await invite([fresh.id, fresh.id]).expect(400);
        await invite([]).expect(400);
        await invite(Array.from({ length: 21 }, () => randomUUID())).expect(
          400,
        );
        await invite([fresh.id], joined).expect(403).expect(code('NOT_HOST'));

        const { body } = await invite([
          fresh.id,
          joined.id,
          invited.id,
          requester.id,
        ]).expect(201);
        expect(body.items).toEqual([
          {
            id: expect.any(String),
            session_id: session.id,
            source: 'friend',
            status: 'pending',
            sent_at: expect.any(String),
            valid_until: session.confirmation_deadline,
            invited_by: expect.objectContaining({ id: host.id }),
          },
        ]);
        await expect(invitationsOf(session.id)).resolves.toMatchObject([
          { user_id: invited.id, source: 'friend', status: 'pending' },
          { id: body.items[0].id, user_id: fresh.id },
        ]);
        await expect(ofType(session.id, 'invitation')).resolves.toContainEqual({
          user_id: fresh.id,
          actor_id: host.id,
          type: 'invitation',
          content: 'Tika invited you to Badminton Doubles.',
        });
        await expect(ofType(session.id, 'invitation')).resolves.toHaveLength(2);
        await invite([fresh.id]).expect(201, { items: [] });

        await setSession(session.id, { reserved_slots: 8 });
        await invite([fresh.id]).expect(409).expect(code('SESSION_FULL'));
      });
    });

    describe('PATCH /invitations/{id}', () => {
      async function invited(overrides: object = {}) {
        const host = await onboarded();
        const guest = await onboarded();
        await befriend(host, guest);
        const session = await create(host, overrides);
        const invite = () =>
          as(host)
            .post(`/v1/sessions/${session.id}/invitations`, {
              user_ids: [guest.id],
            })
            .expect(201)
            .then(({ body }) => body.items[0].id as string);
        const respond = (id: string, status: string, caller = guest) =>
          as(caller).patch(`/v1/invitations/${id}`, { status });
        return { host, guest, session, invite, respond, id: await invite() };
      }

      it('declines, undoes the decline and accepts, joining a request session directly', async () => {
        const { host, guest, session, respond, id } = await invited();
        await named(guest, 'Dita');
        const room = session.chat_room_id as string;

        await respond(id, 'accepted', host)
          .expect(404)
          .expect(code('NOT_FOUND'));
        await respond(randomUUID(), 'accepted').expect(404);
        await respond(id, 'maybe').expect(400);

        for (let i = 0; i < 2; i++)
          await respond(id, 'declined')
            .expect(200)
            .expect(({ body }) =>
              expect(body).toMatchObject({
                id: session.id,
                my_participation_status: null,
                my_invitation: { id, status: 'declined' },
              }),
            );
        await respond(id, 'pending')
          .expect(200)
          .expect(({ body }) =>
            expect(body.my_invitation).toMatchObject({ id, status: 'pending' }),
          );
        const { body } = await respond(id, 'accepted').expect(200);
        expect(body).toMatchObject({
          my_participation_status: 'joined',
          my_invitation: null,
          joined_count: 2,
          chat_room_id: room,
        });
        await expect(membersOf(room)).resolves.toEqual(
          [host.id, guest.id].sort(),
        );
        await expect(eventsOf(room)).resolves.toMatchObject([
          { sender_id: guest.id, event: 'joined_session' },
        ]);
        await expect(ofType(session.id, 'participant_joined')).resolves.toEqual(
          [
            {
              user_id: host.id,
              actor_id: guest.id,
              type: 'participant_joined',
              content: 'Dita joined Badminton Doubles.',
            },
          ],
        );

        await respond(id, 'accepted').expect(200);
        await respond(id, 'declined')
          .expect(409)
          .expect(code('INVALID_TRANSITION'));
        await expect(
          ofType(session.id, 'participant_joined'),
        ).resolves.toHaveLength(1);
      });

      it('commits the expiry of an invalid invitation alongside 409 INVITATION_EXPIRED', async () => {
        const { session, respond, id } = await invited({
          min_participants: 2,
          max_participants: 2,
        });
        const other = await onboarded();
        await participate(session.id, other);

        await respond(id, 'accepted')
          .expect(409)
          .expect(code('INVITATION_EXPIRED'));
        await expect(invitationsOf(session.id)).resolves.toMatchObject([
          { id, status: 'expired' },
        ]);
        await respond(id, 'accepted')
          .expect(409)
          .expect(code('INVALID_TRANSITION'));
      });

      it('answers an undo after a re-invitation with the newer invitation, and accepting the old one answers both', async () => {
        const { guest, session, invite, respond, id } = await invited();
        await respond(id, 'declined').expect(200);
        const newer = await invite();

        await respond(id, 'pending')
          .expect(200)
          .expect(({ body }) =>
            expect(body.my_invitation).toMatchObject({
              id: newer,
              status: 'pending',
            }),
          );
        await expect(invitationsOf(session.id)).resolves.toMatchObject([
          { id, status: 'declined' },
          { id: newer, status: 'pending' },
        ]);

        await respond(id, 'accepted')
          .expect(200)
          .expect(({ body }) =>
            expect(body.my_participation_status).toBe('joined'),
          );
        await expect(invitationsOf(session.id)).resolves.toMatchObject([
          { id, status: 'accepted' },
          { id: newer, status: 'accepted' },
        ]);
        await expect(participationOf(session.id, guest)).resolves.toMatchObject(
          [{ status: 'joined' }],
        );
      });

      it('does not let a rejected requester in through an invitation from before the rejection', async () => {
        const { host, guest, session, invite, respond, id } = await invited();
        await respond(id, 'declined').expect(200);
        await as(guest).post(`/v1/sessions/${session.id}/join`).expect(200);
        await as(host)
          .patch(`/v1/sessions/${session.id}/participants/${guest.id}`, {
            status: 'rejected',
          })
          .expect(200);

        await respond(id, 'accepted')
          .expect(409)
          .expect(code('INVALID_TRANSITION'));
        await respond(id, 'pending')
          .expect(409)
          .expect(code('INVALID_TRANSITION'));
        await expect(joinRequestsOf(session.id)).resolves.toEqual([
          { user_id: guest.id, status: 'rejected' },
        ]);

        // Inviting them again afterwards still overrides the rejection.
        await respond(await invite(), 'accepted')
          .expect(200)
          .expect(({ body }) =>
            expect(body.my_participation_status).toBe('joined'),
          );
      });
    });
  });

  describe('GET /s/:id (invite page)', () => {
    const page = (id: string) =>
      request(app.getHttpServer())
        .get(`/s/${id}`)
        .set('X-Forwarded-Proto', 'https')
        .set('X-Forwarded-Host', 'tikum.example:10000')
        .expect(200)
        .then((res) => res.text);

    it('gives link previews the name, start, venue and category photo', async () => {
      const host = await onboarded();
      const session = await create(host, {
        name: 'Badminton <Doubles>',
        start_time: '2038-01-09T12:00:00+07:00',
        end_time: '2038-01-09T14:00:00+07:00',
      });

      const html = await page(session.id);

      expect(html).toContain(
        '<meta property="og:title" content="Badminton &lt;Doubles&gt;">',
      );
      expect(html).toContain(
        '<meta property="og:description" content="Sat 9 Jan, 12:00 · GOR Bintaro">',
      );
      expect(html).toContain(
        '<meta property="og:image" content="https://tikum.example:10000/s/category/sports.jpg">',
      );
      expect(html).toContain(
        `<meta property="og:url" content="https://tikum.example:10000/s/${session.id}">`,
      );
    });

    it('shows the cover photo when the session has one', async () => {
      const host = await onboarded();
      const session = await create(host);
      const path = await uploadCover(host, session.id);
      await as(host)
        .patch(`/v1/sessions/${session.id}`, { cover_photo_path: path })
        .expect(200);

      expect(await page(session.id)).toContain(
        `<meta property="og:image" content="${SUPABASE_URL}/storage/v1/object/public/session-covers/${path}">`,
      );
    });

    it('names no session for a draft', async () => {
      const host = await onboarded();
      const draft = await create(host, { status: 'draft' });

      const html = await page(draft.id);

      expect(html).not.toContain('og:');
      expect(html).not.toContain('Badminton Doubles');
      expect(html).toContain('Someone shared a Tikum session with you');
    });

    it('names no session for a friend_only session', async () => {
      const host = await onboarded();
      const session = await create(host, { privacy: 'friend_only' });

      const html = await page(session.id);

      expect(html).not.toContain('og:');
      expect(html).not.toContain('Badminton Doubles');
      expect(html).not.toContain('GOR Bintaro');
      expect(html).toContain('Someone shared a Tikum session with you');
    });

    it('names no session Tikum removed or whose host deleted their account', async () => {
      const host = await onboarded();
      for (const reason of ['removed', 'account_deleted']) {
        const session = await create(host);
        await db
          .updateTable('sessions')
          .set({ status: 'cancelled', cancel_reason: reason })
          .where('id', '=', session.id)
          .execute();

        const html = await page(session.id);

        expect(html).not.toContain('og:');
        expect(html).not.toContain('Badminton Doubles');
        expect(html).not.toContain('GOR Bintaro');
      }
    });

    // DELETE /me cancels only the upcoming sessions it hosts.
    it('names no past session whose host deleted their account', async () => {
      const host = await onboarded();
      const session = await create(host);
      await db
        .updateTable('sessions')
        .set({
          status: 'finished',
          confirmation_deadline: sql<Date>`now() - interval '4 hours'`,
          start_time: sql<Date>`now() - interval '3 hours'`,
          end_time: sql<Date>`now() - interval '1 hour'`,
        })
        .where('id', '=', session.id)
        .execute();
      await db
        .updateTable('profiles')
        .set({ name: 'Deleted user', deleted_at: new Date() })
        .where('id', '=', host.id)
        .execute();

      const html = await page(session.id);

      expect(html).not.toContain('og:');
      expect(html).not.toContain('Badminton Doubles');
      expect(html).not.toContain('GOR Bintaro');
    });

    it('still names a session its host cancelled', async () => {
      const host = await onboarded();
      const session = await create(host);
      await db
        .updateTable('sessions')
        .set({ status: 'cancelled', cancel_reason: 'Rain' })
        .where('id', '=', session.id)
        .execute();

      expect(await page(session.id)).toContain(
        '<meta property="og:title" content="Badminton Doubles">',
      );
    });
  });
});
