import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { Kysely, sql, type Insertable, type Updateable } from 'kysely';
import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AppModule } from '../src/app.module.js';
import { setupApp } from '../src/app.setup.js';
import { ResponseSchemaInterceptor } from './response-schema.interceptor.js';
import type { Database } from '../src/database/executor.js';
import { JobScheduler } from '../src/jobs/job-scheduler.js';
import {
  PushSender,
  type PushMessage,
} from '../src/notifications/domain/push.js';
import { NotificationsService } from '../src/notifications/notifications.service.js';
import {
  PlaceNotFound,
  PlacesProvider,
} from '../src/reference/domain/places-provider.js';
import { SessionJobsService } from '../src/sessions/session-jobs.service.js';

const SUPABASE_URL = process.env.SUPABASE_URL!;
const SECRET_KEY = process.env.SUPABASE_SECRET_KEY!;
const HOUR = 60 * 60 * 1000;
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

interface FeedItem {
  id: string;
  type: string;
  needs_action: boolean;
  [key: string]: unknown;
}

describe('Notifications (e2e)', () => {
  let app: INestApplication<App>;
  let db: Kysely<Database>;
  let jobs: SessionJobsService;
  let notifications: NotificationsService;
  let nearArea: number;
  const users: TestUser[] = [];
  const places = {
    autocomplete: vi.fn<PlacesProvider['autocomplete']>(),
    details: vi.fn<PlacesProvider['details']>(),
    locate: vi.fn<PlacesProvider['locate']>(),
  };
  // No test calls Firebase. The app's own worker may deliver the same jobs,
  // so the fake answers by token, and tests read what was sent by id.
  const fcmAnswers = new Map<string, string>();
  const push = { sendEach: vi.fn<PushSender['sendEach']>() };
  const pushedFor = (notificationId: string): PushMessage[] =>
    push.sendEach.mock.calls
      .flatMap(([messages]) => messages)
      .filter((m) => m.data.notification_id === notificationId);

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
    };
  }

  async function onboarded(): Promise<TestUser> {
    const caller = await signUp();
    users.push(caller);
    await as(caller)
      .post('/v1/me', { username: `n${caller.id.slice(0, 8)}`, name: 'Test' })
      .expect(201);
    return caller;
  }

  /** The contract's example body, a `request` session starting in 3 days. */
  async function create(host: TestUser, overrides: object = {}) {
    const start = new Date(Date.now() + 72 * HOUR);
    start.setUTCMinutes(0, 0, 0);
    const { body: session } = await as(host)
      .post('/v1/sessions', {
        status: 'open',
        name: 'Badminton Doubles',
        category_id: 1,
        start_time: start.toISOString(),
        end_time: new Date(start.getTime() + 2 * HOUR).toISOString(),
        place_name: 'GOR Bintaro',
        address:
          'Jl. Bintaro Utama 3A, Pondok Karya, Pondok Aren, Tangerang Selatan',
        location: PIN,
        area_id: nearArea,
        fee_type: 'free',
        min_participants: 5,
        max_participants: 10,
        privacy: 'request',
        auto_cancel: false,
        ...overrides,
      })
      .expect(201);
    return session as { id: string; [key: string]: unknown };
  }

  const befriend = (a: TestUser, b: TestUser, status = 'accepted') =>
    db
      .insertInto('friendships')
      .values({ requester_id: a.id, addressee_id: b.id, status })
      .returning('id')
      .executeTakeFirstOrThrow()
      .then((f) => f.id);

  const setSession = (id: string, values: Updateable<Database['sessions']>) =>
    db.updateTable('sessions').set(values).where('id', '=', id).execute();

  /** A row of a type no endpoint creates yet. */
  const insert = (
    user: TestUser,
    values: Partial<Insertable<Database['notifications']>> & { type: string },
  ) =>
    db
      .insertInto('notifications')
      .values({ user_id: user.id, content: 'Hello.', ...values })
      .returning('id')
      .executeTakeFirstOrThrow()
      .then((n) => n.id);

  async function feed(user: TestUser, query = '') {
    const { body } = await as(user)
      .get(`/v1/notifications${query}`)
      .expect(200);
    return body as {
      items: FeedItem[];
      next_cursor: string | null;
      unread_counts: Record<string, number>;
    };
  }

  /** The one item of `type` in the tab, or `undefined` when it isn't in the group. */
  const itemOf = async (user: TestUser, type: string, query = '') =>
    (await feed(user, query)).items.find((n) => n.type === type);

  const code =
    (expected: string) =>
    ({ body }: { body: { code: string } }) =>
      expect(body.code).toBe(expected);

  beforeAll(async () => {
    const moduleFixture = await Test.createTestingModule({
      imports: [AppModule],
    })
      .overrideProvider(PlacesProvider)
      .useValue(places)
      .overrideProvider(PushSender)
      .useValue(push)
      .compile();
    app = moduleFixture.createNestApplication();
    setupApp(app);
    app.useGlobalInterceptors(new ResponseSchemaInterceptor());
    await app.init();
    db = app.get(Kysely);
    jobs = app.get(SessionJobsService);
    notifications = app.get(NotificationsService);
    nearArea = await db
      .selectFrom('areas')
      .select('id')
      .where('code', '=', '36.74.03.1004')
      .executeTakeFirstOrThrow()
      .then((a) => a.id);
  });

  beforeEach(() => {
    places.locate.mockReset();
    places.locate.mockRejectedValue(new PlaceNotFound());
    push.sendEach.mockImplementation((messages) =>
      Promise.resolve(messages.map((m) => fcmAnswers.get(m.token) ?? null)),
    );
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
      await db
        .deleteFrom('participations')
        .where('session_id', 'in', sessions)
        .execute();
      await db
        .deleteFrom('invitations')
        .where('session_id', 'in', sessions)
        .execute();
      await db.deleteFrom('sessions').where('id', 'in', sessions).execute();
    }
    await db
      .deleteFrom('friendships')
      .where((eb) =>
        eb.or([eb('requester_id', 'in', ids), eb('addressee_id', 'in', ids)]),
      )
      .execute();
    await db.deleteFrom('participations').where('user_id', 'in', ids).execute();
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

  describe('GET /notifications', () => {
    it('embeds the session and the actor, and asks the host to act on a join request until it is approved', async () => {
      const host = await onboarded();
      const guest = await onboarded();
      const session = await create(host);
      await as(guest).post(`/v1/sessions/${session.id}/join`).expect(200);

      const { items } = await feed(host);
      expect(items).toEqual([
        {
          id: expect.any(String),
          type: 'join_request',
          tab: 'sessions',
          content: 'Test asked to join Badminton Doubles.',
          is_read: false,
          sent_at: expect.any(String),
          session: {
            id: session.id,
            name: 'Badminton Doubles',
            status: 'open',
            category: { id: 1, name: 'Sports', slug: 'sports' },
            custom_category: null,
            start_time: session.start_time,
            end_time: session.end_time,
            place_name: 'GOR Bintaro',
            area: {
              id: nearArea,
              name: 'Pondok Jaya',
              district: 'Pondok Aren',
              district_code: '36.74.03',
              city: 'Tangerang Selatan',
              city_label: 'South Tangerang',
            },
            cover_photo_url: null,
          },
          actor: {
            id: guest.id,
            username: `n${guest.id.slice(0, 8)}`,
            name: 'Test',
            photo_path: null,
            photo_url: null,
            is_friend: false,
          },
          needs_action: true,
          refs: { requester_id: guest.id },
        },
      ]);
      expect(await itemOf(host, 'join_request', '?needs_action=true')).toEqual(
        items[0],
      );
      expect(
        await itemOf(host, 'join_request', '?needs_action=false'),
      ).toBeUndefined();

      await as(host)
        .patch(`/v1/sessions/${session.id}/participants/${guest.id}`, {
          status: 'joined',
        })
        .expect(200);
      expect(await itemOf(host, 'join_request')).toMatchObject({
        id: items[0].id,
        needs_action: false,
        refs: { requester_id: guest.id },
      });
      expect(
        await itemOf(host, 'join_request', '?needs_action=true'),
      ).toBeUndefined();
      expect(
        await itemOf(host, 'join_request', '?needs_action=false'),
      ).toMatchObject({ id: items[0].id });
    });

    it('stops asking for a join request at the confirmation deadline, and marks a friend actor', async () => {
      const host = await onboarded();
      const guest = await onboarded();
      await befriend(guest, host);
      const session = await create(host);
      await as(guest).post(`/v1/sessions/${session.id}/join`).expect(200);
      expect(await itemOf(host, 'join_request')).toMatchObject({
        needs_action: true,
        actor: { id: guest.id, is_friend: true },
      });

      await setSession(session.id, {
        confirmation_deadline: new Date(Date.now() - 60_000),
      });
      expect(await itemOf(host, 'join_request')).toMatchObject({
        needs_action: false,
      });
    });

    it('asks to answer an invitation while it is pending and the session has room', async () => {
      const host = await onboarded();
      const guest = await onboarded();
      await befriend(host, guest);
      const session = await create(host);
      const { body } = await as(host)
        .post(`/v1/sessions/${session.id}/invitations`, {
          user_ids: [guest.id],
        })
        .expect(201);
      const invitationId = body.items[0].id as string;

      expect(await itemOf(guest, 'invitation')).toMatchObject({
        tab: 'sessions',
        content: 'Test invited you to Badminton Doubles.',
        session: { id: session.id },
        actor: { id: host.id, is_friend: true },
        needs_action: true,
        refs: { invitation_id: invitationId },
      });

      // The host and 9 reserved spots fill the 10.
      await setSession(session.id, { reserved_slots: 9 });
      expect(await itemOf(guest, 'invitation')).toMatchObject({
        needs_action: false,
      });
      await setSession(session.id, { reserved_slots: 8 });
      expect(await itemOf(guest, 'invitation')).toMatchObject({
        needs_action: true,
      });

      await as(guest)
        .patch(`/v1/invitations/${invitationId}`, { status: 'declined' })
        .expect(200);
      expect(await itemOf(guest, 'invitation')).toMatchObject({
        needs_action: false,
        refs: { invitation_id: invitationId },
      });
    });

    it('asks once when someone is invited or asks to join again', async () => {
      const host = await onboarded();
      const guest = await onboarded();
      await befriend(host, guest);
      const session = await create(host);
      const invite = async () => {
        const { body } = await as(host)
          .post(`/v1/sessions/${session.id}/invitations`, {
            user_ids: [guest.id],
          })
          .expect(201);
        return body.items[0].id as string;
      };
      const asked = async (user: TestUser, type: string) =>
        (await feed(user)).items
          .filter((n) => n.type === type)
          .map((n) => n.needs_action);

      await as(guest)
        .patch(`/v1/invitations/${await invite()}`, { status: 'declined' })
        .expect(200);
      await invite();
      expect(await asked(guest, 'invitation')).toEqual([true, false]);

      const other = await onboarded();
      const join = () =>
        as(other).post(`/v1/sessions/${session.id}/join`).expect(200);
      await join();
      await as(other).post(`/v1/sessions/${session.id}/leave`).expect(200);
      await join();
      expect(await asked(host, 'join_request')).toEqual([true, false]);
    });

    it('asks the host to act on under_minimum until the session is cancelled', async () => {
      const host = await onboarded();
      const session = await create(host);
      const deadline = new Date(Date.now() - 60_000);
      await setSession(session.id, { confirmation_deadline: deadline });
      await jobs.confirmationDeadline({
        session_id: session.id,
        expected_at: deadline.toISOString(),
      });
      expect(await itemOf(host, 'under_minimum')).toMatchObject({
        needs_action: true,
        actor: null,
        refs: {},
      });

      await as(host)
        .post(`/v1/sessions/${session.id}/cancel`, { reason: 'Rain' })
        .expect(200);
      expect(await itemOf(host, 'under_minimum')).toMatchObject({
        needs_action: false,
        session: { id: session.id, status: 'cancelled' },
      });
    });

    it('filters by tab, sessions by default, and asks to answer a pending friend request', async () => {
      const user = await onboarded();
      const requester = await onboarded();
      const stranger = await onboarded();
      const friendshipId = await befriend(requester, user, 'pending');
      const request = await insert(user, {
        type: 'friend_request',
        actor_id: requester.id,
      });
      const accepted = await insert(user, {
        type: 'friend_accepted',
        actor_id: stranger.id,
      });
      const system = await insert(user, { type: 'password_changed' });

      expect((await feed(user)).items).toEqual([]);
      expect((await feed(user, '?tab=sessions')).items).toEqual([]);
      const friends = await feed(user, '?tab=friends');
      expect(friends.items).toMatchObject([
        {
          id: accepted,
          tab: 'friends',
          actor: { id: stranger.id, is_friend: false },
          needs_action: false,
          refs: {},
        },
        {
          id: request,
          tab: 'friends',
          session: null,
          actor: { id: requester.id, is_friend: false },
          needs_action: true,
          refs: { friendship_id: friendshipId },
        },
      ]);
      expect(
        (await feed(user, '?tab=friends&needs_action=true')).items.map(
          (n) => n.id,
        ),
      ).toEqual([request]);
      expect((await feed(user, '?tab=system')).items).toEqual([
        expect.objectContaining({
          id: system,
          tab: 'system',
          session: null,
          actor: null,
          needs_action: false,
          refs: {},
        }),
      ]);

      await db
        .updateTable('friendships')
        .set({ status: 'accepted' })
        .where('id', '=', friendshipId)
        .execute();
      expect(
        await itemOf(user, 'friend_request', '?tab=friends'),
      ).toMatchObject({
        needs_action: false,
        actor: { is_friend: true },
        refs: { friendship_id: friendshipId },
      });
    });

    it('pages newest first by sent_at then id, and rejects a cursor that is not one', async () => {
      const user = await onboarded();
      const now = Date.now();
      const at = (minutes: number) => new Date(now - minutes * 60_000);
      const ids = [
        await insert(user, { type: 'terms_updated', sent_at: at(1) }),
        await insert(user, { type: 'terms_updated', sent_at: at(2) }),
        await insert(user, { type: 'terms_updated', sent_at: at(2) }),
        await insert(user, { type: 'terms_updated', sent_at: at(3) }),
        await insert(user, { type: 'terms_updated', sent_at: at(4) }),
      ];
      // Equal sent_at: the larger id first.
      if (ids[1] < ids[2]) [ids[1], ids[2]] = [ids[2], ids[1]];

      const seen: string[] = [];
      let cursor: string | null = null;
      for (let page = 0; page < 3; page++) {
        const query: string = `?tab=system&limit=2${cursor ? `&cursor=${cursor}` : ''}`;
        const body = await feed(user, query);
        seen.push(...body.items.map((n) => n.id));
        cursor = body.next_cursor;
      }
      expect(seen).toEqual(ids);
      expect(cursor).toBeNull();

      for (const query of [
        '?cursor=garbage',
        `?cursor=${Buffer.from(JSON.stringify(['x', 'y'])).toString('base64url')}`,
        '?needs_action=yes',
        '?tab=inbox',
        '?limit=51',
      ])
        await as(user)
          .get(`/v1/notifications${query}`)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
    });
  });

  describe('POST /me/password-changed', () => {
    it('adds a password_changed notice to the System tab', async () => {
      const user = await onboarded();
      await as(user).post('/v1/me/password-changed').expect(204);

      const system = await feed(user, '?tab=system');
      expect(system.items).toEqual([
        {
          id: expect.any(String),
          type: 'password_changed',
          tab: 'system',
          content: "You're signed out on your other devices.",
          is_read: false,
          sent_at: expect.any(String),
          session: null,
          actor: null,
          needs_action: false,
          refs: {},
        },
      ]);
      expect(system.unread_counts).toEqual({
        sessions: 0,
        friends: 0,
        system: 1,
      });
    });

    it("stops push on the user's other devices when the app sends its own token", async () => {
      const user = await onboarded();
      const friend = await onboarded();
      const here = `here-${user.id}`;
      const lost = `lost-${user.id}`;
      const theirs = `phone-${friend.id}`;
      const registered = async () => {
        const rows = await db
          .selectFrom('device_tokens')
          .select('token')
          .where('user_id', 'in', [user.id, friend.id])
          .orderBy('token')
          .execute();
        return rows.map((r) => r.token);
      };
      await as(user).put('/v1/me/device-token', { token: here }).expect(204);
      await as(user).put('/v1/me/device-token', { token: lost }).expect(204);
      await as(friend)
        .put('/v1/me/device-token', { token: theirs })
        .expect(204);

      // An app version that sends no body mustn't lose its own push.
      await as(user).post('/v1/me/password-changed').expect(204);
      await expect(registered()).resolves.toEqual([here, lost, theirs]);

      await as(user)
        .post('/v1/me/password-changed', { device_token: here })
        .expect(204);
      await expect(registered()).resolves.toEqual([here, theirs]);

      // This device has no token of its own.
      await as(user)
        .post('/v1/me/password-changed', { device_token: null })
        .expect(204);
      await expect(registered()).resolves.toEqual([theirs]);
    });
  });

  describe('marking read', () => {
    async function seeded() {
      const user = await onboarded();
      const ids = {
        session: await insert(user, { type: 'session_updated' }),
        friend: await insert(user, { type: 'friend_accepted' }),
        system: [
          await insert(user, { type: 'terms_updated' }),
          await insert(user, { type: 'password_changed' }),
        ],
      };
      return { user, ids };
    }

    it('counts unread per tab on every page, whatever the filters', async () => {
      const { user } = await seeded();
      const counts = { sessions: 1, friends: 1, system: 2 };
      for (const query of ['', '?tab=friends', '?tab=system&needs_action=true'])
        expect((await feed(user, query)).unread_counts).toEqual(counts);
    });

    it("PATCH marks the caller's notification read and unread again, and hides other users' ones", async () => {
      const { user, ids } = await seeded();
      const other = await onboarded();

      const { body } = await as(user)
        .patch(`/v1/notifications/${ids.friend}`, { is_read: true })
        .expect(200);
      expect(body).toMatchObject({
        id: ids.friend,
        type: 'friend_accepted',
        tab: 'friends',
        is_read: true,
      });
      expect((await feed(user)).unread_counts.friends).toBe(0);

      await as(user)
        .patch(`/v1/notifications/${ids.friend}`, { is_read: false })
        .expect(200)
        .expect(({ body }) => expect(body.is_read).toBe(false));
      expect((await feed(user)).unread_counts.friends).toBe(1);

      await as(other)
        .patch(`/v1/notifications/${ids.friend}`, { is_read: true })
        .expect(404)
        .expect(code('NOT_FOUND'));
      await as(user)
        .patch(`/v1/notifications/${randomUUID()}`, { is_read: true })
        .expect(404);
      expect((await feed(user)).unread_counts.friends).toBe(1);

      await as(user)
        .patch('/v1/notifications/not-a-uuid', { is_read: true })
        .expect(400)
        .expect(code('VALIDATION_FAILED'));
      for (const payload of [{}, { is_read: 'true' }])
        await as(user)
          .patch(`/v1/notifications/${ids.friend}`, payload)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
    });

    it('POST /notifications/read marks one tab, or every tab without a body', async () => {
      const { user } = await seeded();
      const other = await seeded();

      await as(user)
        .post('/v1/notifications/read', { tab: 'system' })
        .expect(204);
      expect((await feed(user)).unread_counts).toEqual({
        sessions: 1,
        friends: 1,
        system: 0,
      });
      await as(user)
        .post('/v1/notifications/read', { tab: 'chats' })
        .expect(400)
        .expect(code('VALIDATION_FAILED'));

      await as(user).post('/v1/notifications/read').expect(204);
      expect((await feed(user)).unread_counts).toEqual({
        sessions: 0,
        friends: 0,
        system: 0,
      });
      expect((await feed(other.user)).unread_counts).toEqual({
        sessions: 1,
        friends: 1,
        system: 2,
      });
    });
  });

  describe('session_recommended', () => {
    // These sessions are in Kelapa Dua, about 12 km from PIN. The other e2e
    // files, which run alongside this one, publish nothing within 10 km of
    // it, so these users hear only about this block's sessions.
    const NEAR_DISTRICT = '36.03.28';
    // Cisauk's centre is about 11.5 km from the venue and over 12 km from
    // PIN, where the other files publish: no session at all is near it.
    const FAR_DISTRICT = '36.03.23';
    let venue: object;

    beforeAll(async () => {
      const area = await db
        .selectFrom('areas')
        .select('id')
        .where('code', '=', '36.03.28.1001')
        .executeTakeFirstOrThrow();
      venue = {
        place_name: 'GOR Kelapa Dua',
        address: 'Jl. Kelapa Dua Raya, Kelapa Dua, Tangerang',
        location: { lat: -6.2361, lng: 106.6143 },
        area_id: area.id,
      };
    });

    const publish = (host: TestUser, overrides: object = {}) =>
      create(host, { ...venue, ...overrides });

    /**
     * A user interested in `category`, living in `district`. Their
     * `recommendations` toggle stays off, the default: it decides only the
     * push.
     */
    async function fan({
      category = 1,
      district = NEAR_DISTRICT,
    } = {}): Promise<TestUser> {
      const user = await onboarded();
      await db
        .insertInto('user_interests')
        .values({ user_id: user.id, category_id: category })
        .execute();
      await db
        .updateTable('profiles')
        .set({ home_district_code: district })
        .where('id', '=', user.id)
        .execute();
      return user;
    }

    const recommended = (user: TestUser) =>
      db
        .selectFrom('notifications')
        .select(['session_id', 'actor_id', 'content'])
        .where('user_id', '=', user.id)
        .where('type', '=', 'session_recommended')
        .orderBy('sent_at')
        .execute();
    const sessionsOf = async (user: TestUser) =>
      (await recommended(user)).map((n) => n.session_id);

    it('tells nearby users with the interest, toggle on or off, and not the others', async () => {
      const host = await onboarded();
      const near = await fan();
      const far = await fan({ district: FAR_DISTRICT });
      const otherInterest = await fan({ category: 3 });
      const blocked = await fan();
      await db
        .insertInto('blocks')
        .values({ blocker_id: blocked.id, blocked_id: host.id })
        .execute();

      const session = await publish(host);

      expect(await recommended(near)).toEqual([
        {
          session_id: session.id,
          actor_id: host.id,
          content: expect.stringMatching(
            /^New near you: Badminton Doubles, .+ at GOR Kelapa Dua\.$/,
          ),
        },
      ]);
      for (const user of [far, otherInterest, blocked, host])
        expect(await recommended(user)).toEqual([]);
      const item = await itemOf(near, 'session_recommended');
      expect(item).toMatchObject({ tab: 'sessions', needs_action: false });
    });

    it('tells only the host’s friends about a friend-only session', async () => {
      const host = await onboarded();
      const friend = await fan();
      const stranger = await fan();
      await befriend(host, friend);

      const session = await publish(host, { privacy: 'friend_only' });

      expect(await sessionsOf(friend)).toEqual([session.id]);
      expect(await recommended(stranger)).toEqual([]);
    });

    it('sends a user at most 2 in 24 hours', async () => {
      const host = await onboarded();
      const near = await fan();
      for (let i = 0; i < 3; i++) await publish(host);
      expect(await recommended(near)).toHaveLength(2);
    });

    it('counts a reschedule, except for the participants it invites', async () => {
      const host = await onboarded();
      const joined = await fan();
      const watcher = await fan();
      const session = await publish(host, { privacy: 'open' });
      await as(joined).post(`/v1/sessions/${session.id}/join`).expect(200);

      const start = new Date(Date.now() + 96 * HOUR);
      start.setUTCMinutes(0, 0, 0);
      const { body: replacement } = await as(host)
        .post(`/v1/sessions/${session.id}/reschedule`, {
          start_time: start.toISOString(),
          end_time: new Date(start.getTime() + 2 * HOUR).toISOString(),
        })
        .expect(201);

      expect(await sessionsOf(watcher)).toEqual([session.id, replacement.id]);
      expect(await sessionsOf(joined)).toEqual([session.id]);
    });
  });

  describe('push delivery', () => {
    /** Registers a new device token for the user. */
    async function device(user: TestUser): Promise<string> {
      const token = `fcm-${randomUUID()}`;
      await as(user).put('/v1/me/device-token', { token }).expect(204);
      return token;
    }

    /** The user's notification of `type`, newest first. */
    const notificationOf = (user: TestUser, type: string) =>
      db
        .selectFrom('notifications')
        .select('id')
        .where('user_id', '=', user.id)
        .where('type', '=', type)
        .orderBy('sent_at', 'desc')
        .executeTakeFirstOrThrow()
        .then((n) => n.id);

    const deliveryJobs = (notificationId: string) =>
      sql<{ name: string }>`
        select name from pgboss.job
        where data->>'notification_id' = ${notificationId}
      `
        .execute(db)
        .then((result) => result.rows);

    const tokensOf = (user: TestUser) =>
      db
        .selectFrom('device_tokens')
        .select('token')
        .where('user_id', '=', user.id)
        .orderBy('token')
        .execute()
        .then((rows) => rows.map((r) => r.token));

    it('queues notification-delivery with each notification in its transaction, and a rollback leaves neither', async () => {
      const host = await onboarded();
      const guest = await onboarded();
      const session = await create(host);
      await as(guest).post(`/v1/sessions/${session.id}/join`).expect(200);
      const joinRequest = await notificationOf(host, 'join_request');
      await expect(deliveryJobs(joinRequest)).resolves.toEqual([
        { name: 'notification-delivery' },
      ]);

      let rolledBack = '';
      await expect(
        db.transaction().execute(async (trx) => {
          await notifications.notify(
            trx,
            { type: 'friend_request', actorId: guest.id },
            [host.id],
          );
          rolledBack = (
            await trx
              .selectFrom('notifications')
              .select('id')
              .where('user_id', '=', host.id)
              .where('type', '=', 'friend_request')
              .executeTakeFirstOrThrow()
          ).id;
          const queued = await sql`
            select id from pgboss.job where data->>'notification_id' = ${rolledBack}
          `.execute(trx);
          expect(queued.rows).toHaveLength(1);
          throw new Error('rolled back');
        }),
      ).rejects.toThrow('rolled back');
      await expect(
        db
          .selectFrom('notifications')
          .select('id')
          .where('id', '=', rolledBack)
          .execute(),
      ).resolves.toEqual([]);
      await expect(deliveryJobs(rolledBack)).resolves.toEqual([]);
    });

    it('queues no notification-delivery for a type that is never pushed', async () => {
      const host = await onboarded();
      const guest = await onboarded();
      const session = await create(host, { privacy: 'open' });
      await as(guest).post(`/v1/sessions/${session.id}/join`).expect(200);
      const joined = await notificationOf(host, 'participant_joined');
      await expect(deliveryJobs(joined)).resolves.toEqual([]);

      await as(guest).post('/v1/me/password-changed').expect(204);
      const changed = await notificationOf(guest, 'password_changed');
      await expect(deliveryJobs(changed)).resolves.toEqual([]);
    });

    it('delivers a burst without waiting for the next poll', async () => {
      const user = await onboarded();
      // More than the workers of the two apps that can run at once.
      const ids = Array.from({ length: 30 }, () => randomUUID());
      await db.transaction().execute(async (trx) => {
        await trx
          .insertInto('notifications')
          .values(
            ids.map((id) => ({
              id,
              user_id: user.id,
              type: 'session_updated',
              content: 'The host updated Badminton Doubles.',
            })),
          )
          .execute();
        await app.get(JobScheduler).deliverNotifications(trx, ids);
      });
      // One NOTIFY for the whole transaction; the workers poll every 30 s.
      await vi.waitFor(
        async () => {
          const { rows } = await sql`
            select id from pgboss.job
            where name = 'notification-delivery' and state <> 'completed'
              and data->>'notification_id' = any(${ids})
          `.execute(db);
          expect(rows).toEqual([]);
        },
        { timeout: 10_000, interval: 200 },
      );
    });

    it("pushes to each of the recipient's devices in the documented format", async () => {
      const host = await onboarded();
      const guest = await onboarded();
      const tokens = [await device(host), await device(host)];
      const session = await create(host);
      await as(guest).post(`/v1/sessions/${session.id}/join`).expect(200);
      const id = await notificationOf(host, 'join_request');

      await notifications.deliver({ notification_id: id });
      for (const token of tokens)
        expect(pushedFor(id)).toContainEqual({
          token,
          title: 'Badminton Doubles',
          body: 'Test asked to join Badminton Doubles.',
          data: {
            type: 'join_request',
            notification_id: id,
            session_id: session.id,
          },
          channelId: 'session_updates',
          tag: `session:${session.id}`,
          priority: 'high',
        });
      expect(new Set(pushedFor(id).map((m) => m.token))).toEqual(
        new Set(tokens),
      );
    });

    it("pushes the session's end with the attendance reminder only", async () => {
      const host = await onboarded();
      await device(host);
      const session = await create(host);
      const remind = async () => {
        const id = await insert(host, {
          type: 'session_reminder',
          session_id: session.id,
        });
        await notifications.deliver({ notification_id: id });
        return pushedFor(id)[0].data;
      };
      expect(await remind()).not.toHaveProperty('session_end_time');

      const end = new Date(Date.now() - 60_000);
      await setSession(session.id, {
        status: 'finished',
        start_time: new Date(end.getTime() - 2 * 3_600_000),
        end_time: end,
        confirmation_deadline: new Date(end.getTime() - 4 * 3_600_000),
      });
      expect(await remind()).toMatchObject({
        type: 'session_reminder',
        session_id: session.id,
        session_end_time: end.toISOString(),
      });
    });

    it('pushes nothing when the toggle is off, the type is not pushed, or the user has no devices', async () => {
      const host = await onboarded();
      const guest = await onboarded();
      await device(host);
      await as(host)
        .put('/v1/me/notification-settings', {
          items: [{ type: 'session_updates', is_enabled: false }],
        })
        .expect(200);
      const session = await create(host);
      await as(guest).post(`/v1/sessions/${session.id}/join`).expect(200);
      const toggledOff = await notificationOf(host, 'join_request');
      await notifications.deliver({ notification_id: toggledOff });
      expect(pushedFor(toggledOff)).toEqual([]);

      const other = await onboarded();
      await device(other);
      const open = await create(other, { privacy: 'open' });
      await as(guest).post(`/v1/sessions/${open.id}/join`).expect(200);
      const joined = await notificationOf(other, 'participant_joined');
      await notifications.deliver({ notification_id: joined });
      expect(pushedFor(joined)).toEqual([]);

      const noDevices = await onboarded();
      const third = await create(noDevices);
      await as(guest).post(`/v1/sessions/${third.id}/join`).expect(200);
      const request = await notificationOf(noDevices, 'join_request');
      await notifications.deliver({ notification_id: request });
      expect(pushedFor(request)).toEqual([]);
    });

    it('pushes nothing while the actor and the recipient are blocked, checked at delivery', async () => {
      const recipient = await onboarded();
      const actor = await onboarded();
      const token = await device(recipient);
      // The block commits with the notification, so the app's own worker
      // can't deliver it before the block either.
      const id = await db.transaction().execute(async (trx) => {
        await notifications.notify(
          trx,
          { type: 'friend_request', actorId: actor.id },
          [recipient.id],
        );
        await trx
          .insertInto('blocks')
          .values({ blocker_id: recipient.id, blocked_id: actor.id })
          .execute();
        return trx
          .selectFrom('notifications')
          .select('id')
          .where('user_id', '=', recipient.id)
          .where('type', '=', 'friend_request')
          .executeTakeFirstOrThrow()
          .then((n) => n.id);
      });

      await notifications.deliver({ notification_id: id });
      expect(pushedFor(id)).toEqual([]);

      await db
        .deleteFrom('blocks')
        .where('blocker_id', '=', recipient.id)
        .execute();
      await notifications.deliver({ notification_id: id });
      // The app's own worker may also deliver it once unblocked.
      expect(new Set(pushedFor(id).map((m) => m.token))).toEqual(
        new Set([token]),
      );
    });

    it('deletes tokens FCM no longer accepts, and throws on a transient error so the job retries', async () => {
      const host = await onboarded();
      const guest = await onboarded();
      const notRegistered = await device(host);
      const invalid = await device(host);
      const valid = await device(host);
      fcmAnswers.set(
        notRegistered,
        'messaging/registration-token-not-registered',
      );
      fcmAnswers.set(invalid, 'messaging/invalid-registration-token');
      const session = await create(host);
      await as(guest).post(`/v1/sessions/${session.id}/join`).expect(200);
      const id = await notificationOf(host, 'join_request');

      await notifications.deliver({ notification_id: id });
      await expect(tokensOf(host)).resolves.toEqual([valid]);

      fcmAnswers.set(valid, 'messaging/server-unavailable');
      await expect(
        notifications.deliver({ notification_id: id }),
      ).rejects.toThrow('FCM answered messaging/server-unavailable');
      await expect(tokensOf(host)).resolves.toEqual([valid]);
    });
  });
});
