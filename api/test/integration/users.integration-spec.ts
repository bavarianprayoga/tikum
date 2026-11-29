import { sql, type Transaction } from 'kysely';
import type { Database } from '../../src/database/executor.js';
import { DeviceTokenRepository } from '../../src/users/data/device-token.repository.js';
import { MeQuery } from '../../src/users/data/me.query.js';
import { NotificationSettingRepository } from '../../src/users/data/notification-setting.repository.js';
import { DEFAULT_NOTIFICATION_SETTINGS } from '../../src/users/domain/notification-setting.js';
import { createUser, db, rolledBack } from './database.js';

/** A complete session in a district and area of province 99, which doesn't exist, so they can't collide with seeded rows; returns its id. */
async function createSession(
  trx: Transaction<Database>,
  host_id: string,
  status: 'open' | 'finished',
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
      center,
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

/** A chat room with its members; returns its id. */
async function createRoom(
  trx: Transaction<Database>,
  room: {
    type: 'direct' | 'group';
    created_by: string;
    members: { user_id: string; last_read_at?: string }[];
    request_status?: 'pending' | 'accepted' | 'declined';
    is_archived?: boolean;
  },
): Promise<string> {
  const { id } = await trx
    .insertInto('chat_rooms')
    .values({
      type: room.type,
      name: room.type === 'group' ? 'Padel crew' : null,
      created_by: room.created_by,
      request_status: room.request_status ?? null,
      is_archived: room.is_archived ?? false,
    })
    .returning('id')
    .executeTakeFirstOrThrow();
  await trx
    .insertInto('chat_members')
    .values(room.members.map((m) => ({ chat_room_id: id, ...m })))
    .execute();
  return id;
}

async function send(
  trx: Transaction<Database>,
  chat_room_id: string,
  sender_id: string,
  sent_at: string,
  kind: 'text' | 'system' = 'text',
): Promise<void> {
  await trx
    .insertInto('messages')
    .values({
      chat_room_id,
      sender_id,
      sent_at,
      kind,
      content: kind === 'text' ? 'Hi' : null,
      event: kind === 'system' ? 'group_created' : null,
    })
    .execute();
}

describe('users repositories', () => {
  afterAll(() => db.destroy());

  it('MeQuery computes the record and badge counts from the existing rows', () =>
    rolledBack(async (trx) => {
      const me = await createUser(trx, 'alvin');
      const [raka, bima, tika, dimas, eko] = await Promise.all(
        ['raka', 'bima', 'tika', 'dimas', 'eko'].map((u) => createUser(trx, u)),
      );

      // Hosted: one finished session counts, an open one doesn't.
      const ownFinished = await createSession(trx, me, 'finished');
      await createSession(trx, me, 'open');

      // Attendance in other people's sessions: attended, absent, not recorded.
      // Attendance in the caller's own session is excluded.
      const attendance = [true, false, null];
      for (const attended of attendance) {
        const session_id = await createSession(trx, raka, 'finished');
        await trx
          .insertInto('participations')
          .values({
            session_id,
            user_id: me,
            status: 'joined',
            joined_at: '2026-11-18T09:00:00Z',
            attended,
          })
          .execute();
      }
      await trx
        .insertInto('participations')
        .values({
          session_id: ownFinished,
          user_id: me,
          status: 'joined',
          joined_at: '2026-11-18T09:00:00Z',
          attended: true,
        })
        .execute();

      // Friends: accepted in either direction; pending doesn't count.
      await trx
        .insertInto('friendships')
        .values([
          { requester_id: me, addressee_id: raka, status: 'accepted' },
          { requester_id: bima, addressee_id: me, status: 'accepted' },
          { requester_id: tika, addressee_id: me, status: 'pending' },
        ])
        .execute();

      // Notifications: the caller's unread ones only.
      const notification = { type: 'terms_updated', content: 'Terms updated' };
      await trx
        .insertInto('notifications')
        .values([
          { ...notification, user_id: me },
          { ...notification, user_id: me },
          { ...notification, user_id: me, is_read: true },
          { ...notification, user_id: raka },
        ])
        .execute();

      const lastRead = '2026-11-14T10:00:00Z';
      const before = '2026-11-14T09:00:00Z';
      const after = '2026-11-14T11:00:00Z';

      // Unread: a text message from someone else after last_read_at.
      const direct = await createRoom(trx, {
        type: 'direct',
        created_by: me,
        members: [{ user_id: me, last_read_at: lastRead }, { user_id: raka }],
      });
      await send(trx, direct, raka, after);
      // Own outgoing request: listed under Messages, so its reply counts.
      const outgoing = await createRoom(trx, {
        type: 'direct',
        created_by: me,
        request_status: 'pending',
        members: [{ user_id: me }, { user_id: tika }],
      });
      await send(trx, outgoing, tika, after);
      // Not unread: read already, own messages only, system messages only.
      const read = await createRoom(trx, {
        type: 'group',
        created_by: raka,
        members: [{ user_id: me, last_read_at: lastRead }, { user_id: raka }],
      });
      await send(trx, read, raka, before);
      await send(trx, read, me, after);
      const system = await createRoom(trx, {
        type: 'group',
        created_by: raka,
        members: [{ user_id: me }, { user_id: raka }],
      });
      await send(trx, system, raka, after, 'system');
      // Not in the Messages tab: archived, declined, incoming request.
      const archived = await createRoom(trx, {
        type: 'group',
        created_by: raka,
        is_archived: true,
        members: [{ user_id: me }, { user_id: raka }],
      });
      await send(trx, archived, raka, after);
      const declined = await createRoom(trx, {
        type: 'direct',
        created_by: dimas,
        request_status: 'declined',
        members: [{ user_id: me }, { user_id: dimas }],
      });
      await send(trx, declined, dimas, after);
      const incoming = await createRoom(trx, {
        type: 'direct',
        created_by: bima,
        request_status: 'pending',
        members: [{ user_id: me }, { user_id: bima }],
      });
      await send(trx, incoming, bima, after);
      // An incoming request without a message isn't listed yet.
      await createRoom(trx, {
        type: 'direct',
        created_by: eko,
        request_status: 'pending',
        members: [{ user_id: me }, { user_id: eko }],
      });

      await expect(new MeQuery().find(trx, me)).resolves.toMatchObject({
        hosted_count: 1,
        attended_count: 1,
        attendance_recorded_count: 2,
        friends_count: 2,
        unread_notification_count: 2,
        unread_chat_count: 2,
        message_request_count: 1,
      });
    }));

  it('DeviceTokenRepository moves a token to the user who registers it last', () =>
    rolledBack(async (trx) => {
      const repository = new DeviceTokenRepository();
      const alvin = await createUser(trx, 'alvin');
      const raka = await createUser(trx, 'raka');

      await repository.upsert(trx, alvin, 'fcm-token-1');
      await repository.upsert(trx, raka, 'fcm-token-1');
      // Only the holder can remove it.
      await repository.delete(trx, alvin, 'fcm-token-1');

      await expect(
        trx
          .selectFrom('device_tokens')
          .select('user_id')
          .where('token', '=', 'fcm-token-1')
          .execute(),
      ).resolves.toEqual([{ user_id: raka }]);
    }));

  it('NotificationSettingRepository updates the listed pairs and keeps the rest', () =>
    rolledBack(async (trx) => {
      const repository = new NotificationSettingRepository();
      const alvin = await createUser(trx, 'alvin');
      await repository.upsert(trx, alvin, DEFAULT_NOTIFICATION_SETTINGS);

      await repository.upsert(trx, alvin, [
        { channel: 'email', type: 'reminders', isEnabled: true },
        { channel: 'push', type: 'messages', isEnabled: false },
      ]);

      await expect(repository.list(trx, alvin)).resolves.toEqual(
        DEFAULT_NOTIFICATION_SETTINGS.map((s) =>
          s.channel === 'email' && s.type === 'reminders'
            ? { ...s, isEnabled: true }
            : s.channel === 'push' && s.type === 'messages'
              ? { ...s, isEnabled: false }
              : s,
        ),
      );
    }));
});
