import type { Transaction } from 'kysely';
import type { Database } from '../../src/database/executor.js';
import { MeQuery } from '../../src/users/data/me.query.js';
import { createSession, createUser, db, rolledBack } from './database.js';

/** A chat room with its members; returns its id. */
async function createRoom(
  trx: Transaction<Database>,
  room: {
    type: 'direct' | 'group' | 'session';
    created_by: string;
    members: { user_id: string; last_read_at?: string }[];
    request_status?: 'pending' | 'accepted' | 'declined';
    session_id?: string;
  },
): Promise<string> {
  const { id } = await trx
    .insertInto('chat_rooms')
    .values({
      type: room.type,
      name: room.type === 'group' ? 'Padel crew' : null,
      created_by: room.created_by,
      recipient_id:
        room.type === 'direct'
          ? room.members.find((m) => m.user_id !== room.created_by)!.user_id
          : null,
      request_status: room.request_status ?? null,
      session_id: room.session_id ?? null,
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
        type: 'session',
        created_by: raka,
        session_id: await createSession(trx, raka, 'cancelled'),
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
});
