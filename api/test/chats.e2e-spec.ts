import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { StorageClient } from '@supabase/storage-js';
import { Kysely, sql } from 'kysely';
import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AppModule } from '../src/app.module.js';
import { setupApp } from '../src/app.setup.js';
import { ResponseSchemaInterceptor } from './response-schema.interceptor.js';
import { ChatsService } from '../src/chats/chats.service.js';
import type { Database } from '../src/database/executor.js';
import {
  PushSender,
  type PushMessage,
} from '../src/notifications/domain/push.js';
import { UploadsService } from '../src/uploads/uploads.service.js';

const SUPABASE_URL = process.env.SUPABASE_URL!;
const SECRET_KEY = process.env.SUPABASE_SECRET_KEY!;
const HOUR = 60 * 60 * 1000;
const PIN = { lat: -6.2722, lng: 106.7183 };
const HEADERS = { apikey: SECRET_KEY, 'content-type': 'application/json' };
const storage = new StorageClient(`${SUPABASE_URL}/storage/v1`, {
  apikey: SECRET_KEY,
});

interface TestUser {
  id: string;
  token: string;
}

/** Creates a confirmed user through the Auth admin API and signs it in. */
async function signUp(): Promise<TestUser> {
  const email = `e2e-${randomUUID()}@example.com`;
  const password = `pw-${randomUUID()}`;
  const created = await fetch(`${SUPABASE_URL}/auth/v1/admin/users`, {
    method: 'POST',
    headers: HEADERS,
    body: JSON.stringify({ email, password, email_confirm: true }),
  }).then((r) => r.json() as Promise<{ id: string }>);
  const session = await fetch(
    `${SUPABASE_URL}/auth/v1/token?grant_type=password`,
    {
      method: 'POST',
      headers: HEADERS,
      body: JSON.stringify({ email, password }),
    },
  ).then((r) => r.json() as Promise<{ access_token: string }>);
  return { id: created.id, token: session.access_token };
}

interface Room {
  id: string;
  [field: string]: unknown;
}

describe('Chats (e2e)', () => {
  let app: INestApplication<App>;
  let db: Kysely<Database>;
  let chats: ChatsService;
  let nearArea: number;
  const users: TestUser[] = [];
  const uploaded: string[] = [];
  const uploadedImages = {
    avatars: [] as string[],
    'session-covers': [] as string[],
  };
  // No test calls Firebase. The app's own worker may push the same jobs, so
  // tests read what was sent by message id.
  const push = {
    sendEach: vi.fn<PushSender['sendEach']>((messages) =>
      Promise.resolve(messages.map(() => null)),
    ),
  };
  const pushedFor = (messageId: string): PushMessage[] =>
    push.sendEach.mock.calls
      .flatMap(([messages]) => messages)
      .filter((m) => m.data.message_id === messageId);

  function as(caller: TestUser) {
    const agent = request(app.getHttpServer());
    const auth = { Authorization: `Bearer ${caller.token}` };
    return {
      get: (url: string, query: object = {}) =>
        agent.get(url).query(query).set(auth),
      post: (url: string, body?: object) =>
        agent.post(url).set(auth).send(body),
      patch: (url: string, body: object) =>
        agent.patch(url).set(auth).send(body),
      put: (url: string, body: object) => agent.put(url).set(auth).send(body),
      delete: (url: string) => agent.delete(url).set(auth),
    };
  }

  async function onboarded(name = 'Test'): Promise<TestUser> {
    const caller = await signUp();
    users.push(caller);
    await as(caller)
      .post('/v1/me', { username: `c${caller.id.slice(0, 8)}`, name })
      .expect(201);
    return caller;
  }

  /** `n` users with profiles but no session, as group members that never call the API. */
  async function bareUsers(n: number): Promise<string[]> {
    const ids = await Promise.all(
      Array.from({ length: n }, () =>
        fetch(`${SUPABASE_URL}/auth/v1/admin/users`, {
          method: 'POST',
          headers: HEADERS,
          body: JSON.stringify({
            email: `e2e-${randomUUID()}@example.com`,
            password: `pw-${randomUUID()}`,
            email_confirm: true,
          }),
        })
          .then((r) => r.json() as Promise<{ id: string }>)
          .then((u) => u.id),
      ),
    );
    users.push(...ids.map((id) => ({ id, token: '' })));
    await db
      .insertInto('profiles')
      .values(
        ids.map((id) => ({ id, username: `b${id.slice(0, 8)}`, name: 'Bare' })),
      )
      .execute();
    return ids;
  }

  const befriend = (a: { id: string }, b: { id: string }) =>
    db
      .insertInto('friendships')
      .values({ requester_id: a.id, addressee_id: b.id, status: 'accepted' })
      .execute();

  const block = (blocker: TestUser, blocked: TestUser) =>
    db
      .insertInto('blocks')
      .values({ blocker_id: blocker.id, blocked_id: blocked.id })
      .execute();

  const setPermission = (user: TestUser, permission: string) =>
    db
      .updateTable('profiles')
      .set({ message_permission: permission })
      .where('id', '=', user.id)
      .execute();

  /** An `open` session starting in 3 days that anyone can join directly. */
  async function createSession(host: TestUser) {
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
        address:
          'Jl. Bintaro Utama 3A, Pondok Karya, Pondok Aren, Tangerang Selatan',
        location: PIN,
        area_id: nearArea,
        fee_type: 'free',
        min_participants: 2,
        max_participants: 10,
        privacy: 'open',
        auto_cancel: false,
      })
      .expect(201);
    return body as { id: string; name: string };
  }

  const sessionRoom = (sessionId: string) =>
    db
      .selectFrom('chat_rooms')
      .select('id')
      .where('session_id', '=', sessionId)
      .executeTakeFirstOrThrow()
      .then((r) => r.id);

  async function direct(caller: TestUser, other: TestUser): Promise<Room> {
    const { body } = await as(caller)
      .post('/v1/chats', { type: 'direct', user_id: other.id })
      .expect(201);
    return body as Room;
  }

  async function group(
    caller: TestUser,
    members: { id: string }[],
    name = 'Sunmori crew',
  ): Promise<Room> {
    const { body } = await as(caller)
      .post('/v1/chats', {
        type: 'group',
        name,
        member_ids: members.map((m) => m.id),
      })
      .expect(201);
    return body as Room;
  }

  async function send(
    caller: TestUser,
    roomId: string,
    content = 'Parking is behind the hall.',
    id = randomUUID(),
  ) {
    const { body } = await as(caller)
      .post(`/v1/chats/${roomId}/messages`, { id, content })
      .expect(201);
    return body as { id: string; sent_at: string; [field: string]: unknown };
  }

  const list = (caller: TestUser, query: object = {}) =>
    as(caller)
      .get('/v1/chats', query)
      .expect(200)
      .then((r) => r.body as { items: Room[]; next_cursor: string | null });

  const listIds = async (caller: TestUser, filter = 'active') =>
    (await list(caller, { filter, limit: 50 })).items.map((r) => r.id);

  const me = (caller: TestUser) =>
    as(caller)
      .get('/v1/me')
      .expect(200)
      .then(
        (r) =>
          r.body as {
            unread_chat_count: number;
            message_request_count: number;
          },
      );

  const roomRow = (id: string) =>
    db
      .selectFrom('chat_rooms')
      .selectAll()
      .where('id', '=', id)
      .executeTakeFirstOrThrow();

  const memberRow = (roomId: string, user: TestUser) =>
    db
      .selectFrom('chat_members')
      .selectAll()
      .where('chat_room_id', '=', roomId)
      .where('user_id', '=', user.id)
      .executeTakeFirst();

  const messagesOf = (roomId: string) =>
    db
      .selectFrom('messages')
      .select(['sender_id', 'kind', 'event', 'subject_id', 'content'])
      .where('chat_room_id', '=', roomId)
      .orderBy('sent_at')
      .orderBy('kind')
      .execute();

  /** A `chat_media` upload through its signed URL; returns the path. */
  async function uploadMedia(
    caller: TestUser,
    roomId: string,
    messageId: string,
    contentType = 'image/jpeg',
  ): Promise<string> {
    const { body: upload } = await as(caller)
      .post('/v1/uploads', {
        purpose: 'chat_media',
        content_type: contentType,
        chat_room_id: roomId,
        message_id: messageId,
      })
      .expect(201);
    expect(upload.bucket).toBe('chat-media');
    const ext = { 'image/jpeg': 'jpg', 'image/png': 'png', 'video/mp4': 'mp4' }[
      contentType
    ]!;
    expect(upload.path).toMatch(
      new RegExp(`^${roomId}/${messageId}/[0-9a-f-]{36}\\.${ext}$`),
    );
    const { error } = await storage
      .from('chat-media')
      .uploadToSignedUrl(
        upload.path,
        upload.token,
        new Blob([new Uint8Array(8)], { type: contentType }),
        { contentType },
      );
    expect(error).toBeNull();
    uploaded.push(upload.path);
    return upload.path as string;
  }

  const mediaExists = async (path: string) =>
    (await storage.from('chat-media').exists(path)).data;

  const code =
    (expected: string) =>
    ({ body }: { body: { code: string } }) =>
      expect(body.code).toBe(expected);

  const summary = (user: TestUser, isFriend: boolean, name = 'Test') => ({
    id: user.id,
    username: `c${user.id.slice(0, 8)}`,
    name,
    photo_path: null,
    photo_url: null,
    relationship: isFriend ? 'friends' : 'none',
    is_friend: isFriend,
  });

  beforeAll(async () => {
    const moduleFixture = await Test.createTestingModule({
      imports: [AppModule],
    })
      .overrideProvider(PushSender)
      .useValue(push)
      .compile();
    app = moduleFixture.createNestApplication();
    setupApp(app);
    app.useGlobalInterceptors(new ResponseSchemaInterceptor());
    await app.init();
    db = app.get(Kysely);
    chats = app.get(ChatsService);
    nearArea = await db
      .selectFrom('areas')
      .select('id')
      .where('code', '=', '36.74.03.1004')
      .executeTakeFirstOrThrow()
      .then((a) => a.id);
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
    await db.deleteFrom('reports').where('reporter_id', 'in', ids).execute();
    await db
      .deleteFrom('notifications')
      .where((eb) =>
        eb.or([eb('user_id', 'in', ids), eb('actor_id', 'in', ids)]),
      )
      .execute();
    const rooms = db
      .selectFrom('chat_rooms')
      .select('id')
      .where('created_by', 'in', ids);
    await db
      .deleteFrom('messages')
      .where('chat_room_id', 'in', rooms)
      .execute();
    await db.deleteFrom('chat_rooms').where('created_by', 'in', ids).execute();
    if (sessions.length) {
      await sql`delete from pgboss.job where data->>'session_id' in (${sql.join(sessions)})`.execute(
        db,
      );
      await db
        .deleteFrom('invitations')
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
      await db.deleteFrom('sessions').where('id', 'in', sessions).execute();
    }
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
    if (uploaded.length) await storage.from('chat-media').remove(uploaded);
    for (const [bucket, paths] of Object.entries(uploadedImages))
      if (paths.length) await storage.from(bucket).remove(paths);
    await app.close();
  });

  describe('POST /chats with type direct', () => {
    it('opens a chat between friends once, from either side', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(friend, caller);

      const room = await direct(caller, friend);
      expect(room).toEqual({
        id: expect.any(String),
        type: 'direct',
        name: null,
        session: null,
        other_user: summary(friend, true),
        member_count: 2,
        members_preview: [],
        request_status: null,
        is_incoming_request: false,
        is_archived: false,
        is_muted: false,
        is_pinned: false,
        is_archived_for_me: false,
        unread_count: 0,
        last_message: null,
        created_at: expect.any(String),
      });
      expect(await roomRow(room.id)).toMatchObject({ created_by: caller.id });

      const { body: again } = await as(caller)
        .post('/v1/chats', { type: 'direct', user_id: friend.id })
        .expect(200);
      expect(again.id).toBe(room.id);
      const { body: back } = await as(friend)
        .post('/v1/chats', { type: 'direct', user_id: caller.id })
        .expect(200);
      expect(back.id).toBe(room.id);
      expect(back.other_user).toEqual(summary(caller, true));

      // Without a message the room is listed for its creator only.
      expect(await listIds(caller)).toContain(room.id);
      expect(await listIds(friend)).not.toContain(room.id);
      await send(caller, room.id);
      expect(await listIds(friend)).toContain(room.id);
    });

    it('creates one room when both sides start it at once', async () => {
      const a = await onboarded();
      const b = await onboarded();
      const responses = await Promise.all([
        as(a).post('/v1/chats', { type: 'direct', user_id: b.id }),
        as(b).post('/v1/chats', { type: 'direct', user_id: a.id }),
      ]);
      expect(responses.map((r) => r.status).sort((x, y) => x - y)).toEqual([
        200, 201,
      ]);
      expect(new Set(responses.map((r) => r.body.id)).size).toBe(1);
    });

    it('applies the message_permission table, and returns an existing room whatever it says now', async () => {
      const caller = await onboarded();
      const stranger = await onboarded();
      const friendsOnly = await onboarded();
      const nobody = await onboarded();
      await setPermission(friendsOnly, 'friends');
      await setPermission(nobody, 'nobody');
      await befriend(caller, nobody);

      for (const user of [friendsOnly, nobody])
        await as(caller)
          .post('/v1/chats', { type: 'direct', user_id: user.id })
          .expect(403)
          .expect(code('MESSAGE_NOT_ALLOWED'));

      const request = await direct(caller, stranger);
      expect(request).toMatchObject({
        request_status: 'pending',
        is_incoming_request: false,
        other_user: summary(stranger, false),
      });
      await setPermission(stranger, 'nobody');
      const { body } = await as(caller)
        .post('/v1/chats', { type: 'direct', user_id: stranger.id })
        .expect(200);
      expect(body.id).toBe(request.id);
    });

    it('refuses the caller, unknown and deleted users, and bad bodies', async () => {
      const caller = await onboarded();
      const deleted = await onboarded();
      await db
        .updateTable('profiles')
        .set({ deleted_at: new Date() })
        .where('id', '=', deleted.id)
        .execute();
      const { body } = await as(caller)
        .post('/v1/chats', { type: 'direct', user_id: caller.id })
        .expect(400)
        .expect(code('VALIDATION_FAILED'));
      expect(body.issues).toEqual([
        expect.objectContaining({ path: ['user_id'] }),
      ]);
      for (const id of [deleted.id, randomUUID()])
        await as(caller)
          .post('/v1/chats', { type: 'direct', user_id: id })
          .expect(404)
          .expect(code('NOT_FOUND'));
      for (const bad of [
        { user_id: deleted.id },
        { type: 'direct' },
        { type: 'direct', user_id: 'nope' },
        { type: 'direct', user_id: deleted.id, name: 'x' },
        { type: 'session', user_id: deleted.id },
      ])
        await as(caller)
          .post('/v1/chats', bad)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
    });
  });

  describe('message requests', () => {
    it('shows the request to the recipient once it says something, hides their reads, and accepts on reply', async () => {
      const sender = await onboarded('Kevin');
      const recipient = await onboarded();
      const room = await direct(sender, recipient);

      expect(await listIds(recipient, 'requests')).toEqual([]);
      expect(await me(recipient)).toMatchObject({ message_request_count: 0 });
      await send(sender, room.id, 'Hi, is the session on?');
      const second = await send(sender, room.id, 'Saw you at badminton.');

      // The recipient: under Requests, not in the Messages tab.
      expect(await listIds(recipient)).not.toContain(room.id);
      const requests = await list(recipient, { filter: 'requests' });
      expect(requests.items).toEqual([
        expect.objectContaining({
          id: room.id,
          request_status: 'pending',
          is_incoming_request: true,
          other_user: summary(sender, false, 'Kevin'),
          unread_count: 2,
          last_message: {
            id: expect.any(String),
            sender_id: sender.id,
            sender_name: 'Kevin',
            event: null,
            subject_name: null,
            content: 'Saw you at badminton.',
            location: null,
            media_types: [],
            sent_at: expect.any(String),
            unsent_at: null,
            is_removed: false,
          },
        }),
      ]);
      expect(await me(recipient)).toEqual(
        expect.objectContaining({
          unread_chat_count: 0,
          message_request_count: 1,
        }),
      );
      // The sender: in the normal list, as their own outgoing request.
      expect(await list(sender)).toMatchObject({
        items: [{ id: room.id, is_incoming_request: false, unread_count: 0 }],
      });

      // Reading is invisible to the sender while pending.
      await as(recipient).post(`/v1/chats/${room.id}/read`).expect(204);
      const lastReadOf = async (viewer: TestUser, user: TestUser) => {
        const { body } = await as(viewer)
          .get(`/v1/chats/${room.id}`)
          .expect(200);
        return (
          body.members as {
            user: { id: string };
            last_read_at: string | null;
          }[]
        ).find((m) => m.user.id === user.id)!.last_read_at;
      };
      expect(await lastReadOf(sender, recipient)).toBeNull();
      expect(await lastReadOf(recipient, recipient)).toEqual(
        expect.any(String),
      );
      expect(await lastReadOf(recipient, sender)).toBe(second.sent_at);
      expect(
        (await list(recipient, { filter: 'requests' })).items[0],
      ).toMatchObject({ unread_count: 0 });

      // The sender keeps sending; the recipient's reply accepts.
      await send(sender, room.id, 'Hello?');
      const reply = await send(recipient, room.id, 'Yes, see you there.');
      expect((await roomRow(room.id)).request_status).toBe('accepted');
      expect(await lastReadOf(sender, recipient)).toBe(reply.sent_at);
      expect(await listIds(recipient)).toContain(room.id);
      expect(await listIds(recipient, 'requests')).not.toContain(room.id);
      expect(await me(recipient)).toMatchObject({ message_request_count: 0 });
    });

    it('lets the recipient accept or decline once, and refuses the sender after a decline', async () => {
      const sender = await onboarded();
      const recipient = await onboarded();
      const accepted = await direct(sender, recipient);
      await send(sender, accepted.id);
      const { body } = await as(recipient)
        .patch(`/v1/chats/${accepted.id}`, { request_status: 'accepted' })
        .expect(200);
      expect(body).toMatchObject({
        request_status: 'accepted',
        is_incoming_request: false,
      });
      expect(body).not.toHaveProperty('members');
      await as(recipient)
        .patch(`/v1/chats/${accepted.id}`, { request_status: 'declined' })
        .expect(409)
        .expect(code('REQUEST_NOT_PENDING'));

      const other = await onboarded();
      const declined = await direct(other, recipient);
      await send(other, declined.id);
      const { body: bySender } = await as(other)
        .patch(`/v1/chats/${declined.id}`, { request_status: 'accepted' })
        .expect(400)
        .expect(code('VALIDATION_FAILED'));
      expect(bySender.issues).toEqual([
        expect.objectContaining({ path: ['request_status'] }),
      ]);
      await as(recipient)
        .patch(`/v1/chats/${declined.id}`, { request_status: 'declined' })
        .expect(200);
      await as(other)
        .post(`/v1/chats/${declined.id}/messages`, {
          id: randomUUID(),
          content: 'Please?',
        })
        .expect(403)
        .expect(code('MESSAGE_REQUEST_DECLINED'));
      expect(await listIds(recipient, 'requests')).not.toContain(declined.id);
      expect(await listIds(recipient)).not.toContain(declined.id);
      expect(await listIds(other)).not.toContain(declined.id);
      await as(recipient).get(`/v1/chats/${declined.id}`).expect(200);
    });

    it('becomes a normal chat when the two become friends, unanswered or declined', async () => {
      const recipient = await onboarded();
      const bystander = await onboarded();
      const untouched = await direct(bystander, recipient);
      await send(bystander, untouched.id);

      // Declined, then the sender's friend request is accepted.
      const sender = await onboarded();
      const declined = await direct(sender, recipient);
      await send(sender, declined.id);
      await as(recipient)
        .patch(`/v1/chats/${declined.id}`, { request_status: 'declined' })
        .expect(200);
      const { body: request } = await as(sender)
        .post('/v1/friends', { user_id: recipient.id })
        .expect(201);
      await as(recipient)
        .patch(`/v1/friends/${request.id}`, { status: 'accepted' })
        .expect(200);

      // Unanswered, then both ask to be friends.
      const other = await onboarded();
      const pending = await direct(other, recipient);
      await send(other, pending.id);
      await as(recipient).post('/v1/friends', { user_id: other.id });
      await as(other)
        .post('/v1/friends', { user_id: recipient.id })
        .expect(200);

      for (const [from, room] of [
        [sender, declined],
        [other, pending],
      ] as const) {
        expect((await roomRow(room.id)).request_status).toBeNull();
        await send(from, room.id);
        await send(recipient, room.id);
        expect(await listIds(from)).toContain(room.id);
        expect(await listIds(recipient)).toContain(room.id);
      }
      // Someone else's request still waits.
      expect(await listIds(recipient, 'requests')).toEqual([untouched.id]);
    });
  });

  describe('PATCH /chats/{id}', () => {
    it('mutes for the caller, renames groups, and refuses fields that don’t apply', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const room = await direct(caller, friend);
      const crew = await group(caller, [friend]);

      const { body } = await as(friend)
        .patch(`/v1/chats/${crew.id}`, { is_muted: true, name: ' Futsal ' })
        .expect(200);
      expect(body).toMatchObject({ is_muted: true, name: 'Futsal' });
      expect((await memberRow(crew.id, friend))!.is_muted).toBe(true);
      expect((await memberRow(crew.id, caller))!.is_muted).toBe(false);

      for (const [patch, path] of [
        [{ name: 'Pair' }, ['name']],
        [{ request_status: 'accepted' }, ['request_status']],
        [{ is_muted: 'yes' }, ['is_muted']],
        [{ x: 1 }, []],
      ] as const) {
        const res = await as(caller)
          .patch(`/v1/chats/${room.id}`, patch)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
        expect(res.body.issues).toContainEqual(
          expect.objectContaining({ path }),
        );
      }
      await as(caller)
        .patch(`/v1/chats/${crew.id}`, { name: 'x'.repeat(51) })
        .expect(400);
      expect((await roomRow(crew.id)).name).toBe('Futsal');
    });
  });

  describe('group chats', () => {
    it('creates a group of friends with a group_created line, and previews up to 3 other members', async () => {
      const caller = await onboarded('Bima');
      const friends = await Promise.all([1, 2, 3, 4].map(() => onboarded()));
      for (const f of friends) await befriend(caller, f);
      const room = await group(caller, friends);
      expect(room).toMatchObject({
        type: 'group',
        name: 'Sunmori crew',
        session: null,
        other_user: null,
        member_count: 5,
        request_status: null,
        last_message: expect.objectContaining({
          sender_id: caller.id,
          sender_name: 'Bima',
          event: 'group_created',
          subject_name: null,
          content: null,
        }),
      });
      const byJoin = [...friends].sort((a, b) => a.id.localeCompare(b.id));
      expect(room.members_preview).toEqual(
        byJoin.slice(0, 3).map((f) => summary(f, true)),
      );
      expect(await messagesOf(room.id)).toEqual([
        {
          sender_id: caller.id,
          kind: 'system',
          event: 'group_created',
          subject_id: null,
          content: null,
        },
      ]);
      // A friend of the creator sees the others as non-friends.
      const { body } = await as(friends[0])
        .get(`/v1/chats/${room.id}`)
        .expect(200);
      expect(body.members_preview).toHaveLength(3);
      expect(body.members_preview).toEqual(
        [caller, ...friends.slice(1)]
          .sort((a, b) => a.id.localeCompare(b.id))
          .slice(0, 3)
          .map((u) =>
            u === caller ? summary(caller, true, 'Bima') : summary(u, false),
          ),
      );
      expect(
        body.members.map((m: { user: { id: string } }) => m.user.id),
      ).toEqual([caller, ...friends].map((u) => u.id).sort());
      expect(await listIds(friends[0])).toContain(room.id);
    });

    it('refuses non-friends with their ids, the caller and bad bodies', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      const stranger = await onboarded();
      const pending = await onboarded();
      await befriend(caller, friend);
      await db
        .insertInto('friendships')
        .values({
          requester_id: caller.id,
          addressee_id: pending.id,
          status: 'pending',
        })
        .execute();
      const { body } = await as(caller)
        .post('/v1/chats', {
          type: 'group',
          name: 'Crew',
          member_ids: [friend.id, stranger.id, pending.id],
        })
        .expect(403)
        .expect(code('NOT_FRIENDS'));
      expect([...body.user_ids].sort((a, b) => a.localeCompare(b))).toEqual(
        [stranger.id, pending.id].sort((a, b) => a.localeCompare(b)),
      );

      for (const [bad, path] of [
        [{ name: 'Crew', member_ids: [friend.id, caller.id] }, ['member_ids']],
        [{ name: 'Crew', member_ids: [friend.id, friend.id] }, ['member_ids']],
        [{ name: 'Crew', member_ids: [] }, ['member_ids']],
        [
          {
            name: 'Crew',
            member_ids: Array.from({ length: 50 }, () => randomUUID()),
          },
          ['member_ids'],
        ],
        [{ name: ' ', member_ids: [friend.id] }, ['name']],
        [{ name: 'x'.repeat(51), member_ids: [friend.id] }, ['name']],
      ] as const) {
        const res = await as(caller)
          .post('/v1/chats', { type: 'group', ...bad })
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
        expect(res.body.issues).toContainEqual(
          expect.objectContaining({ path }),
        );
      }
    });

    it('adds friends with one member_added line each, skips members, and stops at 50', async () => {
      const caller = await onboarded('Bima Sakti');
      const member = await onboarded();
      const newcomer = await onboarded('Sari');
      const stranger = await onboarded();
      for (const f of [member, newcomer]) await befriend(caller, f);
      const room = await group(caller, [member]);
      const pair = await direct(caller, member);
      await send(caller, pair.id);
      expect((await list(member)).items.map((r) => r.id)).toEqual([
        pair.id,
        room.id,
      ]);

      const { body } = await as(caller)
        .post(`/v1/chats/${room.id}/members`, {
          user_ids: [member.id, newcomer.id],
        })
        .expect(200);
      expect(body.member_count).toBe(3);
      expect(body.members).toHaveLength(3);
      expect((await messagesOf(room.id)).slice(1)).toEqual([
        {
          sender_id: caller.id,
          kind: 'system',
          event: 'member_added',
          subject_id: newcomer.id,
          content: null,
        },
      ]);
      // The member_added line is now the room's last message.
      const after = await list(member);
      expect(after.items.map((r) => r.id)).toEqual([room.id, pair.id]);
      // With the names, for the Inbox's "Bima added Sari to the group".
      expect(after.items[0].last_message).toMatchObject({
        sender_id: caller.id,
        sender_name: 'Bima Sakti',
        event: 'member_added',
        subject_name: 'Sari',
        content: null,
      });

      await as(caller)
        .post(`/v1/chats/${room.id}/members`, { user_ids: [stranger.id] })
        .expect(403)
        .expect(code('NOT_FRIENDS'));
      // Members add their own friends.
      await befriend(newcomer, stranger);
      await as(newcomer)
        .post(`/v1/chats/${room.id}/members`, { user_ids: [stranger.id] })
        .expect(200);
      const { body: messages } = await as(member)
        .get(`/v1/chats/${room.id}/messages`)
        .expect(200);
      expect(messages.items[0]).toMatchObject({
        kind: 'system',
        event: 'member_added',
        content: null,
        sender: summary(newcomer, false, 'Sari'),
        subject: summary(stranger, false),
        attachments: [],
      });

      // 4 members now; 46 more reach 50.
      const bare = await bareUsers(47);
      for (const id of bare) await befriend(caller, { id });
      const { body: tooMany } = await as(caller)
        .post(`/v1/chats/${room.id}/members`, { user_ids: bare })
        .expect(400)
        .expect(code('VALIDATION_FAILED'));
      expect(tooMany.issues).toEqual([
        expect.objectContaining({ path: ['user_ids'] }),
      ]);
      await as(caller)
        .post(`/v1/chats/${room.id}/members`, { user_ids: bare.slice(0, 46) })
        .expect(200)
        .expect(({ body: full }) => expect(full.member_count).toBe(50));
      // Skipping existing members leaves room for nobody new.
      await as(caller)
        .post(`/v1/chats/${room.id}/members`, { user_ids: bare.slice(40, 47) })
        .expect(400);
      await as(caller)
        .post(`/v1/chats/${room.id}/members`, { user_ids: bare.slice(40, 46) })
        .expect(200);
    }, 30_000);

    it('adds members to groups only, never the caller', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const room = await direct(caller, friend);
      const crew = await group(caller, [friend]);
      for (const [id, ids] of [
        [room.id, [friend.id]],
        [crew.id, [caller.id]],
        [crew.id, []],
      ] as const)
        await as(caller)
          .post(`/v1/chats/${id}/members`, { user_ids: ids })
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
    });

    it('takes a member who leaves out of the group with a left_group line, until a friend adds them again', async () => {
      const caller = await onboarded();
      const leaver = await onboarded('Sari');
      await befriend(caller, leaver);
      const room = await group(caller, [leaver]);
      await send(caller, room.id);

      await as(leaver).post(`/v1/chats/${room.id}/leave`).expect(204);
      await as(leaver).get(`/v1/chats/${room.id}`).expect(404);
      expect(await listIds(leaver)).not.toContain(room.id);
      const { body } = await as(caller).get(`/v1/chats/${room.id}`).expect(200);
      expect(
        body.members.map((m: { user: { id: string } }) => m.user.id),
      ).toEqual([caller.id]);
      expect(body.last_message).toMatchObject({
        sender_id: leaver.id,
        sender_name: 'Sari',
        event: 'left_group',
        content: null,
      });
      // The line is from someone who is no longer a member.
      const { body: messages } = await as(caller)
        .get(`/v1/chats/${room.id}/messages`)
        .expect(200);
      expect(messages.items[0]).toMatchObject({
        event: 'left_group',
        sender: summary(leaver, true, 'Sari'),
        subject: null,
      });

      await as(caller)
        .post(`/v1/chats/${room.id}/members`, { user_ids: [leaver.id] })
        .expect(200)
        .expect(({ body: again }) => expect(again.member_count).toBe(2));
      await as(leaver).get(`/v1/chats/${room.id}`).expect(200);
    });

    it('refuses to leave a session or direct chat this way', async () => {
      const host = await onboarded();
      const joiner = await onboarded();
      await befriend(host, joiner);
      const session = await createSession(host);
      await as(joiner).post(`/v1/sessions/${session.id}/join`).expect(200);
      const pair = await direct(host, joiner);
      for (const id of [await sessionRoom(session.id), pair.id]) {
        await as(joiner)
          .post(`/v1/chats/${id}/leave`)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
        await as(joiner).get(`/v1/chats/${id}`).expect(200);
      }
    });
  });

  describe('session chats', () => {
    it('follows publish, join and leave, and stays readable once archived', async () => {
      const host = await onboarded('Lina');
      const joiner = await onboarded('Bima');
      const leaver = await onboarded();
      const session = await createSession(host);
      const roomId = await sessionRoom(session.id);
      for (const user of [joiner, leaver])
        await as(user).post(`/v1/sessions/${session.id}/join`).expect(200);
      await as(leaver)
        .post(`/v1/sessions/${session.id}/leave`, { reason: 'Busy' })
        .expect(200);
      await as(leaver).get(`/v1/chats/${roomId}`).expect(404);

      const { body } = await as(joiner).get(`/v1/chats/${roomId}`).expect(200);
      expect(body).toMatchObject({
        type: 'session',
        name: null,
        other_user: null,
        members_preview: [],
        member_count: 2,
        request_status: null,
        is_archived: false,
        last_message: expect.objectContaining({
          sender_id: leaver.id,
          event: 'left_session',
          content: null,
        }),
        session: expect.objectContaining({
          id: session.id,
          name: 'Badminton Doubles',
          status: 'open',
        }),
        is_host: false,
      });
      expect(
        (await as(host).get(`/v1/chats/${roomId}`).expect(200)).body.is_host,
      ).toBe(true);
      expect(await listIds(joiner)).toContain(roomId);
      const { body: lines } = await as(joiner)
        .get(`/v1/chats/${roomId}/messages`)
        .expect(200);
      expect(
        lines.items.map((m: { event: string; sender: { id: string } }) => [
          m.event,
          m.sender.id,
        ]),
      ).toEqual([
        ['left_session', leaver.id],
        ['joined_session', leaver.id],
        ['joined_session', joiner.id],
      ]);

      const id = randomUUID();
      await send(joiner, roomId, 'On my way', id);
      await as(host)
        .post(`/v1/sessions/${session.id}/cancel`, { reason: 'Rain' })
        .expect(200);
      expect(await listIds(joiner)).not.toContain(roomId);
      const archived = await list(joiner, { filter: 'archived' });
      expect(archived.items.map((r) => r.id)).toContain(roomId);
      expect(archived.items.find((r) => r.id === roomId)).toMatchObject({
        is_archived: true,
        session: expect.objectContaining({ status: 'cancelled' }),
      });
      await as(joiner).get(`/v1/chats/${roomId}/messages`).expect(200);
      await as(joiner).get(`/v1/chats/${roomId}`).expect(200);
      await as(joiner)
        .post(`/v1/chats/${roomId}/messages`, {
          id: randomUUID(),
          content: 'x',
        })
        .expect(409)
        .expect(code('CHAT_ARCHIVED'));
      // The room's state is checked before the id, so a retry gets 409 too.
      await as(joiner)
        .post(`/v1/chats/${roomId}/messages`, { id, content: 'On my way' })
        .expect(409)
        .expect(code('CHAT_ARCHIVED'));
      await as(joiner)
        .delete(`/v1/chats/${roomId}/messages/${id}`)
        .expect(409)
        .expect(code('CHAT_ARCHIVED'));
      await as(joiner).post(`/v1/chats/${roomId}/read`).expect(204);
      await as(joiner)
        .patch(`/v1/chats/${roomId}`, { is_muted: true })
        .expect(200);
    });
  });

  describe('blocks', () => {
    it('keep existing rooms listed and readable, refuse new direct chats and the blocker’s messages, and never deliver the blocked user’s', async () => {
      const a = await onboarded();
      const b = await onboarded();
      const c = await onboarded();
      await befriend(a, b);
      await befriend(a, c);
      const room = await direct(a, b);
      const before = await send(b, room.id);
      const crew = await group(a, [b, c]);
      await block(b, a);

      for (const [caller, other] of [
        [a, b],
        [b, a],
      ] as const) {
        await as(caller)
          .post('/v1/chats', { type: 'direct', user_id: other.id })
          .expect(403)
          .expect(code('MESSAGE_NOT_ALLOWED'));
        expect(await listIds(caller)).toContain(room.id);
        await as(caller).get(`/v1/chats/${room.id}/messages`).expect(200);
        await as(caller).post(`/v1/chats/${room.id}/read`).expect(204);
      }
      // The blocker can't send. The blocked user's message looks sent and
      // never reaches the blocker, as on WhatsApp.
      await as(b)
        .post(`/v1/chats/${room.id}/messages`, {
          id: randomUUID(),
          content: 'Hi',
        })
        .expect(403)
        .expect(code('MESSAGE_NOT_ALLOWED'));
      const hidden = await send(a, room.id, 'Are you there?');
      const messageIds = async (caller: TestUser) =>
        (
          (await as(caller).get(`/v1/chats/${room.id}/messages`).expect(200))
            .body as { items: { id: string }[] }
        ).items.map((m) => m.id);
      expect(await messageIds(a)).toContain(hidden.id);
      expect(await messageIds(b)).not.toContain(hidden.id);
      const seen = (await list(b)).items.find((r) => r.id === room.id)!;
      expect(seen.unread_count).toBe(0);
      expect((seen.last_message as { id: string }).id).toBe(before.id);
      expect((await me(b)).unread_chat_count).toBe(0);
      // Neither sees when the other read the room.
      for (const [caller, other] of [
        [a, b],
        [b, a],
      ] as const) {
        const { body } = await as(caller)
          .get(`/v1/chats/${room.id}`)
          .expect(200);
        const members = (
          body as { members: { user: { id: string }; last_read_at: unknown }[] }
        ).members;
        expect(
          members.find((m) => m.user.id === other.id)!.last_read_at,
        ).toBeNull();
      }
      // Unblocking doesn't deliver it.
      await db
        .deleteFrom('blocks')
        .where('blocker_id', '=', b.id)
        .where('blocked_id', '=', a.id)
        .execute();
      expect(await messageIds(b)).not.toContain(hidden.id);
      // Group chats are unaffected.
      await send(a, crew.id);
      await send(b, crew.id);
      // A stranger whom either blocked can't start a request either.
      const stranger = await onboarded();
      await block(stranger, c);
      await as(c)
        .post('/v1/chats', { type: 'direct', user_id: stranger.id })
        .expect(403)
        .expect(code('MESSAGE_NOT_ALLOWED'));
    });

    it('never show the blocker a message sent during the block through a later quote', async () => {
      const blocker = await onboarded();
      const blocked = await onboarded();
      await befriend(blocker, blocked);
      const room = await direct(blocker, blocked);
      const deleted = await send(blocked, room.id, 'Before the block');
      await as(blocker)
        .post(`/v1/chats/${room.id}/messages/${deleted.id}/hide`)
        .expect(204);
      await block(blocker, blocked);
      const withheld = await send(blocked, room.id, 'During the block');
      await as(blocker).delete(`/v1/blocks/${blocked.id}`).expect(204);

      const quotes = async (caller: TestUser, quotedId: string) => {
        const id = randomUUID();
        await as(blocked)
          .post(`/v1/chats/${room.id}/messages`, {
            id,
            content: 'See above',
            reply_to_id: quotedId,
          })
          .expect(201);
        const { body } = await as(caller)
          .get(`/v1/chats/${room.id}/messages`)
          .expect(200);
        return (body.items as { id: string; reply_to: unknown }[]).find(
          (m) => m.id === id,
        )!.reply_to;
      };
      expect(await quotes(blocker, withheld.id)).toBeNull();
      expect(await quotes(blocked, withheld.id)).toMatchObject({
        content: 'During the block',
      });
      // A quote of a message they deleted for themself stays readable.
      expect(await quotes(blocker, deleted.id)).toMatchObject({
        content: 'Before the block',
      });
    });

    it('keep a message request from a blocked user out of the recipient’s lists', async () => {
      const sender = await onboarded();
      const recipient = await onboarded();
      const room = await direct(sender, recipient);
      await block(recipient, sender);
      await send(sender, room.id);

      expect(await listIds(recipient, 'requests')).not.toContain(room.id);
      expect(await listIds(recipient)).not.toContain(room.id);
      expect((await me(recipient)).message_request_count).toBe(0);
    });

    it('take a pending request out of the blocker’s Requests until they unblock, without the sender noticing', async () => {
      const sender = await onboarded();
      const recipient = await onboarded();
      const room = await direct(sender, recipient);
      await send(sender, room.id);
      expect(await listIds(recipient, 'requests')).toContain(room.id);

      await as(recipient)
        .post('/v1/blocks', { user_id: sender.id })
        .expect(201);
      expect(await listIds(recipient, 'requests')).not.toContain(room.id);
      expect((await me(recipient)).message_request_count).toBe(0);
      const sent = (await list(sender)).items.find((r) => r.id === room.id);
      expect(sent).toMatchObject({ request_status: 'pending' });
      await send(sender, room.id);

      await as(recipient).delete(`/v1/blocks/${sender.id}`).expect(204);
      expect(await listIds(recipient, 'requests')).toContain(room.id);
      expect((await me(recipient)).message_request_count).toBe(1);
    });
  });

  describe('last seen', () => {
    const seenAt = new Date('2026-12-11T08:15:00.000Z');
    const setSeen = (user: TestUser, visibility: string) =>
      db
        .updateTable('profiles')
        .set({ last_seen_at: seenAt, last_seen_visibility: visibility })
        .where('id', '=', user.id)
        .execute();
    const otherSeen = async (viewer: TestUser, roomId: string) =>
      (
        (await as(viewer).get(`/v1/chats/${roomId}`).expect(200)).body as {
          other_last_seen_at: string | null;
        }
      ).other_last_seen_at;

    it('shows the other member’s last activity only when each shares it with the other', async () => {
      const viewer = await onboarded();
      const friend = await onboarded();
      const stranger = await onboarded();
      await befriend(viewer, friend);
      const withFriend = await direct(viewer, friend);
      const withStranger = await direct(viewer, stranger);
      await db
        .updateTable('chat_rooms')
        .set({ request_status: 'accepted' })
        .where('id', '=', withStranger.id)
        .execute();
      const at = seenAt.toISOString();

      for (const [visibility, friendSeen, strangerSeen] of [
        ['everyone', at, at],
        ['friends', at, null],
        ['nobody', null, null],
      ] as const) {
        await setSeen(friend, visibility);
        await setSeen(stranger, visibility);
        expect(await otherSeen(viewer, withFriend.id)).toBe(friendSeen);
        expect(await otherSeen(viewer, withStranger.id)).toBe(strangerSeen);
      }
      // Hiding your own hides everyone else's, as on WhatsApp.
      await setSeen(friend, 'everyone');
      await as(viewer)
        .patch('/v1/me', { last_seen_visibility: 'nobody' })
        .expect(200);
      expect(await otherSeen(viewer, withFriend.id)).toBeNull();
    });

    it('shows nothing across a block either way, in a message request, outside direct rooms or for a deleted account', async () => {
      const viewer = await onboarded();
      const blocked = await onboarded();
      const blocker = await onboarded();
      const gone = await onboarded();
      const requester = await onboarded();
      for (const user of [blocked, blocker, gone]) await befriend(viewer, user);
      const rooms = [
        await direct(viewer, blocked),
        await direct(viewer, blocker),
        await direct(viewer, gone),
        await direct(requester, viewer),
        await group(viewer, [blocked]),
      ];
      for (const user of [viewer, blocked, blocker, gone, requester])
        await setSeen(user, 'everyone');
      await block(viewer, blocked);
      await block(blocker, viewer);
      await db
        .updateTable('profiles')
        .set({ deleted_at: new Date() })
        .where('id', '=', gone.id)
        .execute();

      for (const room of rooms)
        expect(await otherSeen(viewer, room.id)).toBeNull();
      // The request's sender doesn't see the recipient's either.
      expect(await otherSeen(requester, rooms[3].id)).toBeNull();
    });
  });

  describe('GET /chats', () => {
    it('sorts by the latest text message, else created_at, and pages with a cursor', async () => {
      const caller = await onboarded();
      const others = await Promise.all([1, 2, 3, 4].map(() => onboarded()));
      for (const o of others) await befriend(caller, o);
      const rooms: Room[] = [];
      for (const o of others) rooms.push(await direct(caller, o));
      // Oldest room gets the newest message; room 2 never says anything.
      await send(caller, rooms[1].id);
      await send(others[0], rooms[0].id);
      const crew = await group(caller, [others[0]]);

      const ids = await listIds(caller);
      expect(ids.slice(0, 5)).toEqual([
        crew.id,
        rooms[0].id,
        rooms[1].id,
        rooms[3].id,
        rooms[2].id,
      ]);

      const seen: string[] = [];
      let cursor: string | null = null;
      do {
        const page: { items: Room[]; next_cursor: string | null } = await list(
          caller,
          cursor ? { limit: 2, cursor } : { limit: 2 },
        );
        expect(page.items.length).toBeLessThanOrEqual(2);
        seen.push(...page.items.map((r) => r.id));
        cursor = page.next_cursor;
      } while (cursor);
      expect(seen).toEqual(ids);

      const { body: first } = await as(caller)
        .get('/v1/chats', { limit: 2 })
        .expect(200);
      for (const query of [
        { filter: 'archived', cursor: first.next_cursor },
        { cursor: 'nope' },
        { limit: 51 },
        { filter: 'all' },
      ])
        await as(caller)
          .get('/v1/chats', query)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
    });

    it('counts unread text messages from others, as Me does', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      const newcomer = await onboarded();
      await befriend(caller, friend);
      await befriend(friend, newcomer);
      const room = await direct(friend, caller);
      const crew = await group(friend, [caller]);
      for (const content of ['one', 'two'])
        await send(friend, room.id, content);
      const unsent = await send(friend, crew.id, 'gone');
      await as(friend)
        .delete(`/v1/chats/${crew.id}/messages/${unsent.id}`)
        .expect(204);
      await as(friend)
        .post(`/v1/chats/${crew.id}/members`, { user_ids: [newcomer.id] })
        .expect(200);
      await send(caller, crew.id, 'mine');

      const unread = async () => {
        const items = (await list(caller)).items;
        return Object.fromEntries(items.map((r) => [r.id, r.unread_count]));
      };
      // The caller's own message marked the group read up to it.
      expect(await unread()).toEqual({ [room.id]: 2, [crew.id]: 0 });
      expect((await me(caller)).unread_chat_count).toBe(1);

      await as(caller)
        .patch(`/v1/chats/${room.id}`, { is_muted: true })
        .expect(200);
      expect((await me(caller)).unread_chat_count).toBe(1);
      await as(caller).post(`/v1/chats/${room.id}/read`).expect(204);
      expect(await unread()).toEqual({ [room.id]: 0, [crew.id]: 0 });
      expect((await me(caller)).unread_chat_count).toBe(0);

      // Unsent messages still count; system lines don't.
      const late = await send(friend, crew.id, 'late');
      await as(friend)
        .delete(`/v1/chats/${crew.id}/messages/${late.id}`)
        .expect(204);
      const preview = (await list(caller)).items.find((r) => r.id === crew.id)!;
      expect(preview).toMatchObject({
        unread_count: 1,
        last_message: {
          id: late.id,
          content: null,
          unsent_at: expect.any(String),
        },
      });
      expect((await me(caller)).unread_chat_count).toBe(1);
    });
  });

  describe('GET /chats/{id}/messages', () => {
    it('pages before and after a message on (sent_at, id)', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const room = await direct(caller, friend);
      const sent = [];
      for (const n of [1, 2, 3, 4, 5])
        sent.push(await send(n % 2 ? caller : friend, room.id, `m${n}`));
      const contents = (body: { items: { content: string }[] }) =>
        body.items.map((m) => m.content);

      const { body: latest } = await as(friend)
        .get(`/v1/chats/${room.id}/messages`, { limit: 2 })
        .expect(200);
      expect(contents(latest)).toEqual(['m5', 'm4']);
      expect(latest.next_cursor).toBe(sent[3].id);
      expect(latest.items[0]).toEqual({
        id: sent[4].id,
        chat_room_id: room.id,
        sender: summary(caller, true),
        kind: 'text',
        event: null,
        subject: null,
        content: 'm5',
        location: null,
        is_forwarded: false,
        mentions: [],
        mention_ranges: [],
        reply_to: null,
        reactions: [],
        sent_at: sent[4].sent_at,
        edited_at: null,
        unsent_at: null,
        is_removed: false,
        attachments: [],
      });
      const { body: older } = await as(friend)
        .get(`/v1/chats/${room.id}/messages`, {
          limit: 2,
          before: latest.next_cursor,
        })
        .expect(200);
      expect(contents(older)).toEqual(['m3', 'm2']);
      const { body: oldest } = await as(friend)
        .get(`/v1/chats/${room.id}/messages`, {
          limit: 2,
          before: older.next_cursor,
        })
        .expect(200);
      expect(oldest).toMatchObject({ next_cursor: null });
      expect(contents(oldest)).toEqual(['m1']);

      const { body: newer } = await as(friend)
        .get(`/v1/chats/${room.id}/messages`, { limit: 2, after: sent[0].id })
        .expect(200);
      expect(contents(newer)).toEqual(['m2', 'm3']);
      expect(newer.next_cursor).toBe(sent[2].id);
      const { body: rest } = await as(friend)
        .get(`/v1/chats/${room.id}/messages`, { after: newer.next_cursor })
        .expect(200);
      expect(rest).toMatchObject({ next_cursor: null });
      expect(contents(rest)).toEqual(['m4', 'm5']);

      const elsewhere = await group(caller, [friend]);
      const foreign = await send(caller, elsewhere.id);
      for (const [query, path] of [
        [{ before: sent[0].id, after: sent[1].id }, ['after']],
        [{ before: foreign.id }, ['before']],
        [{ after: randomUUID() }, ['after']],
        [{ before: 'nope' }, ['before']],
        [{ limit: 101 }, ['limit']],
      ] as const) {
        const res = await as(caller)
          .get(`/v1/chats/${room.id}/messages`, query)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
        expect(res.body.issues).toContainEqual(
          expect.objectContaining({ path }),
        );
      }
      await as(caller)
        .get(`/v1/chats/${room.id}/messages`, { limit: 100 })
        .expect(200)
        .expect(({ body }) => expect(body.items).toHaveLength(5));
    });
  });

  describe('POST /chats/{id}/messages', () => {
    it('stores the message, marks the sender read and answers retries with 200', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      const outsider = await onboarded();
      await befriend(caller, friend);
      const room = await direct(caller, friend);
      const id = randomUUID();
      const message = await send(
        caller,
        room.id,
        '  Parking is behind the hall. ',
        id,
      );
      expect(message).toMatchObject({
        id,
        content: 'Parking is behind the hall.',
        sender: summary(caller, false),
      });
      expect(
        (await memberRow(room.id, caller))!.last_read_at!.toISOString(),
      ).toBe(message.sent_at);

      const { body: retry } = await as(caller)
        .post(`/v1/chats/${room.id}/messages`, {
          id,
          content: 'Parking is behind the hall.',
        })
        .expect(200);
      expect(retry).toEqual(message);
      const other = await group(caller, [friend]);
      for (const [user, roomId, content] of [
        [caller, room.id, 'Something else'],
        [friend, room.id, 'Parking is behind the hall.'],
        [caller, other.id, 'Parking is behind the hall.'],
      ] as const)
        await as(user)
          .post(`/v1/chats/${roomId}/messages`, { id, content })
          .expect(409)
          .expect(code('MESSAGE_ID_CONFLICT'));
      expect(await messagesOf(room.id)).toHaveLength(1);

      await as(outsider)
        .post(`/v1/chats/${room.id}/messages`, {
          id: randomUUID(),
          content: 'x',
        })
        .expect(404)
        .expect(code('NOT_FOUND'));
      for (const [body, path] of [
        [{ id: randomUUID(), content: ' ' }, ['content']],
        [{ id: randomUUID(), content: 'x'.repeat(4001) }, ['content']],
        [{ id: randomUUID() }, ['content']],
        [{ content: 'x' }, ['id']],
        [{ id: '1b1e9b3a-0d6f-1f0e-9c8e-8b7e0b1c2d3e', content: 'x' }, ['id']],
        [{ id: randomUUID(), content: 'x', extra: 1 }, []],
      ] as const) {
        const res = await as(caller)
          .post(`/v1/chats/${room.id}/messages`, body)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
        expect(res.body.issues).toContainEqual(
          expect.objectContaining({ path }),
        );
      }
      await as(caller)
        .post(`/v1/chats/${room.id}/messages`, {
          id: randomUUID(),
          content: 'x'.repeat(4000),
        })
        .expect(201);
    });

    it('settles a concurrent identical pair on one row', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const room = await direct(caller, friend);
      const body = { id: randomUUID(), content: 'Twice' };
      const responses = await Promise.all([
        as(caller).post(`/v1/chats/${room.id}/messages`, body),
        as(caller).post(`/v1/chats/${room.id}/messages`, body),
      ]);
      expect(responses.map((r) => r.status).sort((x, y) => x - y)).toEqual([
        200, 201,
      ]);
      expect(responses[0].body).toEqual(responses[1].body);
      expect(await messagesOf(room.id)).toHaveLength(1);
    });
  });

  describe('push', () => {
    /** Registers a new device token for the user. */
    async function device(user: TestUser): Promise<string> {
      const token = `fcm-${randomUUID()}`;
      await as(user).put('/v1/me/device-token', { token }).expect(204);
      return token;
    }

    const pushJobs = (messageId: string) =>
      sql<{ name: string }>`
        select name from pgboss.job where data->>'message_id' = ${messageId}
      `
        .execute(db)
        .then((result) => result.rows);

    const tokensPushed = (messageId: string) =>
      new Set(pushedFor(messageId).map((m) => m.token));

    /**
     * Waits until the app's worker is done with the message's push job (not
     * `created` or `active`), so a push it began before an unsend can't land
     * after a later count of `sendEach` calls.
     */
    async function pushJobSettled(messageId: string): Promise<void> {
      for (let attempt = 0; attempt < 100; attempt++) {
        const { rows } = await sql<{ state: string }>`
          select state from pgboss.job
          where name = 'chat-message-push' and data->>'message_id' = ${messageId}
        `.execute(db);
        if (
          rows.length > 0 &&
          rows.every((r) => r.state !== 'created' && r.state !== 'active')
        )
          return;
        await new Promise((resolve) => setTimeout(resolve, 100));
      }
      throw new Error(`chat-message-push for ${messageId} didn't settle`);
    }

    it('queues chat-message-push with a new text message only, not for a retry or system lines', async () => {
      const kevin = await onboarded('Kevin');
      const friend = await onboarded();
      await befriend(kevin, friend);
      const crew = await group(kevin, [friend]);
      const id = randomUUID();
      await send(kevin, crew.id, 'Parking is behind the hall.', id);
      await as(kevin)
        .post(`/v1/chats/${crew.id}/messages`, {
          id,
          content: 'Parking is behind the hall.',
        })
        .expect(200);
      await expect(pushJobs(id)).resolves.toEqual([
        { name: 'chat-message-push' },
      ]);
      const line = await db
        .selectFrom('messages')
        .select('id')
        .where('chat_room_id', '=', crew.id)
        .where('kind', '=', 'system')
        .executeTakeFirstOrThrow();
      await expect(pushJobs(line.id)).resolves.toEqual([]);
    });

    it('pushes to members who have messages push on, haven’t muted the room or blocked the sender, and haven’t read it', async () => {
      const kevin = await onboarded('Kevin');
      const [reader, muted, blocker, off, caughtUp] = await Promise.all(
        Array.from({ length: 5 }, () => onboarded()),
      );
      const members = [reader, muted, blocker, off, caughtUp];
      for (const member of members) await befriend(kevin, member);
      const tokens = new Map<TestUser, string>();
      for (const user of [kevin, ...members])
        tokens.set(user, await device(user));
      const crew = await group(kevin, members);
      await as(muted)
        .patch(`/v1/chats/${crew.id}`, { is_muted: true })
        .expect(200);
      await block(blocker, kevin);
      await as(off)
        .put('/v1/me/notification-settings', {
          items: [{ type: 'messages', is_enabled: false }],
        })
        .expect(200);

      // Read past the message before it's sent: the app's worker may run
      // the job as soon as the send commits.
      await db
        .updateTable('chat_members')
        .set({ last_read_at: new Date(Date.now() + HOUR) })
        .where('chat_room_id', '=', crew.id)
        .where('user_id', '=', caughtUp.id)
        .execute();
      const message = await send(kevin, crew.id);
      await chats.pushMessage({ message_id: message.id });
      expect(tokensPushed(message.id)).toEqual(new Set([tokens.get(reader)]));
      expect(pushedFor(message.id)[0]).toEqual({
        token: tokens.get(reader),
        title: 'Sunmori crew',
        body: 'Kevin: Parking is behind the hall.',
        data: {
          type: 'message',
          chat_room_id: crew.id,
          message_id: message.id,
        },
        channelId: 'messages',
        tag: `chat:${crew.id}`,
        priority: 'high',
      });

      const unsent = await send(kevin, crew.id, 'Wrong chat.');
      await as(kevin)
        .delete(`/v1/chats/${crew.id}/messages/${unsent.id}`)
        .expect(204);
      // Only this call: the worker may have pushed it before the unsend, and
      // a push it began then may land after the unsend returns.
      await pushJobSettled(unsent.id);
      const before = push.sendEach.mock.calls.length;
      await chats.pushMessage({ message_id: unsent.id });
      expect(
        push.sendEach.mock.calls
          .slice(before)
          .flatMap(([messages]) => messages)
          .filter((m) => m.data.message_id === unsent.id),
      ).toEqual([]);
    });

    it('pushes a pending request once, for its first message, and never to its sender', async () => {
      const kevin = await onboarded('Kevin');
      const recipient = await onboarded();
      const kevinsToken = await device(kevin);
      const token = await device(recipient);
      const room = await direct(kevin, recipient);
      const first = await send(kevin, room.id, 'Hi, is the session on?');
      const second = await send(kevin, room.id, 'Saw you at badminton.');

      await chats.pushMessage({ message_id: first.id });
      await chats.pushMessage({ message_id: second.id });
      expect(tokensPushed(first.id)).toEqual(new Set([token]));
      expect(pushedFor(first.id)[0]).toMatchObject({
        title: 'Kevin',
        body: 'Kevin wants to send you a message',
      });
      expect(pushedFor(second.id)).toEqual([]);

      // Replying accepts the request: Kevin gets the reply, as any message.
      const reply = await send(recipient, room.id, 'Yes, 7pm.');
      await chats.pushMessage({ message_id: reply.id });
      expect(tokensPushed(reply.id)).toEqual(new Set([kevinsToken]));
      expect(pushedFor(reply.id)[0]).toMatchObject({
        title: 'Test',
        body: 'Yes, 7pm.',
      });
    });
    it('pushes nothing for a request its recipient declined before the push ran', async () => {
      const kevin = await onboarded('Kevin');
      const recipient = await onboarded();
      await device(recipient);
      const room = await direct(kevin, recipient);
      const message = await send(kevin, room.id, 'Hi, is the session on?');
      await as(recipient)
        .patch(`/v1/chats/${room.id}`, { request_status: 'declined' })
        .expect(200);
      // Only this call: the worker may have pushed it before the decline.
      await pushJobSettled(message.id);
      const before = push.sendEach.mock.calls.length;
      await chats.pushMessage({ message_id: message.id });
      expect(
        push.sendEach.mock.calls
          .slice(before)
          .flatMap(([messages]) => messages)
          .filter((m) => m.data.message_id === message.id),
      ).toEqual([]);
    });

    it('never pushes a message withheld by a block, also when the push runs after an unblock', async () => {
      const blocked = await onboarded();
      const blocker = await onboarded();
      await befriend(blocked, blocker);
      await device(blocker);
      const room = await direct(blocked, blocker);
      await block(blocker, blocked);
      const message = await send(blocked, room.id);
      await as(blocker).delete(`/v1/blocks/${blocked.id}`).expect(204);

      await chats.pushMessage({ message_id: message.id });
      expect(pushedFor(message.id)).toEqual([]);
    });

    it('pushes a mention through a muted room, never to a blocker or a member who read it', async () => {
      const kevin = await onboarded('Kevin');
      const [mentioned, quiet, blocker, caughtUp] = await Promise.all(
        Array.from({ length: 4 }, () => onboarded()),
      );
      const members = [mentioned, quiet, blocker, caughtUp];
      for (const member of members) await befriend(kevin, member);
      const tokens = new Map<TestUser, string>();
      for (const user of members) tokens.set(user, await device(user));
      const crew = await group(kevin, members);
      for (const member of members)
        await as(member)
          .patch(`/v1/chats/${crew.id}`, { is_muted: true })
          .expect(200);
      await block(blocker, kevin);
      await db
        .updateTable('chat_members')
        .set({ last_read_at: new Date(Date.now() + HOUR) })
        .where('chat_room_id', '=', crew.id)
        .where('user_id', '=', caughtUp.id)
        .execute();
      const { body: message } = await as(kevin)
        .post(`/v1/chats/${crew.id}/messages`, {
          id: randomUUID(),
          content: 'Can you bring the net?',
          mentions: [mentioned.id, blocker.id, caughtUp.id],
        })
        .expect(201);
      await chats.pushMessage({ message_id: message.id });
      expect(tokensPushed(message.id)).toEqual(
        new Set([tokens.get(mentioned)]),
      );
      // The usual chat push: the room's name and the sender.
      expect(pushedFor(message.id)[0]).toMatchObject({
        title: 'Sunmori crew',
        body: 'Kevin: Can you bring the net?',
      });
    });

    it('treats an archived chat as muted: no push unless the message mentions the member', async () => {
      const kevin = await onboarded('Kevin');
      const [archiver, mentioned] = await Promise.all(
        [0, 1].map(() => onboarded()),
      );
      for (const member of [archiver, mentioned]) await befriend(kevin, member);
      const tokens = new Map<TestUser, string>();
      for (const user of [archiver, mentioned])
        tokens.set(user, await device(user));
      const crew = await group(kevin, [archiver, mentioned]);
      for (const member of [archiver, mentioned])
        await as(member)
          .patch(`/v1/chats/${crew.id}`, { is_archived_for_me: true })
          .expect(200);
      const { body: message } = await as(kevin)
        .post(`/v1/chats/${crew.id}/messages`, {
          id: randomUUID(),
          content: 'Can you bring the net?',
          mentions: [mentioned.id],
        })
        .expect(201);
      await chats.pushMessage({ message_id: message.id });
      expect(tokensPushed(message.id)).toEqual(
        new Set([tokens.get(mentioned)]),
      );
    });

    it('reads a location as 📍 and its name, or 📍 Location, unless it has a caption', async () => {
      const kevin = await onboarded('Kevin');
      const friend = await onboarded();
      await befriend(kevin, friend);
      const token = await device(friend);
      const room = await direct(kevin, friend);
      for (const [fields, body] of [
        [{ location: { ...PIN, name: 'GOR Bintaro' } }, '📍 GOR Bintaro'],
        [{ location: PIN }, '📍 Location'],
        [
          { content: 'Meet here', location: { ...PIN, name: 'GOR Bintaro' } },
          'Meet here',
        ],
      ] as const) {
        const { body: message } = await as(kevin)
          .post(`/v1/chats/${room.id}/messages`, {
            id: randomUUID(),
            ...fields,
          })
          .expect(201);
        await chats.pushMessage({ message_id: message.id });
        expect(pushedFor(message.id)[0]).toMatchObject({
          token,
          title: 'Kevin',
          body,
        });
      }
    });
  });

  describe('DELETE /chats/{id}/messages/{message_id}', () => {
    it('unsends the sender’s text messages once, and answers 404 for anything else', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const crew = await group(caller, [friend]);
      const message = await send(caller, crew.id);
      const theirs = await send(friend, crew.id);
      const url = (id: string, roomId = crew.id) =>
        `/v1/chats/${roomId}/messages/${id}`;

      await as(caller).delete(url(message.id)).expect(204);
      const row = await db
        .selectFrom('messages')
        .select(['content', 'unsent_at'])
        .where('id', '=', message.id)
        .executeTakeFirstOrThrow();
      expect(row).toEqual({ content: null, unsent_at: expect.any(Date) });
      await as(caller).delete(url(message.id)).expect(204);
      expect(
        (
          await db
            .selectFrom('messages')
            .select('unsent_at')
            .where('id', '=', message.id)
            .executeTakeFirstOrThrow()
        ).unsent_at,
      ).toEqual(row.unsent_at);
      const { body } = await as(friend)
        .get(`/v1/chats/${crew.id}/messages`)
        .expect(200);
      expect(
        body.items.find((m: { id: string }) => m.id === message.id),
      ).toMatchObject({
        content: null,
        unsent_at: row.unsent_at!.toISOString(),
        is_removed: false,
      });

      const system = await db
        .selectFrom('messages')
        .select('id')
        .where('chat_room_id', '=', crew.id)
        .where('kind', '=', 'system')
        .executeTakeFirstOrThrow();
      const other = await direct(caller, friend);
      for (const target of [
        url(theirs.id),
        url(system.id),
        url(randomUUID()),
        url(message.id, other.id),
      ])
        await as(caller).delete(target).expect(404).expect(code('NOT_FOUND'));
      const outsider = await onboarded();
      await as(outsider).delete(url(theirs.id)).expect(404);
      await as(caller).delete(url('nope')).expect(400);
    });

    it('leaves nothing of what was sent', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const crew = await group(caller, [friend]);
      const quoted = await send(friend, crew.id);
      const { body: message } = await as(caller)
        .post(`/v1/chats/${crew.id}/messages`, {
          id: randomUUID(),
          content: '@Test bring water',
          reply_to_id: quoted.id,
          is_forwarded: true,
          mentions: [friend.id],
          mention_ranges: [{ user_id: friend.id, start: 0, length: 5 }],
        })
        .expect(201);
      const url = `/v1/chats/${crew.id}/messages/${message.id}`;
      await as(caller).patch(url, { content: 'Bring water' }).expect(200);
      await as(caller).delete(url).expect(204);

      const { body } = await as(friend)
        .get(`/v1/chats/${crew.id}/messages`)
        .expect(200);
      expect(
        body.items.find((m: { id: string }) => m.id === message.id),
      ).toMatchObject({
        content: null,
        is_forwarded: false,
        mentions: [],
        mention_ranges: [],
        reply_to: null,
        edited_at: null,
      });
    });
  });

  describe('chat media', () => {
    it('sends uploaded photos and videos, signs their URLs, compares retries and deletes the files on unsend', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const room = await direct(caller, friend);
      const id = randomUUID();
      const photo = await uploadMedia(caller, room.id, id);
      const video = await uploadMedia(caller, room.id, id, 'video/mp4');
      const thumbnail = await uploadMedia(caller, room.id, id);
      const attachments = [
        { file_path: photo, media_type: 'photo', width: 1600, height: 1200 },
        {
          file_path: video,
          media_type: 'video',
          thumbnail_path: thumbnail,
          duration_seconds: 42,
          width: 1080,
          height: 1920,
        },
      ];

      const before = Date.now();
      const { body: message } = await as(caller)
        .post(`/v1/chats/${room.id}/messages`, { id, attachments })
        .expect(201);
      expect(message.content).toBeNull();
      expect(
        message.attachments.map((a: { file_path: string }) => a.file_path),
      ).toEqual([photo, video]);
      const byPath = (
        list: { file_path: string; url: string; thumbnail_url: string }[],
        path: string,
      ) => list.find((a) => a.file_path === path)!;
      expect(byPath(message.attachments, photo)).toEqual({
        id: expect.any(String),
        media_type: 'photo',
        file_path: photo,
        url: expect.stringContaining(
          `${SUPABASE_URL}/storage/v1/object/sign/chat-media/${photo}?token=`,
        ),
        url_expires_at: expect.any(String),
        thumbnail_path: null,
        thumbnail_url: null,
        duration_seconds: null,
        width: 1600,
        height: 1200,
      });
      expect(byPath(message.attachments, video)).toMatchObject({
        media_type: 'video',
        thumbnail_path: thumbnail,
        thumbnail_url: expect.stringContaining(
          `/object/sign/chat-media/${thumbnail}?token=`,
        ),
        duration_seconds: 42,
      });
      const expiresAt = Date.parse(message.attachments[0].url_expires_at);
      expect(expiresAt).toBeGreaterThanOrEqual(before + HOUR);
      expect(expiresAt).toBeLessThanOrEqual(Date.now() + HOUR);

      const { body: retry } = await as(caller)
        .post(`/v1/chats/${room.id}/messages`, { id, attachments })
        .expect(200);
      expect(retry.id).toBe(id);
      for (const changed of [
        [...attachments].reverse(),
        [attachments[0]],
        [{ ...attachments[0], width: 800 }, attachments[1]],
        [attachments[0], { ...attachments[1], duration_seconds: 41 }],
      ])
        await as(caller)
          .post(`/v1/chats/${room.id}/messages`, { id, attachments: changed })
          .expect(409)
          .expect(code('MESSAGE_ID_CONFLICT'));

      const { body: page } = await as(friend)
        .get(`/v1/chats/${room.id}/messages`)
        .expect(200);
      const read = page.items.find((m: { id: string }) => m.id === id);
      for (const path of [photo, video]) {
        const attachment = byPath(read.attachments, path);
        expect((await fetch(attachment.url)).status).toBe(200);
      }
      expect(
        (await fetch(byPath(read.attachments, video).thumbnail_url)).status,
      ).toBe(200);
      const listed = (await list(friend)).items.find((r) => r.id === room.id)!;
      expect(
        (listed.last_message as { media_types: string[] }).media_types,
      ).toEqual(['photo', 'video']);

      await as(caller)
        .delete(`/v1/chats/${room.id}/messages/${id}`)
        .expect(204);
      for (const path of [photo, video, thumbnail])
        await expect(mediaExists(path)).resolves.toBe(false);
      await expect(
        db
          .selectFrom('message_attachments')
          .select('id')
          .where('message_id', '=', id)
          .execute(),
      ).resolves.toEqual([]);
      const { body: after } = await as(friend)
        .get(`/v1/chats/${room.id}/messages`)
        .expect(200);
      expect(
        after.items.find((m: { id: string }) => m.id === id),
      ).toMatchObject({ content: null, attachments: [] });
      expect(
        (await list(friend)).items.find((r) => r.id === room.id)!.last_message,
      ).toMatchObject({ id, media_types: [] });

      // A message with text and a photo keeps its text.
      const captioned = randomUUID();
      const captionPhoto = await uploadMedia(caller, room.id, captioned);
      await as(caller)
        .post(`/v1/chats/${room.id}/messages`, {
          id: captioned,
          content: ' Court 3 ',
          attachments: [{ file_path: captionPhoto, media_type: 'photo' }],
        })
        .expect(201)
        .expect(({ body }) =>
          expect(body).toMatchObject({
            content: 'Court 3',
            attachments: [{ width: null, height: null }],
          }),
        );

      // Attachments come back in the order they were sent.
      const albumId = randomUUID();
      const album: string[] = [];
      for (let i = 0; i < 4; i++)
        album.push(await uploadMedia(caller, room.id, albumId));
      await as(caller)
        .post(`/v1/chats/${room.id}/messages`, {
          id: albumId,
          attachments: album.map((file_path) => ({
            file_path,
            media_type: 'photo',
          })),
        })
        .expect(201);
      const { body: albumPage } = await as(friend)
        .get(`/v1/chats/${room.id}/messages`)
        .expect(200);
      expect(
        albumPage.items
          .find((m: { id: string }) => m.id === albumId)
          .attachments.map((a: { file_path: string }) => a.file_path),
      ).toEqual(album);
    });

    it('authorises chat_media uploads as sending does', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      const stranger = await onboarded();
      const outsider = await onboarded();
      await befriend(caller, friend);
      const crew = await group(caller, [friend]);
      const upload = (user: TestUser, roomId: string, fields: object = {}) =>
        as(user).post('/v1/uploads', {
          purpose: 'chat_media',
          content_type: 'image/jpeg',
          chat_room_id: roomId,
          message_id: randomUUID(),
          ...fields,
        });

      await upload(outsider, crew.id).expect(404).expect(code('NOT_FOUND'));
      await upload(caller, randomUUID()).expect(404).expect(code('NOT_FOUND'));
      for (const fields of [
        { content_type: 'image/gif' },
        { message_id: undefined },
        { chat_room_id: undefined },
        { message_id: '1b1e9b3a-0d6f-1f0e-9c8e-8b7e0b1c2d3e' },
        { session_id: randomUUID() },
      ])
        await upload(caller, crew.id, fields)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));

      // The blocker can't send media; the blocked user can, unaware.
      const blocked = await direct(caller, friend);
      await block(friend, caller);
      await upload(friend, blocked.id)
        .expect(403)
        .expect(code('MESSAGE_NOT_ALLOWED'));
      await upload(caller, blocked.id).expect(201);

      const request = await direct(caller, stranger);
      await db
        .updateTable('chat_rooms')
        .set({ request_status: 'declined' })
        .where('id', '=', request.id)
        .execute();
      await upload(caller, request.id)
        .expect(403)
        .expect(code('MESSAGE_REQUEST_DECLINED'));

      const session = await createSession(caller);
      const sessionChat = await sessionRoom(session.id);
      await as(caller)
        .post(`/v1/sessions/${session.id}/cancel`, { reason: 'Rain' })
        .expect(200);
      await upload(caller, sessionChat)
        .expect(409)
        .expect(code('CHAT_ARCHIVED'));
    });

    it('refuses paths that aren’t uploaded files of the message, and bad attachments', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const room = await direct(caller, friend);
      const crew = await group(caller, [friend]);
      const id = randomUUID();
      const photo = await uploadMedia(caller, room.id, id);
      const video = await uploadMedia(caller, room.id, id, 'video/mp4');
      const png = await uploadMedia(caller, room.id, id, 'image/png');
      const otherMessage = await uploadMedia(caller, room.id, randomUUID());
      const otherRoom = await uploadMedia(caller, crew.id, id);
      const send = (attachments: object[], content?: string) =>
        as(caller).post(`/v1/chats/${room.id}/messages`, {
          id,
          content,
          attachments,
        });
      const asPhoto = (file_path: string) => ({
        file_path,
        media_type: 'photo',
      });
      const asVideo = (thumbnail_path: string) => ({
        file_path: video,
        media_type: 'video',
        thumbnail_path,
        duration_seconds: 10,
      });

      for (const attachments of [
        [asPhoto(otherMessage)],
        [asPhoto(otherRoom)],
        [asPhoto(`${room.id}/${id}/${randomUUID()}.jpg`)],
        [asPhoto(`${room.id}/${id}/../${id}/${photo.split('/')[2]}`)],
        [asPhoto(photo), asVideo(png)],
        [asVideo(`${room.id}/${id}/${randomUUID()}.jpg`)],
        // The file's type must match media_type.
        [asPhoto(video)],
        [{ ...asVideo(photo), file_path: png }],
      ])
        await send(attachments).expect(400).expect(code('INVALID_FILE_PATH'));

      for (const [attachments, path] of [
        [
          Array.from({ length: 11 }, (_, i) =>
            asPhoto(`${room.id}/${id}/${i}.jpg`),
          ),
          ['attachments'],
        ],
        [
          [{ file_path: video, media_type: 'video', duration_seconds: 10 }],
          ['attachments', 0, 'thumbnail_path'],
        ],
        [
          [{ ...asVideo(photo), duration_seconds: 61 }],
          ['attachments', 0, 'duration_seconds'],
        ],
        [
          [{ ...asPhoto(photo), thumbnail_path: photo }],
          ['attachments', 0, 'thumbnail_path'],
        ],
        [[asPhoto(photo), asPhoto(photo)], ['attachments']],
        [
          [{ file_path: photo, media_type: 'gif' }],
          ['attachments', 0, 'media_type'],
        ],
        [[], ['content']],
      ] as const) {
        const res = await send([...attachments])
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
        expect(res.body.issues).toContainEqual(
          expect.objectContaining({ path }),
        );
      }
      expect(await messagesOf(room.id)).toHaveLength(0);
    });
  });

  describe('storage-orphans', () => {
    /** An avatar or cover upload through its signed URL; returns the path. */
    async function uploadImage(
      caller: TestUser,
      body: { purpose: string; session_id?: string },
    ): Promise<string> {
      const { body: upload } = await as(caller)
        .post('/v1/uploads', { ...body, content_type: 'image/jpeg' })
        .expect(201);
      const { error } = await storage
        .from(upload.bucket)
        .uploadToSignedUrl(
          upload.path,
          upload.token,
          new Blob([new Uint8Array(8)], { type: 'image/jpeg' }),
          { contentType: 'image/jpeg' },
        );
      expect(error).toBeNull();
      uploadedImages[upload.bucket as keyof typeof uploadedImages].push(
        upload.path,
      );
      return upload.path as string;
    }

    it('removes unreferenced objects older than 24 hours from each bucket and keeps the rest', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const room = await direct(caller, friend);
      const session = await createSession(caller);
      const avatar = () => uploadImage(caller, { purpose: 'avatar' });
      const cover = () =>
        uploadImage(caller, {
          purpose: 'session_cover',
          session_id: session.id,
        });
      const media = () => uploadMedia(caller, room.id, randomUUID());

      const photo = await avatar();
      await as(caller).patch('/v1/me', { photo_path: photo }).expect(200);
      const sessionCover = await cover();
      await as(caller)
        .patch(`/v1/sessions/${session.id}`, { cover_photo_path: sessionCover })
        .expect(200);
      const messageId = randomUUID();
      const video = await uploadMedia(caller, room.id, messageId, 'video/mp4');
      const thumbnail = await uploadMedia(caller, room.id, messageId);
      await as(caller)
        .post(`/v1/chats/${room.id}/messages`, {
          id: messageId,
          attachments: [
            {
              file_path: video,
              media_type: 'video',
              thumbnail_path: thumbnail,
              duration_seconds: 42,
              width: 1080,
              height: 1920,
            },
          ],
        })
        .expect(201);
      const referenced = {
        avatars: [photo],
        'session-covers': [sessionCover],
        'chat-media': [video, thumbnail],
      };
      const orphans = {
        avatars: [await avatar()],
        'session-covers': [await cover()],
        'chat-media': [await media()],
      };
      const recent = {
        avatars: [await avatar()],
        'session-covers': [await cover()],
        'chat-media': [await media()],
      };
      const old = [referenced, orphans].flatMap((paths) =>
        Object.values(paths).flat(),
      );
      await sql`
        update storage.objects set created_at = now() - interval '25 hours'
        where name in (${sql.join(old)})
      `.execute(db);

      await app.get(UploadsService).removeOrphans();

      const exist = async (paths: Record<string, string[]>) =>
        Promise.all(
          Object.entries(paths).flatMap(([bucket, names]) =>
            names.map(
              async (name) => (await storage.from(bucket).exists(name)).data,
            ),
          ),
        );
      expect(await exist(orphans)).toEqual([false, false, false]);
      expect(await exist(referenced)).toEqual([true, true, true, true]);
      expect(await exist(recent)).toEqual([true, true, true]);
    });
  });

  describe('replies, reactions and Delete for me', () => {
    const changedAt = async (roomId: string) =>
      (
        await db
          .selectFrom('chat_room_changes')
          .select('changed_at')
          .where('chat_room_id', '=', roomId)
          .executeTakeFirst()
      )?.changed_at;

    const messageOf = async (
      caller: TestUser,
      roomId: string,
      id: string,
    ): Promise<Record<string, unknown> | undefined> => {
      const { body } = await as(caller)
        .get(`/v1/chats/${roomId}/messages`)
        .expect(200);
      return body.items.find((m: { id: string }) => m.id === id);
    };

    it('quotes the replied message as it is now, and checks reply_to_id', async () => {
      const caller = await onboarded('Bima');
      const friend = await onboarded('Sari');
      await befriend(caller, friend);
      const crew = await group(caller, [friend]);
      const quoted = await send(friend, crew.id, 'Bring the rackets?');
      const id = randomUUID();
      const { body: reply } = await as(caller)
        .post(`/v1/chats/${crew.id}/messages`, {
          id,
          content: 'Yes, two.',
          reply_to_id: quoted.id,
        })
        .expect(201);
      expect(reply).toMatchObject({
        reply_to: {
          id: quoted.id,
          sender: summary(friend, true, 'Sari'),
          content: 'Bring the rackets?',
          media_types: [],
          unsent_at: null,
          is_removed: false,
        },
        reactions: [],
      });
      // A retry must name the same quote.
      await as(caller)
        .post(`/v1/chats/${crew.id}/messages`, {
          id,
          content: 'Yes, two.',
          reply_to_id: quoted.id,
        })
        .expect(200);
      await as(caller)
        .post(`/v1/chats/${crew.id}/messages`, { id, content: 'Yes, two.' })
        .expect(409)
        .expect(code('MESSAGE_ID_CONFLICT'));

      // Unsending the quoted message empties the quote.
      await as(friend)
        .delete(`/v1/chats/${crew.id}/messages/${quoted.id}`)
        .expect(204);
      expect((await messageOf(friend, crew.id, id))!.reply_to).toMatchObject({
        id: quoted.id,
        content: null,
        unsent_at: expect.any(String),
      });

      // Not unsent ones, system lines, nor other rooms' messages.
      const system = await db
        .selectFrom('messages')
        .select('id')
        .where('chat_room_id', '=', crew.id)
        .where('kind', '=', 'system')
        .executeTakeFirstOrThrow();
      const pair = await direct(caller, friend);
      const elsewhere = await send(caller, pair.id);
      for (const target of [quoted.id, system.id, elsewhere.id, randomUUID()]) {
        const { body } = await as(caller)
          .post(`/v1/chats/${crew.id}/messages`, {
            id: randomUUID(),
            content: 'x',
            reply_to_id: target,
          })
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
        expect(body.issues).toEqual([
          expect.objectContaining({ path: ['reply_to_id'] }),
        ]);
      }
    });

    it('keeps one reaction per member, groups them by emoji and signals the change', async () => {
      const caller = await onboarded('Bima');
      const friends = await Promise.all(
        ['Sari', 'Raka'].map((name) => onboarded(name)),
      );
      for (const f of friends) await befriend(caller, f);
      const crew = await group(caller, friends);
      const message = await send(caller, crew.id);
      const url = `/v1/chats/${crew.id}/messages/${message.id}/reaction`;
      const [sari, raka] = friends;

      await as(sari).put(url, { emoji: '❤️' }).expect(204);
      const first = await changedAt(crew.id);
      expect(first).toBeInstanceOf(Date);
      await as(raka).put(url, { emoji: '👍' }).expect(204);
      await as(caller).put(url, { emoji: '👍' }).expect(204);
      // As Sari sees them: the most chosen first, users in the order they
      // reacted, is_friend relative to her.
      expect((await messageOf(sari, crew.id, message.id))!.reactions).toEqual([
        {
          emoji: '👍',
          users: [summary(raka, false, 'Raka'), summary(caller, true, 'Bima')],
        },
        { emoji: '❤️', users: [summary(sari, false, 'Sari')] },
      ]);

      // Another emoji replaces the member's reaction; the same one changes nothing.
      await as(raka).put(url, { emoji: '❤️' }).expect(204);
      const changed = await changedAt(crew.id);
      expect(changed!.getTime()).toBeGreaterThan(first!.getTime());
      await as(raka).put(url, { emoji: '❤️' }).expect(204);
      expect(await changedAt(crew.id)).toEqual(changed);
      expect(
        (await messageOf(caller, crew.id, message.id))!.reactions,
      ).toMatchObject([
        { emoji: '❤️', users: [{ id: sari.id }, { id: raka.id }] },
        { emoji: '👍', users: [{ id: caller.id }] },
      ]);

      await as(caller).delete(url).expect(204);
      await as(caller).delete(url).expect(204);
      expect(
        (await messageOf(caller, crew.id, message.id))!.reactions,
      ).toMatchObject([{ emoji: '❤️', users: [{}, {}] }]);

      // Only the six, and only on messages that are there.
      await as(sari)
        .put(url, { emoji: '🔥' })
        .expect(400)
        .expect(code('VALIDATION_FAILED'));
      const system = await db
        .selectFrom('messages')
        .select('id')
        .where('chat_room_id', '=', crew.id)
        .where('kind', '=', 'system')
        .executeTakeFirstOrThrow();
      const unsent = await send(sari, crew.id);
      await as(sari)
        .delete(`/v1/chats/${crew.id}/messages/${unsent.id}`)
        .expect(204);
      for (const target of [system.id, unsent.id, randomUUID()])
        await as(caller)
          .put(`/v1/chats/${crew.id}/messages/${target}/reaction`, {
            emoji: '👍',
          })
          .expect(404)
          .expect(code('NOT_FOUND'));
    });

    it('refuses reactions where sending is refused, and hides a blocked user’s from the blocker', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const pair = await direct(caller, friend);
      const message = await send(friend, pair.id);
      const mine = await send(caller, pair.id);
      const reaction = (user: TestUser, id: string) =>
        as(user).put(`/v1/chats/${pair.id}/messages/${id}/reaction`, {
          emoji: '👍',
        });
      await reaction(friend, mine.id).expect(204);
      await block(caller, friend);
      await reaction(caller, message.id)
        .expect(403)
        .expect(code('MESSAGE_NOT_ALLOWED'));
      // The blocked user's new reaction goes through for them only; the
      // one from before the block stays.
      await reaction(friend, message.id).expect(204);
      const reactionsOn = async (user: TestUser, id: string) => {
        const { body } = await as(user)
          .get(`/v1/chats/${pair.id}/messages`)
          .expect(200);
        return (
          body as { items: { id: string; reactions: unknown[] }[] }
        ).items.find((m) => m.id === id)!.reactions;
      };
      expect(await reactionsOn(friend, message.id)).toHaveLength(1);
      expect(await reactionsOn(caller, message.id)).toEqual([]);
      expect(await reactionsOn(caller, mine.id)).toHaveLength(1);

      const session = await createSession(caller);
      const chat = await sessionRoom(session.id);
      const line = await send(caller, chat);
      await as(caller)
        .post(`/v1/sessions/${session.id}/cancel`, { reason: 'Rain' })
        .expect(200);
      const url = `/v1/chats/${chat}/messages/${line.id}/reaction`;
      await as(caller)
        .put(url, { emoji: '👍' })
        .expect(409)
        .expect(code('CHAT_ARCHIVED'));
      await as(caller).delete(url).expect(409).expect(code('CHAT_ARCHIVED'));
    });

    it('hides a message from the caller only, in the list and the Inbox', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const pair = await direct(caller, friend);
      const kept = await send(friend, pair.id, 'See you at 7');
      const hidden = await send(friend, pair.id, 'Typo');
      const hide = (id: string, by = caller) =>
        as(by).post(`/v1/chats/${pair.id}/messages/${id}/hide`);

      await hide(hidden.id).expect(204);
      await hide(hidden.id).expect(204);
      expect(await messageOf(caller, pair.id, hidden.id)).toBeUndefined();
      expect(await messageOf(caller, pair.id, kept.id)).toBeDefined();
      expect(await messageOf(friend, pair.id, hidden.id)).toBeDefined();
      const inbox = async (who: TestUser) =>
        (await list(who)).items.find((r) => r.id === pair.id)!.last_message;
      expect(await inbox(caller)).toMatchObject({ id: kept.id });
      expect(await inbox(friend)).toMatchObject({ id: hidden.id });

      const crew = await group(caller, [friend]);
      const system = await db
        .selectFrom('messages')
        .select('id')
        .where('chat_room_id', '=', crew.id)
        .where('kind', '=', 'system')
        .executeTakeFirstOrThrow();
      await as(caller)
        .post(`/v1/chats/${crew.id}/messages/${system.id}/hide`)
        .expect(404)
        .expect(code('NOT_FOUND'));
      await hide(randomUUID()).expect(404).expect(code('NOT_FOUND'));
      const outsider = await onboarded();
      await hide(kept.id, outsider).expect(404).expect(code('NOT_FOUND'));
    });

    it('signals a read only when it reads new messages', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const pair = await direct(caller, friend);
      await send(caller, pair.id);
      // Reading my own message changes nobody's receipts.
      await as(caller).post(`/v1/chats/${pair.id}/read`).expect(204);
      expect(await changedAt(pair.id)).toBeUndefined();
      await as(friend).post(`/v1/chats/${pair.id}/read`).expect(204);
      const read = await changedAt(pair.id);
      expect(read).toBeInstanceOf(Date);
      await as(friend).post(`/v1/chats/${pair.id}/read`).expect(204);
      expect(await changedAt(pair.id)).toEqual(read);
    });

    it('signals no read by a pending request’s recipient, whose reaction accepts it', async () => {
      const sender = await onboarded();
      const recipient = await onboarded();
      const room = await direct(sender, recipient);
      const message = await send(sender, room.id);
      const react = (user: TestUser) =>
        as(user).put(`/v1/chats/${room.id}/messages/${message.id}/reaction`, {
          emoji: '👍',
        });

      await as(recipient).post(`/v1/chats/${room.id}/read`).expect(204);
      expect(await changedAt(room.id)).toBeUndefined();
      // The sender's own reaction doesn't accept.
      await react(sender).expect(204);
      expect((await roomRow(room.id)).request_status).toBe('pending');

      await react(recipient).expect(204);
      expect((await roomRow(room.id)).request_status).toBe('accepted');
      const { body } = await as(sender).get(`/v1/chats/${room.id}`).expect(200);
      expect(
        (
          body.members as { user: { id: string }; last_read_at: unknown }[]
        ).find((m) => m.user.id === recipient.id)!.last_read_at,
      ).toEqual(expect.any(String));
    });

    it('accepts a pending request when its recipient pins a message, not when the sender does or on an unpin', async () => {
      const sender = await onboarded();
      const recipient = await onboarded();
      const room = await direct(sender, recipient);
      const [first, second] = [
        await send(sender, room.id),
        await send(sender, room.id),
      ];
      const path = `/v1/chats/${room.id}/pinned-message`;
      const status = async () => (await roomRow(room.id)).request_status;

      await as(sender).put(path, { message_id: first.id }).expect(204);
      expect(await status()).toBe('pending');
      await as(recipient).delete(path).expect(204);
      expect(await status()).toBe('pending');
      await as(recipient).put(path, { message_id: second.id }).expect(204);
      expect(await status()).toBe('accepted');
    });

    it('never shows the sender of a declined request that its recipient read it', async () => {
      const sender = await onboarded();
      const recipient = await onboarded();
      const room = await direct(sender, recipient);
      await send(sender, room.id);
      const read = () =>
        as(recipient).post(`/v1/chats/${room.id}/read`).expect(204);
      const seenBySender = async () => {
        const { body } = await as(sender)
          .get(`/v1/chats/${room.id}`)
          .expect(200);
        return (
          body.members as { user: { id: string }; last_read_at: unknown }[]
        ).find((m) => m.user.id === recipient.id)!.last_read_at;
      };

      // Declined unread, then opened: no Realtime signal either.
      await as(recipient)
        .patch(`/v1/chats/${room.id}`, { request_status: 'declined' })
        .expect(200);
      await read();
      expect(await seenBySender()).toBeNull();
      expect(await changedAt(room.id)).toBeUndefined();
    });

    it('clears the reactions of an unsent message', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const pair = await direct(caller, friend);
      const message = await send(caller, pair.id);
      await as(friend)
        .put(`/v1/chats/${pair.id}/messages/${message.id}/reaction`, {
          emoji: '❤️',
        })
        .expect(204);

      await as(caller)
        .delete(`/v1/chats/${pair.id}/messages/${message.id}`)
        .expect(204);

      expect(await messageOf(friend, pair.id, message.id)).toMatchObject({
        unsent_at: expect.any(String),
        reactions: [],
      });
    });
  });

  describe('edit, forward, pins and mentions', () => {
    const changedAt = async (roomId: string) =>
      (
        await db
          .selectFrom('chat_room_changes')
          .select('changed_at')
          .where('chat_room_id', '=', roomId)
          .executeTakeFirst()
      )?.changed_at;

    const messageOf = async (caller: TestUser, roomId: string, id: string) => {
      const { body } = await as(caller)
        .get(`/v1/chats/${roomId}/messages`)
        .expect(200);
      return (body.items as Record<string, unknown>[]).find((m) => m.id === id);
    };

    const systemLine = (roomId: string) =>
      db
        .selectFrom('messages')
        .select('id')
        .where('chat_room_id', '=', roomId)
        .where('kind', '=', 'system')
        .executeTakeFirstOrThrow()
        .then((m) => m.id);

    const edit = (by: TestUser, roomId: string, id: string, content: string) =>
      as(by).patch(`/v1/chats/${roomId}/messages/${id}`, { content });

    const pin = (by: TestUser, roomId: string, messageId: string) =>
      as(by).put(`/v1/chats/${roomId}/pinned-message`, {
        message_id: messageId,
      });

    const pinnedFor = async (caller: TestUser, roomId: string) =>
      (await as(caller).get(`/v1/chats/${roomId}`).expect(200)).body
        .pinned_message as Record<string, unknown> | null;

    const pinLines = async (roomId: string) =>
      (await messagesOf(roomId)).filter((m) => m.event === 'message_pinned');

    it('edits the sender’s own text for 15 minutes, as replies then quote it', async () => {
      const caller = await onboarded('Bima');
      const friend = await onboarded('Sari');
      await befriend(caller, friend);
      const crew = await group(caller, [friend]);
      const message = await send(caller, crew.id);
      const reply = await as(friend)
        .post(`/v1/chats/${crew.id}/messages`, {
          id: randomUUID(),
          content: 'Thanks',
          reply_to_id: message.id,
        })
        .expect(201)
        .then((r) => r.body as { id: string });

      const { body } = await edit(
        caller,
        crew.id,
        message.id,
        ' Parking is in front. ',
      ).expect(200);
      expect(body).toMatchObject({
        id: message.id,
        content: 'Parking is in front.',
        sent_at: message.sent_at,
        edited_at: expect.any(String),
      });
      // The same text changes nothing.
      const { body: again } = await edit(
        caller,
        crew.id,
        message.id,
        'Parking is in front.',
      ).expect(200);
      expect(again.edited_at).toBe(body.edited_at);
      expect(await messageOf(friend, crew.id, reply.id)).toMatchObject({
        reply_to: { id: message.id, content: 'Parking is in front.' },
      });

      for (const [content, issue] of [
        ['  ', 'too_small'],
        ['x'.repeat(4001), 'too_big'],
      ] as const) {
        const { body: refused } = await edit(
          caller,
          crew.id,
          message.id,
          content,
        )
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
        expect(refused.issues).toEqual([
          expect.objectContaining({ path: ['content'], code: issue }),
        ]);
      }

      const unsent = await send(caller, crew.id, 'Oops');
      await as(caller)
        .delete(`/v1/chats/${crew.id}/messages/${unsent.id}`)
        .expect(204);
      for (const [by, id] of [
        [friend, message.id],
        [caller, await systemLine(crew.id)],
        [caller, unsent.id],
        [caller, randomUUID()],
      ] as const)
        await edit(by, crew.id, id, 'Edited')
          .expect(404)
          .expect(code('NOT_FOUND'));

      await db
        .updateTable('messages')
        .set({ sent_at: new Date(Date.now() - 16 * 60 * 1000) })
        .where('id', '=', message.id)
        .execute();
      await edit(caller, crew.id, message.id, 'Too late')
        .expect(409)
        .expect(code('EDIT_WINDOW_CLOSED'));
    });

    it('edits where sending is allowed: never by the blocker or in an archived room', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const pair = await direct(caller, friend);
      const mine = await send(caller, pair.id);
      const theirs = await send(friend, pair.id);
      await block(caller, friend);
      await edit(caller, pair.id, mine.id, 'Edited')
        .expect(403)
        .expect(code('MESSAGE_NOT_ALLOWED'));
      // The blocked user is never told (chats.md § Blocks).
      await edit(friend, pair.id, theirs.id, 'Edited').expect(200);

      const session = await createSession(caller);
      const chat = await sessionRoom(session.id);
      const line = await send(caller, chat);
      await as(caller)
        .post(`/v1/sessions/${session.id}/cancel`, { reason: 'Rain' })
        .expect(200);
      await edit(caller, chat, line.id, 'Edited')
        .expect(409)
        .expect(code('CHAT_ARCHIVED'));
    });

    it('labels a forwarded message and compares the label on a retry', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const pair = await direct(caller, friend);
      const id = randomUUID();
      const forward = { id, content: 'Join us', is_forwarded: true };
      const { body } = await as(caller)
        .post(`/v1/chats/${pair.id}/messages`, forward)
        .expect(201);
      expect(body).toMatchObject({ is_forwarded: true, mentions: [] });
      await as(caller)
        .post(`/v1/chats/${pair.id}/messages`, forward)
        .expect(200);
      await as(caller)
        .post(`/v1/chats/${pair.id}/messages`, { id, content: 'Join us' })
        .expect(409)
        .expect(code('MESSAGE_ID_CONFLICT'));
      expect((await send(caller, pair.id)).is_forwarded).toBe(false);
    });

    it('stores mentions of other members in group and session chats, and refuses any other', async () => {
      const caller = await onboarded('Bima');
      const sari = await onboarded('Sari');
      const raka = await onboarded('Raka');
      const outsider = await onboarded();
      for (const friend of [sari, raka]) await befriend(caller, friend);
      const crew = await group(caller, [sari, raka]);
      const id = randomUUID();
      const mention = (mentions: string[], room = crew.id, messageId = id) =>
        as(caller).post(`/v1/chats/${room}/messages`, {
          id: messageId,
          content: '@Sari @Raka bring water',
          mentions,
        });

      const { body } = await mention([sari.id, raka.id]).expect(201);
      expect(body.mentions).toEqual([
        summary(raka, true, 'Raka'),
        summary(sari, true, 'Sari'),
      ]);
      expect(await messageOf(sari, crew.id, id)).toMatchObject({
        mentions: [{ id: raka.id }, { id: sari.id }],
      });
      await mention([raka.id, sari.id]).expect(200);
      await mention([sari.id]).expect(409).expect(code('MESSAGE_ID_CONFLICT'));

      const pair = await direct(caller, sari);
      for (const [mentions, room] of [
        [[caller.id], crew.id],
        [[outsider.id], crew.id],
        [[sari.id, sari.id], crew.id],
        [Array.from({ length: 21 }, () => randomUUID()), crew.id],
        [[sari.id], pair.id],
      ] as const) {
        const { body: refused } = await mention(
          [...mentions],
          room,
          randomUUID(),
        )
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
        expect(refused.issues).toEqual([
          expect.objectContaining({ path: ['mentions'] }),
        ]);
      }

      const session = await createSession(caller);
      const chat = await sessionRoom(session.id);
      await as(sari).post(`/v1/sessions/${session.id}/join`).expect(200);
      await mention([sari.id], chat, randomUUID()).expect(201);
      await mention([raka.id], chat, randomUUID()).expect(400);
    });

    it('keeps where a mention stands after a rename, until an edit or unsend replaces the text', async () => {
      const caller = await onboarded('Bima');
      const sari = await onboarded('Sari');
      await befriend(caller, sari);
      const crew = await group(caller, [sari]);
      const id = randomUUID();
      const range = (start: number, user = sari) => ({
        user_id: user.id,
        start,
        length: 5,
      });
      const post = (mention_ranges: object[]) =>
        as(caller).post(`/v1/chats/${crew.id}/messages`, {
          id,
          content: '@Sari bring water',
          mentions: [sari.id],
          mention_ranges,
        });

      const { body: refused } = await post([range(0, caller)])
        .expect(400)
        .expect(code('VALIDATION_FAILED'));
      expect(refused.issues).toEqual([
        expect.objectContaining({ path: ['mention_ranges'] }),
      ]);
      const { body: sent } = await post([range(0)]).expect(201);
      expect(sent.mention_ranges).toEqual([range(0)]);
      await post([range(0)]).expect(200);

      await as(sari).patch('/v1/me', { name: 'Dewi' }).expect(200);
      expect(await messageOf(caller, crew.id, id)).toMatchObject({
        mentions: [{ id: sari.id, name: 'Dewi' }],
        mention_ranges: [range(0)],
      });

      const { body: edited } = await as(caller)
        .patch(`/v1/chats/${crew.id}/messages/${id}`, {
          content: 'Please @Sari bring water',
          mention_ranges: [range(7)],
        })
        .expect(200);
      expect(edited.mention_ranges).toEqual([range(7)]);
      // An app that doesn't send them: the old places don't fit the new text.
      const { body: unplaced } = await edit(
        caller,
        crew.id,
        id,
        'Water, @Sari',
      ).expect(200);
      expect(unplaced).toMatchObject({
        mentions: [{ id: sari.id }],
        mention_ranges: [],
      });

      await as(caller)
        .patch(`/v1/chats/${crew.id}/messages/${id}`, {
          content: '@Sari water',
          mention_ranges: [range(0)],
        })
        .expect(200);
      await as(caller)
        .delete(`/v1/chats/${crew.id}/messages/${id}`)
        .expect(204);
      expect(await messageOf(sari, crew.id, id)).toMatchObject({
        content: null,
        mention_ranges: [],
      });
    });

    it('pins one text message per room, with a line in groups, until unpinned or unsent', async () => {
      const caller = await onboarded('Bima');
      const friend = await onboarded('Sari');
      await befriend(caller, friend);
      const crew = await group(caller, [friend]);
      const first = await send(caller, crew.id, 'Meet at gate 3');
      const second = await send(friend, crew.id, 'Bring water');
      // Only a session has a host: not even the group's creator is one.
      expect(
        (await as(caller).get(`/v1/chats/${crew.id}`).expect(200)).body.is_host,
      ).toBe(false);

      await pin(friend, crew.id, first.id).expect(204);
      expect(await pinnedFor(caller, crew.id)).toEqual({
        id: first.id,
        sender: summary(caller, false, 'Bima'),
        content: 'Meet at gate 3',
        location: null,
        media_types: [],
        sent_at: first.sent_at,
      });
      // Pinning the pinned message changes nothing.
      await pin(caller, crew.id, first.id).expect(204);
      expect(await pinLines(crew.id)).toEqual([
        expect.objectContaining({ sender_id: friend.id, content: null }),
      ]);
      // The list leaves the pin out: only the open chat shows it.
      expect(
        (await list(caller)).items.find((r) => r.id === crew.id),
      ).not.toHaveProperty('pinned_message');

      await pin(caller, crew.id, second.id).expect(204);
      expect(await pinnedFor(friend, crew.id)).toMatchObject({
        id: second.id,
      });
      expect(await pinLines(crew.id)).toHaveLength(2);

      // Delete for me hides it from the caller only.
      await as(friend)
        .post(`/v1/chats/${crew.id}/messages/${second.id}/hide`)
        .expect(204);
      expect(await pinnedFor(friend, crew.id)).toBeNull();
      expect(await pinnedFor(caller, crew.id)).toMatchObject({
        id: second.id,
      });

      const touched = await changedAt(crew.id);
      await as(caller)
        .delete(`/v1/chats/${crew.id}/pinned-message`)
        .expect(204);
      expect(await pinnedFor(caller, crew.id)).toBeNull();
      expect(await changedAt(crew.id)).not.toEqual(touched);
      await as(caller)
        .delete(`/v1/chats/${crew.id}/pinned-message`)
        .expect(204);
      expect(await pinLines(crew.id)).toHaveLength(2);

      await pin(caller, crew.id, first.id).expect(204);
      await as(caller)
        .delete(`/v1/chats/${crew.id}/messages/${first.id}`)
        .expect(204);
      expect((await roomRow(crew.id)).pinned_message_id).toBeNull();

      const elsewhere = await send(caller, (await direct(caller, friend)).id);
      for (const id of [
        await systemLine(crew.id),
        first.id,
        elsewhere.id,
        randomUUID(),
      ])
        await pin(caller, crew.id, id).expect(404).expect(code('NOT_FOUND'));
    });

    it('lets only the host pin in a session chat, keeps archived pins, and shows a blocked user’s pin unless the blocker never got the message', async () => {
      const host = await onboarded('Lina');
      const joiner = await onboarded();
      const session = await createSession(host);
      const chat = await sessionRoom(session.id);
      await as(joiner).post(`/v1/sessions/${session.id}/join`).expect(200);
      const line = await send(joiner, chat, 'Court 3');
      await pin(joiner, chat, line.id).expect(403).expect(code('NOT_HOST'));
      await as(joiner)
        .delete(`/v1/chats/${chat}/pinned-message`)
        .expect(403)
        .expect(code('NOT_HOST'));
      await pin(host, chat, line.id).expect(204);
      expect(await pinLines(chat)).toEqual([
        expect.objectContaining({ sender_id: host.id }),
      ]);
      await as(host)
        .post(`/v1/sessions/${session.id}/cancel`, { reason: 'Rain' })
        .expect(200);
      await pin(host, chat, line.id).expect(409).expect(code('CHAT_ARCHIVED'));
      await as(host)
        .delete(`/v1/chats/${chat}/pinned-message`)
        .expect(409)
        .expect(code('CHAT_ARCHIVED'));
      expect(await pinnedFor(joiner, chat)).toMatchObject({ id: line.id });

      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const pair = await direct(caller, friend);
      const mine = await send(caller, pair.id);
      const theirs = await send(friend, pair.id);
      expect(
        (await as(caller).get(`/v1/chats/${pair.id}`).expect(200)).body.is_host,
      ).toBe(false);
      await pin(caller, pair.id, mine.id).expect(204);
      // No line in a direct room: the change signal tells open chats.
      expect(await pinLines(pair.id)).toEqual([]);
      const touched = await changedAt(pair.id);
      expect(touched).toBeInstanceOf(Date);

      await block(caller, friend);
      await pin(caller, pair.id, theirs.id)
        .expect(403)
        .expect(code('MESSAGE_NOT_ALLOWED'));
      // The blocked user pins like any member…
      await pin(friend, pair.id, theirs.id).expect(204);
      expect(await pinnedFor(caller, pair.id)).toMatchObject({
        id: theirs.id,
      });
      expect(await changedAt(pair.id)).not.toEqual(touched);
      // …but a message the blocker never got stays hidden, after unblocking too.
      const unseen = await send(friend, pair.id);
      await pin(friend, pair.id, unseen.id).expect(204);
      expect(await pinnedFor(friend, pair.id)).toMatchObject({
        id: unseen.id,
      });
      await db
        .deleteFrom('blocks')
        .where('blocker_id', '=', caller.id)
        .where('blocked_id', '=', friend.id)
        .execute();
      expect(await pinnedFor(caller, pair.id)).toBeNull();
    });
  });

  describe('search and around', () => {
    const contents = (body: { items: { content: string | null }[] }) =>
      body.items.map((m) => m.content);

    it('searches the room’s text case-insensitively, newest first, without hidden or unsent messages', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const room = await direct(caller, friend);
      const elsewhere = await group(caller, [friend]);
      await send(caller, elsewhere.id, 'Court 1 is free');
      await send(caller, room.id, 'Court 3 at 7pm');
      await send(friend, room.id, '100% sure, court_3');
      await send(caller, room.id, '10 out of 10');
      const which = await send(caller, room.id, 'Which COURT?');
      const hidden = await send(friend, room.id, 'court booked');
      await as(caller)
        .post(`/v1/chats/${room.id}/messages/${hidden.id}/hide`)
        .expect(204);
      const unsent = await send(caller, room.id, 'court gone');
      await as(caller)
        .delete(`/v1/chats/${room.id}/messages/${unsent.id}`)
        .expect(204);

      const search = (caller: TestUser, query: object) =>
        as(caller)
          .get(`/v1/chats/${room.id}/messages`, query)
          .expect(200)
          .then((r) => r.body as { items: { content: string | null }[] });
      expect(contents(await search(caller, { q: ' court ' }))).toEqual([
        'Which COURT?',
        '100% sure, court_3',
        'Court 3 at 7pm',
      ]);
      expect(contents(await search(friend, { q: 'court' }))).toEqual([
        'court booked',
        'Which COURT?',
        '100% sure, court_3',
        'Court 3 at 7pm',
      ]);
      // `%` and `_` match themselves.
      expect(contents(await search(caller, { q: '0%' }))).toEqual([
        '100% sure, court_3',
      ]);
      expect(contents(await search(caller, { q: 't_3' }))).toEqual([
        '100% sure, court_3',
      ]);

      const { body: first } = await as(caller)
        .get(`/v1/chats/${room.id}/messages`, { q: 'court', limit: 2 })
        .expect(200);
      expect(contents(first)).toEqual(['Which COURT?', '100% sure, court_3']);
      expect(first.next_cursor).toBe(first.items[1].id);
      const { body: rest } = await as(caller)
        .get(`/v1/chats/${room.id}/messages`, {
          q: 'court',
          limit: 2,
          before: first.next_cursor,
        })
        .expect(200);
      expect(rest).toMatchObject({ next_cursor: null });
      expect(contents(rest)).toEqual(['Court 3 at 7pm']);

      for (const [query, path] of [
        [{ q: 'court', after: which.id }, ['q']],
        [{ q: 'court', around: which.id }, ['q']],
        [{ q: ' c ' }, ['q']],
        [{ q: 'c'.repeat(101) }, ['q']],
        [{ q: 'court', limit: 51 }, ['limit']],
      ] as const) {
        const res = await as(caller)
          .get(`/v1/chats/${room.id}/messages`, query)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
        expect(res.body.issues).toContainEqual(
          expect.objectContaining({ path }),
        );
      }
      await as(caller)
        .get(`/v1/chats/${room.id}/messages`, {
          q: 'c'.repeat(100),
          limit: 50,
        })
        .expect(200);
    });

    it('opens a message in place, with up to limit / 2 messages on each side, oldest first', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const room = await direct(caller, friend);
      const sent = [];
      for (const n of [1, 2, 3, 4, 5, 6, 7])
        sent.push(await send(n % 2 ? caller : friend, room.id, `m${n}`));
      const around = (id: string, query: object = {}) =>
        as(caller)
          .get(`/v1/chats/${room.id}/messages`, { around: id, ...query })
          .expect(200)
          .then((r) => r.body as { items: { content: string }[] });

      const middle = await around(sent[3].id, { limit: 4 });
      expect(contents(middle)).toEqual(['m2', 'm3', 'm4', 'm5', 'm6']);
      expect(middle).toMatchObject({ next_cursor: null });
      expect(contents(await around(sent[0].id, { limit: 4 }))).toEqual([
        'm1',
        'm2',
        'm3',
      ]);
      expect(contents(await around(sent[6].id, { limit: 5 }))).toEqual([
        'm5',
        'm6',
        'm7',
      ]);
      expect(contents(await around(sent[3].id))).toEqual([
        'm1',
        'm2',
        'm3',
        'm4',
        'm5',
        'm6',
        'm7',
      ]);

      // Hidden messages are left out, the anchor too.
      await as(caller)
        .post(`/v1/chats/${room.id}/messages/${sent[2].id}/hide`)
        .expect(204);
      expect(contents(await around(sent[3].id, { limit: 4 }))).toEqual([
        'm1',
        'm2',
        'm4',
        'm5',
        'm6',
      ]);
      expect(contents(await around(sent[2].id, { limit: 4 }))).toEqual([
        'm1',
        'm2',
        'm4',
        'm5',
      ]);

      const elsewhere = await group(caller, [friend]);
      const foreign = await send(caller, elsewhere.id);
      for (const query of [
        { around: foreign.id },
        { around: randomUUID() },
        { around: sent[3].id, before: sent[4].id },
        { around: sent[3].id, after: sent[2].id },
      ]) {
        const res = await as(caller)
          .get(`/v1/chats/${room.id}/messages`, query)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
        expect(res.body.issues).toContainEqual(
          expect.objectContaining({ path: ['around'] }),
        );
      }
    });
  });

  describe('GET /chats/{id}/media', () => {
    /** A message of `n` uploaded photos. */
    async function sendPhotos(sender: TestUser, roomId: string, n: number) {
      const id = randomUUID();
      const paths: string[] = [];
      for (let i = 0; i < n; i++)
        paths.push(await uploadMedia(sender, roomId, id));
      const { body } = await as(sender)
        .post(`/v1/chats/${roomId}/messages`, {
          id,
          attachments: paths.map((path) => ({
            file_path: path,
            media_type: 'photo',
          })),
        })
        .expect(201);
      return { id, sent_at: body.sent_at as string, paths };
    }

    it('lists attachments by the newest message, in sent order, pages across a message and leaves hidden ones out', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const room = await direct(caller, friend);
      const first = await sendPhotos(caller, room.id, 1);
      const album = await sendPhotos(friend, room.id, 3);
      await send(caller, room.id, 'Nice');
      const hidden = await sendPhotos(friend, room.id, 1);
      await as(caller)
        .post(`/v1/chats/${room.id}/messages/${hidden.id}/hide`)
        .expect(204);
      const paths = (body: {
        items: { attachment: { file_path: string } }[];
      }) => body.items.map((item) => item.attachment.file_path);

      const { body: page } = await as(caller)
        .get(`/v1/chats/${room.id}/media`, { limit: 2 })
        .expect(200);
      expect(paths(page)).toEqual(album.paths.slice(0, 2));
      expect(page.items[0]).toEqual({
        message_id: album.id,
        sent_at: album.sent_at,
        sender: summary(friend, true),
        attachment: {
          id: expect.any(String),
          media_type: 'photo',
          file_path: album.paths[0],
          url: expect.stringContaining(
            `${SUPABASE_URL}/storage/v1/object/sign/chat-media/${album.paths[0]}?token=`,
          ),
          url_expires_at: expect.any(String),
          thumbnail_path: null,
          thumbnail_url: null,
          duration_seconds: null,
          width: null,
          height: null,
        },
      });
      const { body: rest } = await as(caller)
        .get(`/v1/chats/${room.id}/media`, {
          limit: 2,
          cursor: page.next_cursor,
        })
        .expect(200);
      expect(paths(rest)).toEqual([album.paths[2], first.paths[0]]);
      expect(rest.next_cursor).toBeNull();

      const { body: all } = await as(friend)
        .get(`/v1/chats/${room.id}/media`)
        .expect(200);
      expect(paths(all)).toEqual([
        ...hidden.paths,
        ...album.paths,
        ...first.paths,
      ]);

      for (const query of [{ limit: 61 }, { cursor: 'nope' }])
        await as(caller)
          .get(`/v1/chats/${room.id}/media`, query)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
    });
  });

  describe('pin and archive chats', () => {
    const patch = (caller: TestUser, roomId: string, body: object) =>
      as(caller).patch(`/v1/chats/${roomId}`, body);

    it('pins up to 3 chats on top of the active list, the latest pin first, and pages across them', async () => {
      const caller = await onboarded();
      const others = await Promise.all([0, 1, 2, 3, 4].map(() => onboarded()));
      const rooms: Room[] = [];
      for (const other of others) {
        await befriend(caller, other);
        rooms.push(await direct(caller, other));
      }
      const [r0, r1, r2, r3, r4] = rooms.map((r) => r.id);

      const { body: pinned } = await patch(caller, r1, {
        is_pinned: true,
      }).expect(200);
      expect(pinned).toMatchObject({
        id: r1,
        is_pinned: true,
        is_archived_for_me: false,
      });
      const pinnedAt = (await memberRow(r1, caller))!.pinned_at;
      await patch(caller, r3, { is_pinned: true }).expect(200);
      // Pinning again keeps the pin's time.
      await patch(caller, r1, { is_pinned: true }).expect(200);
      expect((await memberRow(r1, caller))!.pinned_at).toEqual(pinnedAt);
      await patch(caller, r0, { is_pinned: true }).expect(200);
      const expected = [r0, r3, r1, r4, r2];
      expect(await listIds(caller)).toEqual(expected);
      expect(
        (await list(caller)).items.map((r) => [r.id, r.is_pinned]),
      ).toEqual(expected.map((id, i) => [id, i < 3]));

      const seen: string[] = [];
      let cursor: string | null = null;
      do {
        const page: { items: Room[]; next_cursor: string | null } = await list(
          caller,
          cursor ? { limit: 2, cursor } : { limit: 2 },
        );
        seen.push(...page.items.map((r) => r.id));
        cursor = page.next_cursor;
      } while (cursor);
      expect(seen).toEqual(expected);

      await patch(caller, r2, { is_pinned: true })
        .expect(409)
        .expect(code('PIN_LIMIT'));
      await patch(caller, r3, { is_pinned: false }).expect(200);
      await patch(caller, r2, { is_pinned: true }).expect(200);
      expect(await listIds(caller)).toEqual([r2, r0, r1, r4, r3]);
    });

    it('archives for the caller only, out of the active list and the unread count, until unarchived or pinned', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const room = await direct(friend, caller);
      await send(friend, room.id, 'Hi');
      expect((await me(caller)).unread_chat_count).toBe(1);
      await patch(caller, room.id, { is_pinned: true }).expect(200);

      const { body: archived } = await patch(caller, room.id, {
        is_archived_for_me: true,
      }).expect(200);
      expect(archived).toMatchObject({
        is_pinned: false,
        is_archived_for_me: true,
        is_archived: false,
      });
      expect(await listIds(caller)).not.toContain(room.id);
      expect(await listIds(caller, 'archived')).toContain(room.id);
      expect((await me(caller)).unread_chat_count).toBe(0);
      expect(await listIds(friend)).toContain(room.id);

      // A new message leaves it archived.
      await send(friend, room.id, 'Still on?');
      expect(await listIds(caller, 'archived')).toContain(room.id);
      expect(await listIds(caller)).not.toContain(room.id);

      // Pinning unarchives.
      const { body: repinned } = await patch(caller, room.id, {
        is_pinned: true,
      }).expect(200);
      expect(repinned).toMatchObject({
        is_pinned: true,
        is_archived_for_me: false,
      });
      expect(await listIds(caller)).toEqual([room.id]);

      await patch(caller, room.id, { is_archived_for_me: true }).expect(200);
      await patch(caller, room.id, { is_archived_for_me: false })
        .expect(200)
        .expect(({ body }) =>
          expect(body).toMatchObject({
            is_pinned: false,
            is_archived_for_me: false,
          }),
        );
      expect(await listIds(caller)).toEqual([room.id]);
      expect(await listIds(caller, 'archived')).not.toContain(room.id);
      expect((await me(caller)).unread_chat_count).toBe(1);

      const res = await patch(caller, room.id, {
        is_pinned: true,
        is_archived_for_me: true,
      })
        .expect(400)
        .expect(code('VALIDATION_FAILED'));
      expect(res.body.issues).toEqual([
        expect.objectContaining({ path: ['is_archived_for_me'] }),
      ]);
    });

    it('refuses rooms outside the Messages list, and frees the pin of a session chat archived by its cancel', async () => {
      const caller = await onboarded();
      const kevin = await onboarded('Kevin');
      const request = await direct(kevin, caller);
      await send(kevin, request.id, 'Hi, is the session on?');
      const issues = async (roomId: string, body: object) =>
        (
          await patch(caller, roomId, body)
            .expect(400)
            .expect(code('VALIDATION_FAILED'))
        ).body.issues.map((i: { path: string[] }) => i.path);

      expect(await issues(request.id, { is_pinned: true })).toEqual([
        ['is_pinned'],
      ]);
      expect(
        await issues(request.id, {
          is_pinned: false,
          is_archived_for_me: false,
        }),
      ).toEqual([['is_pinned'], ['is_archived_for_me']]);
      // The sender's own pending request is in their Messages.
      await patch(kevin, request.id, { is_pinned: true }).expect(200);
      await patch(caller, request.id, { request_status: 'declined' }).expect(
        200,
      );
      expect(await issues(request.id, { is_archived_for_me: true })).toEqual([
        ['is_archived_for_me'],
      ]);

      const friend = await onboarded();
      await befriend(caller, friend);
      const silent = await direct(friend, caller);
      expect(await issues(silent.id, { is_pinned: true })).toEqual([
        ['is_pinned'],
      ]);

      const host = await onboarded('Lina');
      const session = await createSession(host);
      const sessionRoomId = await sessionRoom(session.id);
      await as(caller).post(`/v1/sessions/${session.id}/join`).expect(200);
      await patch(caller, sessionRoomId, { is_pinned: true }).expect(200);
      const others = await Promise.all([0, 1, 2].map(() => onboarded()));
      const rooms: string[] = [];
      for (const other of others) {
        await befriend(caller, other);
        rooms.push((await direct(caller, other)).id);
      }
      await patch(caller, rooms[0], { is_pinned: true }).expect(200);
      await patch(caller, rooms[1], { is_pinned: true }).expect(200);
      await patch(caller, rooms[2], { is_pinned: true })
        .expect(409)
        .expect(code('PIN_LIMIT'));

      await as(host)
        .post(`/v1/sessions/${session.id}/cancel`, { reason: 'Rain' })
        .expect(200);
      const { body: archived } = await as(caller)
        .get(`/v1/chats/${sessionRoomId}`)
        .expect(200);
      expect(archived).toMatchObject({ is_archived: true, is_pinned: false });
      expect(
        (await list(caller, { filter: 'archived' })).items.find(
          (r) => r.id === sessionRoomId,
        ),
      ).toMatchObject({ is_pinned: false });
      await patch(caller, rooms[2], { is_pinned: true }).expect(200);
      expect((await listIds(caller)).slice(0, 3)).toEqual([
        rooms[2],
        rooms[1],
        rooms[0],
      ]);
      expect(await issues(sessionRoomId, { is_pinned: true })).toEqual([
        ['is_pinned'],
      ]);
    });
  });

  describe('share a location', () => {
    const PLACE = {
      ...PIN,
      name: 'GOR Bintaro',
      address:
        'Jl. Bintaro Utama 3A, Pondok Karya, Pondok Aren, Tangerang Selatan',
    };

    const share = (
      caller: TestUser,
      roomId: string,
      fields: object,
      id = randomUUID(),
    ) => as(caller).post(`/v1/chats/${roomId}/messages`, { id, ...fields });

    const lastMessage = async (caller: TestUser, roomId: string) =>
      (await list(caller)).items.find((r) => r.id === roomId)!
        .last_message as Record<string, unknown>;

    const history = async (caller: TestUser, roomId: string) =>
      (await as(caller).get(`/v1/chats/${roomId}/messages`).expect(200)).body
        .items as Record<string, unknown>[];

    it('sends a point with an optional caption, name and address, in the history and the list', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const room = await direct(caller, friend);

      const { body: captioned } = await share(caller, room.id, {
        content: ' Meet here ',
        location: { ...PLACE, name: ' GOR Bintaro ' },
      }).expect(201);
      expect(captioned).toMatchObject({
        kind: 'text',
        content: 'Meet here',
        location: PLACE,
        attachments: [],
      });
      const { body: bare } = await share(caller, room.id, {
        location: { ...PIN, name: ' ', address: '' },
      }).expect(201);
      expect(bare).toMatchObject({
        content: null,
        location: { ...PIN, name: null, address: null },
      });
      expect(await lastMessage(friend, room.id)).toMatchObject({
        id: bare.id,
        content: null,
        location: bare.location,
        media_types: [],
      });

      const plain = await send(caller, room.id);
      expect(plain.location).toBeNull();
      expect((await lastMessage(friend, room.id)).location).toBeNull();
      expect((await history(friend, room.id)).map((m) => m.location)).toEqual([
        null,
        bare.location,
        PLACE,
      ]);
    });

    it('compares the location on a retry of the same id', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const room = await direct(caller, friend);
      const id = randomUUID();
      const { body: message } = await share(
        caller,
        room.id,
        { location: PLACE },
        id,
      ).expect(201);
      const { body: retry } = await share(
        caller,
        room.id,
        { location: PLACE },
        id,
      ).expect(200);
      expect(retry).toEqual(message);
      for (const fields of [
        { location: { ...PLACE, lat: PLACE.lat + 0.0001 } },
        { location: { ...PLACE, name: 'GOR Jaya' } },
        { location: { ...PIN, name: PLACE.name } },
        { content: 'Meet here' },
      ])
        await share(caller, room.id, fields, id)
          .expect(409)
          .expect(code('MESSAGE_ID_CONFLICT'));
    });

    it('is quoted, pinned and captioned like text, and unsending clears it', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      await befriend(caller, friend);
      const crew = await group(caller, [friend]);
      const { body: located } = await share(caller, crew.id, {
        content: 'Meet here',
        location: PLACE,
      }).expect(201);

      const { body: reply } = await share(friend, crew.id, {
        content: 'On my way',
        reply_to_id: located.id,
      }).expect(201);
      expect(reply.location).toBeNull();
      expect(reply.reply_to).toMatchObject({
        id: located.id,
        content: 'Meet here',
        location: PLACE,
        media_types: [],
      });
      await as(friend)
        .put(`/v1/chats/${crew.id}/pinned-message`, { message_id: located.id })
        .expect(204);
      expect(
        (await as(caller).get(`/v1/chats/${crew.id}`).expect(200)).body
          .pinned_message,
      ).toMatchObject({ id: located.id, location: PLACE });

      // Editing removes the caption; the location stays.
      const { body: edited } = await as(caller)
        .patch(`/v1/chats/${crew.id}/messages/${located.id}`, { content: ' ' })
        .expect(200);
      expect(edited).toMatchObject({ content: null, location: PLACE });
      expect(edited.edited_at).not.toBeNull();

      await as(caller)
        .delete(`/v1/chats/${crew.id}/messages/${located.id}`)
        .expect(204);
      await expect(
        db
          .selectFrom('messages')
          .select([
            'content',
            'location_lat',
            'location_lng',
            'location_name',
            'location_address',
          ])
          .where('id', '=', located.id)
          .executeTakeFirstOrThrow(),
      ).resolves.toEqual({
        content: null,
        location_lat: null,
        location_lng: null,
        location_name: null,
        location_address: null,
      });
      const items = await history(friend, crew.id);
      expect(items.find((m) => m.id === located.id)).toMatchObject({
        location: null,
        unsent_at: expect.any(String),
      });
      expect(items.find((m) => m.id === reply.id)!.reply_to).toMatchObject({
        location: null,
        unsent_at: expect.any(String),
      });

      const { body: last } = await share(caller, crew.id, {
        location: PLACE,
      }).expect(201);
      await as(caller)
        .delete(`/v1/chats/${crew.id}/messages/${last.id}`)
        .expect(204);
      expect(await lastMessage(friend, crew.id)).toMatchObject({
        id: last.id,
        content: null,
        location: null,
        unsent_at: expect.any(String),
      });
    });
  });

  describe('membership', () => {
    it('answers 404 on every room route for non-members', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      const outsider = await onboarded();
      await befriend(caller, friend);
      await befriend(outsider, friend);
      const room = await group(caller, [friend]);
      const message = await send(caller, room.id);
      for (const res of [
        as(outsider).get(`/v1/chats/${room.id}`),
        as(outsider).patch(`/v1/chats/${room.id}`, { is_muted: true }),
        as(outsider).post(`/v1/chats/${room.id}/members`, {
          user_ids: [friend.id],
        }),
        as(outsider).post(`/v1/chats/${room.id}/leave`),
        as(outsider).get(`/v1/chats/${room.id}/messages`),
        as(outsider).get(`/v1/chats/${room.id}/media`),
        as(outsider).post(`/v1/chats/${room.id}/messages`, {
          id: randomUUID(),
          content: 'x',
        }),
        as(outsider).delete(`/v1/chats/${room.id}/messages/${message.id}`),
        as(outsider).put(
          `/v1/chats/${room.id}/messages/${message.id}/reaction`,
          { emoji: '👍' },
        ),
        as(outsider).delete(
          `/v1/chats/${room.id}/messages/${message.id}/reaction`,
        ),
        as(outsider).post(`/v1/chats/${room.id}/messages/${message.id}/hide`),
        as(outsider).patch(`/v1/chats/${room.id}/messages/${message.id}`, {
          content: 'x',
        }),
        as(outsider).put(`/v1/chats/${room.id}/pinned-message`, {
          message_id: message.id,
        }),
        as(outsider).delete(`/v1/chats/${room.id}/pinned-message`),
        as(outsider).post(`/v1/chats/${room.id}/read`),
        as(caller).get(`/v1/chats/${randomUUID()}`),
      ])
        await res.expect(404).expect(code('NOT_FOUND'));
      await as(caller).get('/v1/chats/nope').expect(400);
      expect(await listIds(outsider)).not.toContain(room.id);
    });
  });
});
