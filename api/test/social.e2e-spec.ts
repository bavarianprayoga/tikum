import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { Kysely, sql, type Updateable } from 'kysely';
import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AppModule } from '../src/app.module.js';
import { setupApp } from '../src/app.setup.js';
import { ResponseSchemaInterceptor } from './response-schema.interceptor.js';
import type { Database } from '../src/database/executor.js';

const SUPABASE_URL = process.env.SUPABASE_URL!;
const SECRET_KEY = process.env.SUPABASE_SECRET_KEY!;
const HOUR = 60 * 60 * 1000;
const PIN = { lat: -6.2722, lng: 106.7183 };

interface TestUser {
  id: string;
  token: string;
  username: string;
}

/** Creates a confirmed user through the Auth admin API and signs it in. */
async function signUp(): Promise<Omit<TestUser, 'username'>> {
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

/** Lowercase letters and digits, unique per run, for usernames and names. */
const tag = () => `zq${randomUUID().replace(/-/g, '').slice(0, 8)}`;

describe('People and friends (e2e)', () => {
  let app: INestApplication<App>;
  let db: Kysely<Database>;
  let nearArea: number;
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
      delete: (url: string) => agent.delete(url).set(auth),
    };
  }

  async function onboarded(
    fields: { username?: string; name?: string } = {},
  ): Promise<TestUser> {
    const signed = await signUp();
    const username = fields.username ?? `s${signed.id.slice(0, 8)}`;
    const caller = { ...signed, username };
    users.push(caller);
    await as(caller)
      .post('/v1/me', { username, name: fields.name ?? 'Test' })
      .expect(201);
    return caller;
  }

  /** An `open` session starting `hours` from now. */
  async function create(host: TestUser, hours = 72, overrides: object = {}) {
    const start = new Date(Date.now() + hours * HOUR);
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
        min_participants: 2,
        max_participants: 10,
        privacy: 'open',
        auto_cancel: false,
        ...overrides,
      })
      .expect(201);
    return session as { id: string; start_time: string; name: string };
  }

  const befriend = (a: TestUser, b: TestUser, status = 'accepted') =>
    db
      .insertInto('friendships')
      .values({ requester_id: a.id, addressee_id: b.id, status })
      .returning('id')
      .executeTakeFirstOrThrow()
      .then((f) => f.id);

  /** No endpoint blocks yet (PR B), so blocks are rows. */
  const block = (blocker: TestUser, blocked: TestUser) =>
    db
      .insertInto('blocks')
      .values({ blocker_id: blocker.id, blocked_id: blocked.id })
      .execute();

  const join = (sessionId: string, user: TestUser) =>
    db
      .insertInto('participations')
      .values({
        session_id: sessionId,
        user_id: user.id,
        status: 'joined',
        joined_at: new Date(),
      })
      .execute();

  const askToJoin = (sessionId: string, user: TestUser) =>
    db
      .insertInto('join_requests')
      .values({
        session_id: sessionId,
        user_id: user.id,
        status: 'pending',
        requested_at: new Date(),
      })
      .execute();

  const setSession = (id: string, values: Updateable<Database['sessions']>) =>
    db.updateTable('sessions').set(values).where('id', '=', id).execute();

  const setFriendsVisibility = (user: TestUser, friends_visibility: string) =>
    as(user).patch('/v1/me', { friends_visibility }).expect(200);

  const softDelete = (user: TestUser) =>
    db
      .updateTable('profiles')
      .set({ deleted_at: new Date() })
      .where('id', '=', user.id)
      .execute();

  const pair = (a: TestUser, b: TestUser) =>
    db
      .selectFrom('friendships')
      .selectAll()
      .where(
        sql<boolean>`least(requester_id, addressee_id) = least(${a.id}::uuid, ${b.id}::uuid)`,
      )
      .where(
        sql<boolean>`greatest(requester_id, addressee_id) = greatest(${a.id}::uuid, ${b.id}::uuid)`,
      )
      .execute();

  /** The user's friend notifications in the feed, newest first. */
  async function friendsFeed(user: TestUser) {
    const { body } = await as(user)
      .get('/v1/notifications?tab=friends')
      .expect(200);
    return body.items as {
      type: string;
      content: string;
      session: unknown;
      actor: { id: string };
      needs_action: boolean;
      refs: Record<string, string>;
    }[];
  }

  const code =
    (expected: string) =>
    ({ body }: { body: { code: string } }) =>
      expect(body.code).toBe(expected);

  const ids = (items: { id: string }[]) => items.map((i) => i.id);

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
  });

  afterAll(async () => {
    const userIds = users.map((u) => u.id);
    const sessions = (
      await db
        .selectFrom('sessions')
        .select('id')
        .where('host_id', 'in', userIds)
        .execute()
    ).map((s) => s.id);
    await db
      .deleteFrom('notifications')
      .where((eb) =>
        eb.or([
          eb('user_id', 'in', userIds),
          eb('actor_id', 'in', userIds),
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
    }
    await db
      .deleteFrom('friendships')
      .where((eb) =>
        eb.or([
          eb('requester_id', 'in', userIds),
          eb('addressee_id', 'in', userIds),
        ]),
      )
      .execute();
    await db
      .deleteFrom('blocks')
      .where((eb) =>
        eb.or([
          eb('blocker_id', 'in', userIds),
          eb('blocked_id', 'in', userIds),
        ]),
      )
      .execute();
    await db
      .deleteFrom('participations')
      .where('user_id', 'in', userIds)
      .execute();
    await db
      .deleteFrom('join_requests')
      .where('user_id', 'in', userIds)
      .execute();
    await db
      .deleteFrom('notification_settings')
      .where('user_id', 'in', userIds)
      .execute();
    for (const id of userIds)
      await fetch(`${SUPABASE_URL}/auth/v1/admin/users/${id}`, {
        method: 'DELETE',
        headers: { apikey: SECRET_KEY },
      });
    await app.close();
  });

  describe('GET /users', () => {
    it('says how the caller relates to each person, and which friendship to act on', async () => {
      const t = tag();
      const caller = await onboarded();
      const other = await onboarded({ username: `${t}o` });
      const seenBy = async (viewer: TestUser, person: TestUser, q: string) => {
        const { body } = await as(viewer).get(`/v1/users?q=${q}`).expect(200);
        const item = body.items.find((u: { id: string }) => u.id === person.id);
        const { body: profile } = await as(viewer)
          .get(`/v1/users/${person.id}`)
          .expect(200);
        expect(profile.relationship).toBe(item.relationship);
        expect(profile.friendship?.id ?? null).toBe(item.friendship_id);
        return [item.relationship, item.friendship_id];
      };
      const byCaller = () => seenBy(caller, other, t);

      expect(await byCaller()).toEqual(['none', null]);
      const { body: request } = await as(caller)
        .post('/v1/friends', { user_id: other.id })
        .expect(201);
      expect(request.user.relationship).toBe('request_sent');
      expect(await byCaller()).toEqual(['request_sent', request.id]);
      expect(await seenBy(other, caller, caller.username!)).toEqual([
        'request_received',
        request.id,
      ]);
      const { body: accepted } = await as(other)
        .patch(`/v1/friends/${request.id}`, { status: 'accepted' })
        .expect(200);
      expect(accepted.user.relationship).toBe('friends');
      expect(await byCaller()).toEqual(['friends', request.id]);

      // The block ends the friendship; only the blocker is told.
      await as(caller).post('/v1/blocks', { user_id: other.id }).expect(201);
      const { body: blocked } = await as(caller)
        .get(`/v1/users/${other.id}`)
        .expect(200);
      expect(blocked).toMatchObject({
        relationship: 'blocked',
        is_blocked: true,
        friendship: null,
      });
      await as(caller).delete(`/v1/blocks/${other.id}`).expect(204);
      expect(await byCaller()).toEqual(['none', null]);
    });

    it('lists username prefix matches by username, then name matches by name, with mutual friends', async () => {
      const t = tag();
      const caller = await onboarded({ username: `${t}self` });
      const b = await onboarded({ username: `${t}b`, name: 'Zed' });
      const a = await onboarded({ username: `${t}a`, name: 'Yan' });
      // Matches both ways, listed once in the username group.
      const c = await onboarded({ username: `${t}c`, name: `Ana ${t}` });
      const bob = await onboarded({ name: `Bob ${t}` });
      const ann = await onboarded({ name: `Ann ${t}` });
      const [m1, m2] = [await onboarded(), await onboarded()];
      await befriend(caller, m1);
      await befriend(m2, caller);
      await befriend(b, m1);
      await befriend(m2, b);
      await befriend(a, m1, 'pending');

      const { body } = await as(caller).get(`/v1/users?q=${t}`).expect(200);
      expect(ids(body.items)).toEqual([a.id, b.id, c.id, ann.id, bob.id]);
      expect(body.next_cursor).toBeNull();
      expect(body.items[1]).toEqual({
        id: b.id,
        username: `${t}b`,
        name: 'Zed',
        photo_path: null,
        photo_url: null,
        relationship: 'none',
        is_friend: false,
        mutual_friends_count: 2,
        friendship_id: null,
      });
      expect(body.items[0].mutual_friends_count).toBe(0);

      // A leading @ is ignored, and case doesn't matter.
      const { body: at } = await as(caller)
        .get(`/v1/users?q=@${t.toUpperCase()}`)
        .expect(200);
      expect(ids(at.items)).toEqual(ids(body.items));

      // Pages follow the same order across both groups.
      const seen: string[] = [];
      let cursor: string | null = null;
      do {
        const query: string = cursor ? `&cursor=${cursor}` : '';
        const { body: page } = await as(caller)
          .get(`/v1/users?q=${t}&limit=2${query}`)
          .expect(200);
        seen.push(...ids(page.items));
        cursor = page.next_cursor;
      } while (cursor);
      expect(seen).toEqual(ids(body.items));
    });

    it('matches % and _ literally', async () => {
      const t = tag();
      const caller = await onboarded();
      await onboarded({ name: `Ann ${t}` });
      const literal = await onboarded({ name: `W_${t}` });

      const search = (q: string) =>
        as(caller)
          .get(`/v1/users?q=${encodeURIComponent(q)}`)
          .expect(200)
          .then(({ body }) => ids(body.items));
      expect(await search(`_${t}`)).toEqual([literal.id]);
      expect(await search(`%${t}`)).toEqual([]);
    });

    it('leaves out the caller, deleted profiles and blocks either way', async () => {
      const t = tag();
      const caller = await onboarded({ username: `${t}a` });
      const visible = await onboarded({ username: `${t}b` });
      const blocked = await onboarded({ username: `${t}c` });
      const blocker = await onboarded({ username: `${t}d` });
      const deleted = await onboarded({ username: `${t}e` });
      await block(caller, blocked);
      await block(blocker, caller);
      await softDelete(deleted);

      const { body } = await as(caller).get(`/v1/users?q=${t}`).expect(200);
      expect(ids(body.items)).toEqual([visible.id]);
    });

    it('needs q of 2 characters without the @, and its own cursor', async () => {
      const caller = await onboarded();
      for (const query of ['', '?q=a', '?q=%40a', '?q=ab&cursor=garbage'])
        await as(caller)
          .get(`/v1/users${query}`)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
    });

    it('answers 400, not 500, for a null character and a cursor of year 0', async () => {
      const caller = await onboarded();
      const cursor = (key: unknown[]) =>
        Buffer.from(JSON.stringify(key)).toString('base64url');
      for (const path of [
        '/v1/users?q=ab%00',
        `/v1/users?q=ab&cursor=${cursor([1, 'a\0b', caller.id])}`,
        `/v1/blocks?cursor=${cursor(['0000-01-01T00:00:00Z', caller.id])}`,
      ])
        await as(caller)
          .get(path)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
      await as(caller)
        .patch('/v1/me', { name: 'a\0b' })
        .expect(400)
        .expect(code('VALIDATION_FAILED'));
    });
  });

  describe('GET /users/suggestions', () => {
    it('ranks people from shared sessions by count, then the latest shared session', async () => {
      const caller = await onboarded();
      const host = await onboarded();
      await befriend(host, caller);
      const mine = await create(caller, 72);
      const later = await create(host, 96, { name: 'Morning Run 5K' });
      await join(later.id, caller);

      const both = await onboarded();
      const onlyMine = await onboarded();
      const onlyLater = await onboarded();
      await join(mine.id, both);
      await join(later.id, both);
      await join(mine.id, onlyMine);
      await join(later.id, onlyLater);
      // A cancelled session counts for nobody, though it's the latest.
      const onlyCancelled = await onboarded();
      const cancelled = await create(caller, 120);
      await join(cancelled.id, both);
      await join(cancelled.id, onlyCancelled);
      await db
        .updateTable('sessions')
        .set({ status: 'cancelled', cancel_reason: 'Rain' })
        .where('id', '=', cancelled.id)
        .execute();
      // Nor does a rescheduled one: its replacement counts instead.
      const rescheduled = await create(caller, 144);
      await join(rescheduled.id, both);
      await db
        .updateTable('sessions')
        .set({ status: 'rescheduled' })
        .where('id', '=', rescheduled.id)
        .execute();

      // Excluded: a pending participant, requests either way, blocks either
      // way, a deleted profile, and the friend who hosts `later`.
      const pending = await onboarded();
      const requested = await onboarded();
      const requester = await onboarded();
      const blocked = await onboarded();
      const blocker = await onboarded();
      const deleted = await onboarded();
      await askToJoin(mine.id, pending);
      for (const u of [requested, requester, blocked, blocker, deleted])
        await join(mine.id, u);
      await befriend(caller, requested, 'pending');
      await befriend(requester, caller, 'pending');
      await block(caller, blocked);
      await block(blocker, caller);
      await softDelete(deleted);

      const { body } = await as(caller)
        .get('/v1/users/suggestions')
        .expect(200);
      expect(
        body.items.map((s: { user: { id: string } }) => s.user.id),
      ).toEqual([both.id, onlyLater.id, onlyMine.id]);
      expect(body.items[0]).toEqual({
        user: {
          id: both.id,
          username: both.username,
          name: 'Test',
          photo_path: null,
          photo_url: null,
          relationship: 'none',
          is_friend: false,
        },
        shared_session_count: 2,
        last_shared_session: {
          id: later.id,
          name: 'Morning Run 5K',
          status: 'open',
          category: { id: 1, name: 'Sports', slug: 'sports' },
          custom_category: null,
          start_time: later.start_time,
          end_time: expect.any(String),
          place_name: 'GOR Bintaro',
          area: expect.objectContaining({ id: nearArea }),
          cover_photo_url: null,
        },
      });
      expect(body.items[2].shared_session_count).toBe(1);
      expect(body.items[2].last_shared_session.id).toBe(mine.id);
      expect(body).not.toHaveProperty('next_cursor');

      const { body: limited } = await as(caller)
        .get('/v1/users/suggestions?limit=1')
        .expect(200);
      expect(limited.items).toHaveLength(1);
      await as(caller)
        .get('/v1/users/suggestions?limit=51')
        .expect(400)
        .expect(code('VALIDATION_FAILED'));
    });
  });

  describe('GET /users/{id}', () => {
    it('returns the profile with its record, friendship and hosting_soon', async () => {
      const viewer = await onboarded();
      const user = await onboarded({ name: 'Raka' });
      const friendshipId = await befriend(viewer, user, 'pending');
      const mutual = await onboarded();
      await befriend(viewer, mutual);
      await befriend(mutual, user);
      const later = await create(user, 72);
      const soon = await create(user, 48);
      const cancelled = await create(user, 24);
      await setSession(cancelled.id, {
        status: 'cancelled',
        cancel_reason: 'Rain',
      });
      await as(user)
        .post('/v1/sessions', { status: 'draft', name: 'Draft' })
        .expect(201);
      const finished = await create(user, 120);
      await setSession(finished.id, { status: 'finished' });

      const { body } = await as(viewer).get(`/v1/users/${user.id}`).expect(200);
      expect(body).toEqual({
        id: user.id,
        username: user.username,
        name: 'Raka',
        photo_path: null,
        photo_url: null,
        relationship: 'request_sent',
        is_friend: false,
        interests: [],
        hosted_count: 1,
        attended_count: 0,
        attendance_recorded_count: 0,
        friends_count: 1,
        mutual_friends_count: 1,
        friendship: {
          id: friendshipId,
          status: 'pending',
          direction: 'outgoing',
          user: expect.objectContaining({ id: user.id, is_friend: false }),
          created_at: expect.any(String),
        },
        mutual_friends: [
          {
            id: mutual.id,
            username: mutual.username,
            name: 'Test',
            photo_path: null,
            photo_url: null,
            relationship: 'friends',
            is_friend: true,
          },
        ],
        is_blocked: false,
        can_see_friends: false,
        hosting_soon: [
          expect.objectContaining({ id: soon.id }),
          expect.objectContaining({ id: later.id }),
        ],
        created_at: expect.any(String),
      });

      const { body: back } = await as(user)
        .get(`/v1/users/${viewer.id}`)
        .expect(200);
      expect(back.friendship).toMatchObject({
        id: friendshipId,
        direction: 'incoming',
        user: { id: viewer.id },
      });
    });

    it('hides the profile from the blocked user, and shows the blocker is_blocked without sessions', async () => {
      const blocker = await onboarded();
      const blocked = await onboarded();
      await create(blocked);
      await block(blocker, blocked);

      await as(blocked)
        .get(`/v1/users/${blocker.id}`)
        .expect(404)
        .expect(code('NOT_FOUND'));
      const { body } = await as(blocker)
        .get(`/v1/users/${blocked.id}`)
        .expect(200);
      expect(body.is_blocked).toBe(true);
      expect(body.hosting_soon).toEqual([]);
    });

    it("shows an upcoming friend_only session only to its host and the host's friends", async () => {
      const [host, friend, stranger] = await Promise.all([
        onboarded(),
        onboarded(),
        onboarded(),
      ]);
      await befriend(host, friend);
      const closed = await create(host, 24, { privacy: 'friend_only' });
      const open = await create(host, 48);
      const hostingSoon = async (viewer: TestUser) =>
        ids(
          (await as(viewer).get(`/v1/users/${host.id}`).expect(200)).body
            .hosting_soon,
        );

      expect(await hostingSoon(stranger)).toEqual([open.id]);
      for (const viewer of [host, friend])
        expect(await hostingSoon(viewer)).toEqual([closed.id, open.id]);
    });

    it('returns the same shape for the caller', async () => {
      const caller = await onboarded();
      await befriend(caller, await onboarded());
      const { body } = await as(caller)
        .get(`/v1/users/${caller.id}`)
        .expect(200);
      expect(body).toMatchObject({
        id: caller.id,
        friendship: null,
        is_blocked: false,
        mutual_friends_count: 0,
        mutual_friends: [],
        friends_count: 1,
      });
    });

    it('answers 404 for unknown and deleted users, 400 for a malformed id', async () => {
      const caller = await onboarded();
      const deleted = await onboarded();
      await softDelete(deleted);
      for (const id of [randomUUID(), deleted.id])
        await as(caller)
          .get(`/v1/users/${id}`)
          .expect(404)
          .expect(code('NOT_FOUND'));
      await as(caller)
        .get('/v1/users/nope')
        .expect(400)
        .expect(code('VALIDATION_FAILED'));
    });

    it('names up to 3 mutual friends by name whatever friends_visibility, but not to a caller who blocked the user', async () => {
      const viewer = await onboarded();
      const user = await onboarded();
      const ann = await onboarded({ name: 'Ann' });
      const bob = await onboarded({ name: 'Bob' });
      const cy = await onboarded({ name: 'Cy' });
      const dee = await onboarded({ name: 'Dee' });
      for (const m of [dee, bob, cy, ann]) {
        await befriend(viewer, m);
        await befriend(m, user);
      }
      await befriend(user, await onboarded({ name: 'Eve' }));
      const profile = async () =>
        (await as(viewer).get(`/v1/users/${user.id}`).expect(200)).body as {
          mutual_friends_count: number;
          mutual_friends: { id: string }[];
          can_see_friends: boolean;
        };

      // The setting keeps the full list from the caller, not the caller's
      // own friends.
      for (const visibility of ['friends', 'nobody']) {
        await setFriendsVisibility(user, visibility);
        const body = await profile();
        expect(body.can_see_friends).toBe(false);
        expect(body.mutual_friends_count).toBe(4);
        expect(ids(body.mutual_friends)).toEqual([ann.id, bob.id, cy.id]);
      }
      await block(viewer, user);
      expect((await profile()).mutual_friends).toEqual([]);
    });

    it('tells the caller whether friends_visibility, friends only by default, lets them see the friends list', async () => {
      const owner = await onboarded();
      const friend = await onboarded();
      const stranger = await onboarded();
      await befriend(owner, friend);
      const canSee = async (viewer: TestUser) =>
        (await as(viewer).get(`/v1/users/${owner.id}`).expect(200)).body
          .can_see_friends as boolean;

      expect([
        await canSee(friend),
        await canSee(stranger),
        await canSee(owner),
      ]).toEqual([true, false, true]);
      await setFriendsVisibility(owner, 'everyone');
      expect(await canSee(stranger)).toBe(true);
      await setFriendsVisibility(owner, 'nobody');
      expect([await canSee(friend), await canSee(owner)]).toEqual([
        false,
        true,
      ]);
    });
  });

  describe('GET /users/{id}/friends', () => {
    it('lists the caller, then their friends, then the others, each by name, page by page', async () => {
      const owner = await onboarded();
      const viewer = await onboarded({ name: 'Zoe' });
      const yan = await onboarded({ name: 'Yan' });
      const xia = await onboarded({ name: 'Xia' });
      const ann = await onboarded({ name: 'Ann' });
      const bob = await onboarded({ name: 'Bob' });
      const pending = await onboarded({ name: 'Pat' });
      const gone = await onboarded({ name: 'Gus' });
      const blocker = await onboarded({ name: 'Bea' });
      for (const u of [viewer, yan, ann, gone, blocker])
        await befriend(owner, u);
      for (const u of [xia, bob]) await befriend(u, owner);
      await befriend(pending, owner, 'pending');
      await befriend(viewer, yan);
      await befriend(xia, viewer);
      await befriend(ann, yan);
      await softDelete(gone);
      await block(blocker, viewer);

      const url = `/v1/users/${owner.id}/friends?limit=3`;
      const { body: first } = await as(viewer).get(url).expect(200);
      expect(ids(first.items)).toEqual([viewer.id, xia.id, yan.id]);
      expect(first.items[0]).toMatchObject({
        is_friend: false,
        mutual_friends_count: 0,
      });
      expect(first.items[1]).toEqual({
        id: xia.id,
        username: xia.username,
        name: 'Xia',
        photo_path: null,
        photo_url: null,
        relationship: 'friends',
        is_friend: true,
        mutual_friends_count: 1,
      });

      const { body: second } = await as(viewer)
        .get(`${url}&cursor=${first.next_cursor}`)
        .expect(200);
      expect(ids(second.items)).toEqual([ann.id, bob.id]);
      expect(second.items[0]).toMatchObject({
        is_friend: false,
        mutual_friends_count: 2,
      });
      expect(second.next_cursor).toBeNull();
    });

    it('filters by q like GET /friends', async () => {
      const t = tag();
      const owner = await onboarded();
      const viewer = await onboarded();
      const ana = await onboarded({ name: `Ana ${t}` });
      const bo = await onboarded({ username: `${t}bo`, name: 'Bo' });
      for (const u of [ana, bo, await onboarded({ name: 'Cy' })])
        await befriend(owner, u);
      await setFriendsVisibility(owner, 'everyone');

      const { body } = await as(viewer)
        .get(`/v1/users/${owner.id}/friends?q=@${t}`)
        .expect(200);
      expect(ids(body.items)).toEqual([ana.id, bo.id]);
      await as(viewer)
        .get(`/v1/users/${owner.id}/friends?q=a`)
        .expect(400)
        .expect(code('VALIDATION_FAILED'));
    });

    it('answers 403 FRIENDS_HIDDEN when friends_visibility shuts the caller out, never for the owner', async () => {
      const owner = await onboarded();
      const friend = await onboarded();
      const stranger = await onboarded();
      await befriend(owner, friend);
      const url = `/v1/users/${owner.id}/friends`;

      await setFriendsVisibility(owner, 'friends');
      await as(stranger).get(url).expect(403).expect(code('FRIENDS_HIDDEN'));
      await as(friend).get(url).expect(200);
      await setFriendsVisibility(owner, 'nobody');
      await as(friend).get(url).expect(403).expect(code('FRIENDS_HIDDEN'));
      const { body } = await as(owner).get(url).expect(200);
      expect(ids(body.items)).toEqual([friend.id]);
    });

    it('lists nothing to a caller who blocked the user, and answers 404 like the profile', async () => {
      const owner = await onboarded();
      const blocker = await onboarded();
      const blocked = await onboarded();
      const deleted = await onboarded();
      await befriend(owner, await onboarded());
      await setFriendsVisibility(owner, 'everyone');
      await softDelete(deleted);
      await block(blocker, owner);
      await block(owner, blocked);

      await as(blocker)
        .get(`/v1/users/${owner.id}/friends`)
        .expect(200)
        .expect(({ body }) =>
          expect(body).toEqual({ items: [], next_cursor: null }),
        );
      for (const [caller, id] of [
        [blocked, owner.id],
        [owner, deleted.id],
        [owner, randomUUID()],
      ] as const)
        await as(caller)
          .get(`/v1/users/${id}/friends`)
          .expect(404)
          .expect(code('NOT_FOUND'));
    });
  });

  describe('GET /users/{id}/sessions', () => {
    const attend = (sessionId: string, user: TestUser, attended: boolean) =>
      db
        .updateTable('participations')
        .set({ attended })
        .where('session_id', '=', sessionId)
        .where('user_id', '=', user.id)
        .execute();

    it('lists the sessions the user attended, newest first, page by page, matching attended_count', async () => {
      const host = await onboarded();
      const user = await onboarded();
      const viewer = await onboarded();
      const early = await create(host, 24);
      const mid = await create(host, 48);
      const late = await create(host, 72);
      const missed = await create(host, 96);
      const unrecorded = await create(host, 100);
      const cancelled = await create(host, 110);
      const own = await create(user, 120);
      for (const s of [early, mid, late, missed, unrecorded, cancelled])
        await join(s.id, user);
      for (const s of [early, mid, late, missed, unrecorded, own])
        await setSession(s.id, { status: 'finished' });
      await setSession(cancelled.id, {
        status: 'cancelled',
        cancel_reason: 'Rain',
      });
      for (const s of [early, mid, late, cancelled])
        await attend(s.id, user, true);
      await attend(missed.id, user, false);
      await attend(own.id, user, true);

      const url = `/v1/users/${user.id}/sessions?role=attended&limit=2`;
      const { body: first } = await as(viewer).get(url).expect(200);
      expect(ids(first.items)).toEqual([late.id, mid.id]);
      expect(first.items[0]).toMatchObject({
        id: late.id,
        name: 'Badminton Doubles',
        status: 'finished',
      });
      const { body: second } = await as(viewer)
        .get(`${url}&cursor=${first.next_cursor}`)
        .expect(200);
      expect(ids(second.items)).toEqual([early.id]);
      expect(second.next_cursor).toBeNull();

      const { body: profile } = await as(viewer)
        .get(`/v1/users/${user.id}`)
        .expect(200);
      expect(profile.attended_count).toBe(3);
    });

    it('lists the finished sessions the user hosted, and nothing once the caller blocked them', async () => {
      const user = await onboarded();
      const viewer = await onboarded();
      const a = await create(user, 24);
      const b = await create(user, 48);
      await create(user, 72);
      for (const s of [a, b]) await setSession(s.id, { status: 'finished' });
      const url = (role: string) =>
        `/v1/users/${user.id}/sessions?role=${role}`;

      const { body } = await as(viewer).get(url('hosted')).expect(200);
      expect(ids(body.items)).toEqual([b.id, a.id]);

      await block(viewer, user);
      for (const role of ['hosted', 'attended'])
        await as(viewer)
          .get(url(role))
          .expect(200)
          .expect(({ body }) => expect(body.items).toEqual([]));
    });

    it("lists a friend_only session only to its host, the host's friends and the user", async () => {
      const host = await onboarded();
      const user = await onboarded();
      const hostFriend = await onboarded();
      const stranger = await onboarded();
      await befriend(host, user);
      await befriend(hostFriend, host);
      const open = await create(host, 24);
      const closed = await create(host, 48, { privacy: 'friend_only' });
      for (const s of [open, closed]) {
        await join(s.id, user);
        await setSession(s.id, { status: 'finished' });
        await attend(s.id, user, true);
      }
      const listed = async (viewer: TestUser, of: TestUser, role: string) =>
        ids(
          (
            await as(viewer)
              .get(`/v1/users/${of.id}/sessions?role=${role}`)
              .expect(200)
          ).body.items,
        );

      expect(await listed(stranger, user, 'attended')).toEqual([open.id]);
      for (const viewer of [host, hostFriend, user])
        expect(await listed(viewer, user, 'attended')).toEqual([
          closed.id,
          open.id,
        ]);
      expect(await listed(stranger, host, 'hosted')).toEqual([open.id]);
    });

    it('answers 404 like the profile, and 400 without a known role', async () => {
      const user = await onboarded();
      const blocked = await onboarded();
      const deleted = await onboarded();
      await softDelete(deleted);
      await block(user, blocked);

      for (const [caller, id] of [
        [blocked, user.id],
        [user, deleted.id],
        [user, randomUUID()],
      ] as const)
        await as(caller)
          .get(`/v1/users/${id}/sessions?role=hosted`)
          .expect(404)
          .expect(code('NOT_FOUND'));
      for (const query of ['', '?role=joined'])
        await as(user)
          .get(`/v1/users/${user.id}/sessions${query}`)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
    });
  });

  describe('POST /friends', () => {
    it('sends a request the addressee sees in the feed, and a repeat changes nothing', async () => {
      const caller = await onboarded({ name: 'Tika' });
      const user = await onboarded();

      const { body } = await as(caller)
        .post('/v1/friends', { user_id: user.id })
        .expect(201);
      expect(body).toEqual({
        id: expect.any(String),
        status: 'pending',
        direction: 'outgoing',
        user: {
          id: user.id,
          username: user.username,
          name: 'Test',
          photo_path: null,
          photo_url: null,
          relationship: 'request_sent',
          is_friend: false,
        },
        created_at: expect.any(String),
      });
      const feed = await friendsFeed(user);
      expect(feed).toEqual([
        expect.objectContaining({
          type: 'friend_request',
          content: 'Tika sent you a friend request.',
          session: null,
          actor: expect.objectContaining({ id: caller.id }),
          needs_action: true,
          refs: { friendship_id: body.id },
        }),
      ]);

      const { body: again } = await as(caller)
        .post('/v1/friends', { user_id: user.id })
        .expect(200);
      expect(again).toEqual(body);
      expect(await friendsFeed(user)).toHaveLength(1);
    });

    it('notifies at most once a day about requests one person cancels and sends again', async () => {
      const caller = await onboarded();
      const user = await onboarded();
      const request = async (from: TestUser) => {
        const { body } = await as(from)
          .post('/v1/friends', { user_id: user.id })
          .expect(201);
        return body.id as string;
      };
      const cancel = (id: string) =>
        as(caller).delete(`/v1/friends/${id}`).expect(204);

      await cancel(await request(caller));
      const again = await request(caller);
      // The first notification answers the request that waits now.
      expect(await friendsFeed(user)).toEqual([
        expect.objectContaining({
          type: 'friend_request',
          needs_action: true,
          refs: { friendship_id: again },
        }),
      ]);

      await request(await onboarded());
      expect(await friendsFeed(user)).toHaveLength(2);

      await db
        .updateTable('notifications')
        .set({ sent_at: new Date(Date.now() - 24 * HOUR - 60_000) })
        .where('user_id', '=', user.id)
        .where('actor_id', '=', caller.id)
        .execute();
      await cancel(again);
      await request(caller);
      // Both of the caller's notifications match the request: the last asks.
      expect(await friendsFeed(user)).toMatchObject([
        { actor: { id: caller.id }, needs_action: true },
        { needs_action: true },
        { actor: { id: caller.id }, needs_action: false },
      ]);
    });

    it("accepts the other user's request instead of sending one back", async () => {
      const requester = await onboarded();
      const caller = await onboarded({ name: 'Dimas' });
      const { body: sent } = await as(requester)
        .post('/v1/friends', { user_id: caller.id })
        .expect(201);

      const { body } = await as(caller)
        .post('/v1/friends', { user_id: requester.id })
        .expect(200);
      expect(body).toMatchObject({
        id: sent.id,
        status: 'accepted',
        direction: 'incoming',
        user: { id: requester.id, is_friend: true },
      });
      expect(await friendsFeed(requester)).toEqual([
        expect.objectContaining({
          type: 'friend_accepted',
          content: 'Dimas accepted your friend request.',
          needs_action: false,
          refs: { friendship_id: sent.id },
        }),
      ]);
      const [request] = await friendsFeed(caller);
      expect(request).toMatchObject({
        type: 'friend_request',
        needs_action: false,
      });

      for (const [from, to] of [
        [caller, requester],
        [requester, caller],
      ])
        await as(from)
          .post('/v1/friends', { user_id: to.id })
          .expect(409)
          .expect(code('ALREADY_FRIENDS'));
      expect(await friendsFeed(requester)).toHaveLength(1);
    });

    it('settles requests sent both ways at once on one accepted friendship', async () => {
      const a = await onboarded();
      const b = await onboarded();
      const responses = await Promise.all([
        as(a).post('/v1/friends', { user_id: b.id }),
        as(b).post('/v1/friends', { user_id: a.id }),
      ]);
      expect(responses.map((r) => r.status).sort((x, y) => x - y)).toEqual([
        200, 201,
      ]);
      const rows = await pair(a, b);
      expect(rows).toHaveLength(1);
      expect(rows[0].status).toBe('accepted');
      const types = [
        ...(await friendsFeed(a)).map((n) => n.type),
        ...(await friendsFeed(b)).map((n) => n.type),
      ].sort();
      expect(types).toEqual(['friend_accepted', 'friend_request']);
    });

    it('refuses the caller, unknown and deleted users, and blocks either way', async () => {
      const caller = await onboarded();
      await as(caller)
        .post('/v1/friends', { user_id: caller.id })
        .expect(400)
        .expect(code('VALIDATION_FAILED'));

      const deleted = await onboarded();
      await softDelete(deleted);
      const blocked = await onboarded();
      const blocker = await onboarded();
      await block(caller, blocked);
      await block(blocker, caller);
      for (const id of [randomUUID(), deleted.id, blocked.id, blocker.id])
        await as(caller)
          .post('/v1/friends', { user_id: id })
          .expect(404)
          .expect(code('NOT_FOUND'));
      expect(await pair(caller, blocked)).toEqual([]);
      expect(await pair(caller, blocker)).toEqual([]);

      for (const body of [
        {},
        { user_id: 'nope' },
        { user_id: randomUUID(), x: 1 },
      ])
        await as(caller)
          .post('/v1/friends', body)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
    });
  });

  describe('PATCH /friends/{id}', () => {
    it('lets only the addressee accept, once', async () => {
      const requester = await onboarded();
      const addressee = await onboarded({ name: 'Sari' });
      const stranger = await onboarded();
      const { body: sent } = await as(requester)
        .post('/v1/friends', { user_id: addressee.id })
        .expect(201);
      const url = `/v1/friends/${sent.id}`;

      for (const caller of [requester, stranger])
        await as(caller)
          .patch(url, { status: 'accepted' })
          .expect(404)
          .expect(code('NOT_FOUND'));
      await as(addressee)
        .patch(url, { status: 'pending' })
        .expect(400)
        .expect(code('VALIDATION_FAILED'));

      const { body } = await as(addressee)
        .patch(url, { status: 'accepted' })
        .expect(200);
      expect(body).toMatchObject({
        id: sent.id,
        status: 'accepted',
        direction: 'incoming',
        user: { id: requester.id, is_friend: true },
      });
      expect(await friendsFeed(requester)).toEqual([
        expect.objectContaining({
          type: 'friend_accepted',
          content: 'Sari accepted your friend request.',
          refs: { friendship_id: sent.id },
        }),
      ]);
      expect((await friendsFeed(addressee))[0].needs_action).toBe(false);

      await as(addressee)
        .patch(url, { status: 'accepted' })
        .expect(409)
        .expect(code('REQUEST_NOT_PENDING'));
      expect(await friendsFeed(requester)).toHaveLength(1);
    });

    it('answers 404 for an unknown id and 400 for a malformed one', async () => {
      const caller = await onboarded();
      await as(caller)
        .patch(`/v1/friends/${randomUUID()}`, { status: 'accepted' })
        .expect(404);
      await as(caller)
        .patch('/v1/friends/nope', { status: 'accepted' })
        .expect(400)
        .expect(code('VALIDATION_FAILED'));
    });
  });

  describe('DELETE /friends/{id}', () => {
    it('lets either party remove the friendship, notifying nobody', async () => {
      const requester = await onboarded();
      const addressee = await onboarded();
      const stranger = await onboarded();
      const { body: sent } = await as(requester)
        .post('/v1/friends', { user_id: addressee.id })
        .expect(201);

      await as(stranger)
        .delete(`/v1/friends/${sent.id}`)
        .expect(404)
        .expect(code('NOT_FOUND'));
      await as(addressee).delete(`/v1/friends/${sent.id}`).expect(204);
      expect(await pair(requester, addressee)).toEqual([]);
      expect(await friendsFeed(addressee)).toEqual([
        expect.objectContaining({
          type: 'friend_request',
          needs_action: false,
          refs: {},
        }),
      ]);
      expect(await friendsFeed(requester)).toEqual([]);
      await as(addressee).delete(`/v1/friends/${sent.id}`).expect(404);

      // Unfriending works for the requester too.
      const id = await befriend(requester, addressee);
      await as(requester).delete(`/v1/friends/${id}`).expect(204);
      expect(await pair(requester, addressee)).toEqual([]);
      await as(requester)
        .delete('/v1/friends/nope')
        .expect(400)
        .expect(code('VALIDATION_FAILED'));
    });

    it('keeps a friendship when a cancel or decline comes after the request was accepted', async () => {
      const requester = await onboarded();
      const addressee = await onboarded();
      const id = await befriend(requester, addressee);
      for (const user of [requester, addressee])
        await as(user)
          .delete(`/v1/friends/${id}?status=pending`)
          .expect(409)
          .expect(code('REQUEST_NOT_PENDING'));
      expect(await pair(requester, addressee)).toHaveLength(1);

      const other = await onboarded();
      const { body: sent } = await as(requester)
        .post('/v1/friends', { user_id: other.id })
        .expect(201);
      await as(requester)
        .delete(`/v1/friends/${sent.id}?status=pending`)
        .expect(204);
      expect(await pair(requester, other)).toEqual([]);
    });

    it('does not let a former friend into a friend_only session through an earlier invitation', async () => {
      const host = await onboarded();
      const guest = await onboarded();
      const id = await befriend(host, guest);
      const invite = async (overrides: object) => {
        const session = await create(host, 72, overrides);
        const { body } = await as(host)
          .post(`/v1/sessions/${session.id}/invitations`, {
            user_ids: [guest.id],
          })
          .expect(201);
        return { session, invitation: body.items[0].id as string };
      };
      const pending = await invite({ privacy: 'friend_only' });
      const declined = await invite({ privacy: 'friend_only' });
      const open = await invite({ privacy: 'open' });
      const respond = (invitation: string, status: string) =>
        as(guest).patch(`/v1/invitations/${invitation}`, { status });
      await respond(declined.invitation, 'declined').expect(200);

      await as(host).delete(`/v1/friends/${id}`).expect(204);

      for (const { session, invitation } of [pending, declined]) {
        await respond(invitation, 'accepted')
          .expect(409)
          .expect(code('INVALID_TRANSITION'));
        await as(guest)
          .post(`/v1/sessions/${session.id}/join`)
          .expect(403)
          .expect(code('NOT_FRIEND_OF_HOST'));
      }
      // Invitations to other sessions stay.
      await respond(open.invitation, 'accepted').expect(200);
    });
  });

  describe('GET /friends', () => {
    it('lists friends by name with their next visible session, page by page', async () => {
      const caller = await onboarded();
      const budi = await onboarded({ name: 'Budi' });
      const ana = await onboarded({ name: 'Ana' });
      const citra = await onboarded({ name: 'Citra' });
      await befriend(caller, budi);
      await befriend(ana, caller);
      await befriend(caller, citra);
      await befriend(caller, await onboarded({ name: 'Aaron' }), 'pending');

      // Budi hosts one session and joined an earlier one hosted by `other`.
      const other = await onboarded();
      const hosted = await create(budi, 72);
      const joined = await create(other, 48);
      await join(joined.id, budi);
      const cancelled = await create(budi, 24);
      await setSession(cancelled.id, {
        status: 'cancelled',
        cancel_reason: 'Rain',
      });

      const list = async (query = '') => {
        const { body } = await as(caller)
          .get(`/v1/friends${query}`)
          .expect(200);
        return body as {
          items: {
            id: string;
            user: { id: string };
            next_session: { id: string } | null;
          }[];
          next_cursor: string | null;
        };
      };
      const { items } = await list();
      expect(items.map((f) => f.user.id)).toEqual([ana.id, budi.id, citra.id]);
      expect(items[1]).toMatchObject({
        status: 'accepted',
        direction: 'outgoing',
        user: { id: budi.id, is_friend: true },
        next_session: { id: joined.id, start_time: joined.start_time },
      });
      expect(items[0]).toMatchObject({
        direction: 'incoming',
        next_session: null,
      });

      // A block between the caller and the other host hides that session.
      await block(other, caller);
      expect((await list()).items[1].next_session?.id).toBe(hosted.id);

      const first = await list('?limit=2');
      expect(first.items.map((f) => f.user.id)).toEqual([ana.id, budi.id]);
      const second = await list(`?limit=2&cursor=${first.next_cursor}`);
      expect(second.items.map((f) => f.user.id)).toEqual([citra.id]);
      expect(second.next_cursor).toBeNull();
      await as(caller)
        .get(`/v1/friends?status=incoming&cursor=${first.next_cursor}`)
        .expect(400)
        .expect(code('VALIDATION_FAILED'));

      const { items: filtered } = await list('?q=bud');
      expect(filtered.map((f) => f.user.id)).toEqual([budi.id]);
      const { items: byUsername } = await list(`?q=@${citra.username}`);
      expect(byUsername.map((f) => f.user.id)).toEqual([citra.id]);
    });

    it("skips a friend_only session in next_session unless the caller is the host's friend", async () => {
      const [caller, friend, host] = await Promise.all([
        onboarded(),
        onboarded(),
        onboarded(),
      ]);
      await befriend(caller, friend);
      await befriend(friend, host);
      const closed = await create(host, 24, { privacy: 'friend_only' });
      await join(closed.id, friend);
      const open = await create(friend, 48);
      const next = async () =>
        (
          await as(caller).get('/v1/friends?q=Test').expect(200)
        ).body.items.find(
          (f: { user: { id: string } }) => f.user.id === friend.id,
        ).next_session.id;

      expect(await next()).toBe(open.id);
      await befriend(caller, host);
      expect(await next()).toBe(closed.id);
    });

    it('lists incoming and outgoing requests newest first, without next_session', async () => {
      const caller = await onboarded();
      const [older, newer, outgoing] = [
        await onboarded(),
        await onboarded(),
        await onboarded(),
      ];
      await befriend(caller, await onboarded());
      const olderId = await befriend(older, caller, 'pending');
      const newerId = await befriend(newer, caller, 'pending');
      const outgoingId = await befriend(caller, outgoing, 'pending');
      await db
        .updateTable('friendships')
        .set({ created_at: new Date(Date.now() - 2 * HOUR) })
        .where('id', '=', olderId)
        .execute();

      const { body: incoming } = await as(caller)
        .get('/v1/friends?status=incoming')
        .expect(200);
      expect(ids(incoming.items)).toEqual([newerId, olderId]);
      expect(incoming.items[0]).toEqual({
        id: newerId,
        status: 'pending',
        direction: 'incoming',
        user: expect.objectContaining({ id: newer.id }),
        created_at: expect.any(String),
      });

      const { body: page } = await as(caller)
        .get('/v1/friends?status=incoming&limit=1')
        .expect(200);
      const { body: next } = await as(caller)
        .get(`/v1/friends?status=incoming&limit=1&cursor=${page.next_cursor}`)
        .expect(200);
      expect(ids(next.items)).toEqual([olderId]);
      expect(next.next_cursor).toBeNull();

      const { body: sent } = await as(caller)
        .get('/v1/friends?status=outgoing')
        .expect(200);
      expect(ids(sent.items)).toEqual([outgoingId]);
      expect(sent.items[0].direction).toBe('outgoing');

      await as(caller)
        .get('/v1/friends?status=declined')
        .expect(400)
        .expect(code('VALIDATION_FAILED'));
    });
  });
});
