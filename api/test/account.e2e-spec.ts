import { decodeJwt, decodeProtectedHeader } from 'jose';
import { sql, type Transaction } from 'kysely';
import { randomBytes, randomUUID } from 'node:crypto';
import request from 'supertest';
import type { Database } from '../src/database/executor.js';
import { AuthAdmin } from '../src/users/domain/auth-admin.js';
import {
  app,
  as,
  befriend,
  code,
  createSession,
  createAuthUser,
  db,
  invite,
  onboarded,
  signIn,
  signUp,
  startApp,
  stopApp,
  storage,
  SUPABASE_URL,
  type TestUser,
  untilBlockedBy,
  upload,
} from './harness.js';

// Far from `PIN`, or a session another file publishes there is recommended to
// this file's users. An imported district, since adding one here would change
// the list reference.e2e-spec.ts reads twice.
const DISTRICT = {
  code: '36.03.07',
  name: 'Kronjo',
  city_label: 'Tangerang Regency',
};
describe('Account (e2e)', () => {
  /**
   * Holds the user's profile row lock in a transaction on another
   * connection, starts `send`, waits until it's blocked on that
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
        .forUpdate()
        .execute();
      response = send().then((r) => r);
      await untilBlockedBy(trx);
      await change(trx);
    });
    return response;
  }

  const uploadAvatar = (caller: TestUser) =>
    upload(caller, { purpose: 'avatar', content_type: 'image/png' });

  beforeAll(() => startApp());
  afterAll(stopApp);

  describe('authentication and profile guard', () => {
    it('answers 401 UNAUTHENTICATED without a token', () =>
      request(app.getHttpServer())
        .get('/v1/me/notification-settings')
        .expect(401)
        .expect(code('UNAUTHENTICATED')));

    it('answers 404 PROFILE_NOT_FOUND from GET /me and 403 PROFILE_REQUIRED elsewhere before onboarding', async () => {
      const caller = await signUp();
      await as(caller)
        .get('/v1/me')
        .expect(404)
        .expect(code('PROFILE_NOT_FOUND'));
      await as(caller)
        .patch('/v1/me', { name: 'X' })
        .expect(403)
        .expect(code('PROFILE_REQUIRED'));
    });

    // The tests' users never go through Auth (harness.ts), so this one does.
    it("accepts Auth's own token, and signUp's user and token are like Auth's", async () => {
      const real = await createAuthUser();
      real.token = await signIn(real);
      const made = await signUp();
      await as(real).get('/v1/categories').expect(200);

      expect(decodeProtectedHeader(made.token)).toEqual(
        decodeProtectedHeader(real.token),
      );
      const theirs = decodeJwt(real.token);
      const ours = decodeJwt(made.token);
      expect(ours).toEqual({
        ...theirs,
        sub: made.id,
        email: made.email,
        iat: expect.any(Number),
        exp: ours.iat! + theirs.exp! - theirs.iat!,
        session_id: expect.any(String),
        amr: [{ method: 'otp', timestamp: expect.any(Number) }],
      });

      // Every column but ids and times; `signIn` only changes times.
      const rows = async ({ id, email }: TestUser) => {
        const { rows } = await sql<{ rows: string }>`
          select jsonb_build_array(to_jsonb(u), to_jsonb(i))::text as rows
          from auth.users u join auth.identities i on i.user_id = u.id
          where u.id = ${id}
        `.execute(db);
        return JSON.parse(
          rows[0].rows.replaceAll(id, 'id').replaceAll(email, 'email'),
          (key, value: unknown) => (key.endsWith('_at') ? undefined : value),
        ) as [object, { id?: string }];
      };
      const [realUser, { id: _, ...realIdentity }] = await rows(real);
      const [madeUser, { id: __, ...madeIdentity }] = await rows(made);
      expect(madeUser).toEqual(realUser);
      expect(madeIdentity).toEqual(realIdentity);
    });

    it('serves GET /categories without a profile', async () => {
      const caller = await signUp();
      const { body, headers } = await as(caller)
        .get('/v1/categories')
        .expect(200);
      expect(body.items).toHaveLength(7);
      expect(body.items[0]).toEqual({ id: 1, name: 'Sports', slug: 'sports' });
      expect(headers['cache-control']).toBe('private, max-age=86400');
    });
  });

  describe('POST /me', () => {
    it('creates the profile with the defaults and answers 409 PROFILE_EXISTS on a repeat', async () => {
      const caller = await signUp();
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
        .expect(code('PROFILE_EXISTS'));
    });

    it('answers 409 USERNAME_TAKEN for a username in use in another case', async () => {
      const first = await signUp();
      const username = `taken${first.id.slice(0, 6)}`;
      await as(first).post('/v1/me', { username, name: 'First' }).expect(201);

      const second = await signUp();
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
      const caller = await signUp();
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
      const caller = await signUp();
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
          .expect(code('INVALID_FILE_PATH'));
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
    it('lists the 5 defaults and updates one type', async () => {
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

      const hosted = (await createSession(caller)).id;
      await as(guest).post(`/v1/sessions/${hosted}/join`).expect(200);
      const joined = (await createSession(otherHost)).id;
      await as(caller).post(`/v1/sessions/${joined}/join`).expect(200);
      const requested = (await createSession(otherHost, { privacy: 'request' }))
        .id;
      await as(caller).post(`/v1/sessions/${requested}/join`).expect(200);
      const invitedTo = (await createSession(otherHost)).id;
      await invite(invitedTo, caller);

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
          content: 'Deleted user left.',
        },
        {
          user_id: guest.id,
          type: 'session_cancelled',
          content: 'The session was cancelled.',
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
        .expect(code('UNAUTHENTICATED'));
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
      const session = (await createSession(other, { privacy: 'request' })).id;
      await as(caller).post(`/v1/sessions/${session}/join`).expect(200);
      await as(third).post(`/v1/sessions/${session}/join`).expect(200);
      await as(caller).patch('/v1/me', { name: 'Raka left' }).expect(200);
      await as(caller).post('/v1/friends', { user_id: other.id }).expect(201);
      // Written before every invitation read the same.
      await db
        .insertInto('notifications')
        .values({
          user_id: other.id,
          actor_id: caller.id,
          type: 'invitation',
          content: 'Raka rescheduled Morning Run to Sat 9 Jan at 12:00.',
        })
        .execute();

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
        'Deleted user rescheduled Morning Run to Sat 9 Jan at 12:00.',
        'Test asked to join.',
        'Deleted user asked to join.',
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
      const next = await signUp(caller.email);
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
    ])(
      'answers 401 to a %s that passed ProfileGuard before a deletion committed',
      async (_route, send) => {
        const caller = await onboarded();
        // ProfileGuard doesn't wait for the row lock when last_seen_at is fresh.
        await db
          .updateTable('profiles')
          .set({ last_seen_at: new Date() })
          .where('id', '=', caller.id)
          .execute();
        const { status, body } = await behindProfileLock(
          caller.id,
          () => send(caller),
          (trx) =>
            trx
              .updateTable('profiles')
              .set({ name: 'Deleted user', deleted_at: new Date() })
              .where('id', '=', caller.id)
              .execute(),
        );
        expect(status).toBe(401);
        expect(body.code).toBe('UNAUTHENTICATED');
        const profile = await db
          .selectFrom('profiles')
          .select('name')
          .where('id', '=', caller.id)
          .executeTakeFirstOrThrow();
        expect(profile.name).toBe('Deleted user');
      },
    );
  });

  describe('requests to a user whose DELETE /me commits while they wait', () => {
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
          const id = (await createSession(caller)).id;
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
      const { id, email } = await createAuthUser(undefined, confirmed);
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
        .expect('X-RateLimit-Limit', '30')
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
        .expect(code('VALIDATION_FAILED'));
    });
  });
});
