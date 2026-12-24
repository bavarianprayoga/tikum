import { sql, type Transaction } from 'kysely';
import type { Database } from '../../src/database/executor.js';
import {
  actAs,
  createSession,
  createUser,
  db,
  rolledBack,
} from './database.js';

/** A direct room with two members and one message each; returns the room id. */
async function createRoom(
  trx: Transaction<Database>,
  memberIds: [string, string],
): Promise<string> {
  const { id } = await trx
    .insertInto('chat_rooms')
    .values({
      type: 'direct',
      created_by: memberIds[0],
      recipient_id: memberIds[1],
    })
    .returning('id')
    .executeTakeFirstOrThrow();
  await trx
    .insertInto('chat_members')
    .values(memberIds.map((user_id) => ({ chat_room_id: id, user_id })))
    .execute();
  await trx
    .insertInto('messages')
    .values(
      memberIds.map((sender_id) => ({
        chat_room_id: id,
        sender_id,
        content: 'Hi',
      })),
    )
    .execute();
  return id;
}

afterAll(() => db.destroy());

describe('messages RLS (Realtime path)', () => {
  it('a member reads the messages of their rooms only', () =>
    rolledBack(async (trx) => {
      const raka = await createUser(trx, 'raka');
      const bima = await createUser(trx, 'bima');
      const sari = await createUser(trx, 'sari');
      const rakaRoom = await createRoom(trx, [raka, bima]);
      await createRoom(trx, [bima, sari]);

      await actAs(trx, raka);
      const rows = await trx
        .selectFrom('messages')
        .select('chat_room_id')
        .execute();

      expect(rows).toEqual([
        { chat_room_id: rakaRoom },
        { chat_room_id: rakaRoom },
      ]);
    }));

  it('a member doesn’t read the messages hidden from them', () =>
    rolledBack(async (trx) => {
      const raka = await createUser(trx, 'raka');
      const bima = await createUser(trx, 'bima');
      const room = await createRoom(trx, [raka, bima]);
      const fromBima = await trx
        .selectFrom('messages')
        .select('id')
        .where('chat_room_id', '=', room)
        .where('sender_id', '=', bima)
        .executeTakeFirstOrThrow();
      await trx
        .insertInto('message_hides')
        .values({ message_id: fromBima.id, user_id: raka })
        .execute();

      await actAs(trx, raka);
      const rows = await trx
        .selectFrom('messages')
        .select('sender_id')
        .execute();

      expect(rows).toEqual([{ sender_id: raka }]);
    }));

  it('a non-member reads no messages', () =>
    rolledBack(async (trx) => {
      const raka = await createUser(trx, 'raka');
      const bima = await createUser(trx, 'bima');
      const sari = await createUser(trx, 'sari');
      await createRoom(trx, [raka, bima]);

      await actAs(trx, sari);
      const rows = await trx.selectFrom('messages').selectAll().execute();

      expect(rows).toEqual([]);
    }));

  it('a member reads the change signals of their rooms only', () =>
    rolledBack(async (trx) => {
      const raka = await createUser(trx, 'raka');
      const bima = await createUser(trx, 'bima');
      const sari = await createUser(trx, 'sari');
      const rakaRoom = await createRoom(trx, [raka, bima]);
      const otherRoom = await createRoom(trx, [bima, sari]);
      await trx
        .insertInto('chat_room_changes')
        .values([{ chat_room_id: rakaRoom }, { chat_room_id: otherRoom }])
        .execute();

      await actAs(trx, raka);
      const rows = await trx
        .selectFrom('chat_room_changes')
        .select('chat_room_id')
        .execute();

      expect(rows).toEqual([{ chat_room_id: rakaRoom }]);
    }));

  it('authenticated reads nothing from tables without a policy', () =>
    rolledBack(async (trx) => {
      const raka = await createUser(trx, 'raka');
      const bima = await createUser(trx, 'bima');
      const room = await createRoom(trx, [raka, bima]);
      const message = await trx
        .selectFrom('messages')
        .select('id')
        .where('chat_room_id', '=', room)
        .executeTakeFirstOrThrow();
      await trx
        .insertInto('message_reactions')
        .values({ message_id: message.id, user_id: bima, emoji: '👍' })
        .execute();
      await trx
        .insertInto('message_hides')
        .values({ message_id: message.id, user_id: raka })
        .execute();

      await actAs(trx, raka);

      expect(await trx.selectFrom('profiles').selectAll().execute()).toEqual(
        [],
      );
      expect(
        await trx.selectFrom('chat_members').selectAll().execute(),
      ).toEqual([]);
      expect(
        await trx.selectFrom('message_reactions').selectAll().execute(),
      ).toEqual([]);
      expect(
        await trx.selectFrom('message_hides').selectAll().execute(),
      ).toEqual([]);
    }));
});

describe('typing on chat:{room} (Realtime Authorization)', () => {
  /** Realtime sets the topic before it evaluates the policies on `realtime.messages`. */
  const onTopic = (trx: Transaction<Database>, topic: string) =>
    sql`select set_config('realtime.topic', ${topic}, true)`.execute(trx);

  const check = async (
    trx: Transaction<Database>,
    fn: 'can_read_chat_topic' | 'can_type_in_chat_topic',
    topic: string,
  ) =>
    (
      await sql<{
        allowed: boolean;
      }>`select private.${sql.raw(fn)}(${topic}) as allowed`.execute(trx)
    ).rows[0].allowed;

  it('members receive and send on their room’s topic; others and other topics get nothing', () =>
    rolledBack(async (trx) => {
      const raka = await createUser(trx, 'raka');
      const bima = await createUser(trx, 'bima');
      const sari = await createUser(trx, 'sari');
      const room = await createRoom(trx, [raka, bima]);
      const topic = `chat:${room}`;
      await trx
        .insertInto('chat_rooms')
        .values({ type: 'direct', created_by: sari, recipient_id: bima })
        .execute();

      await actAs(trx, sari);
      expect(await check(trx, 'can_read_chat_topic', topic)).toBe(false);
      expect(await check(trx, 'can_type_in_chat_topic', topic)).toBe(false);
      await actAs(trx, raka);
      for (const other of [
        `chat:${room.slice(0, 35)}`,
        'chat:not-a-uuid',
        `room:${room}`,
      ])
        expect(await check(trx, 'can_read_chat_topic', other)).toBe(false);

      // Through the policies, as Realtime checks a join and a first send.
      await onTopic(trx, topic);
      await trx
        .insertInto('realtime.messages' as never)
        .values({
          topic,
          extension: 'broadcast',
          event: 'typing',
          private: true,
        } as never)
        .execute();
      const { rows } = await sql<{
        event: string;
      }>`select event from realtime.messages where topic = ${topic}`.execute(
        trx,
      );
      expect(rows).toEqual([{ event: 'typing' }]);
    }));

  it('sending follows the send rules: no block either way in a direct room, a live request, not archived', () =>
    rolledBack(async (trx) => {
      const raka = await createUser(trx, 'raka');
      const bima = await createUser(trx, 'bima');
      const sari = await createUser(trx, 'sari');
      const direct = await createRoom(trx, [raka, bima]);
      const crew = await trx
        .insertInto('chat_rooms')
        .values({ type: 'group', name: 'Crew', created_by: raka })
        .returning('id')
        .executeTakeFirstOrThrow()
        .then((r) => r.id);
      await trx
        .insertInto('chat_members')
        .values(
          [raka, bima].map((user_id) => ({ chat_room_id: crew, user_id })),
        )
        .execute();
      const request = await trx
        .insertInto('chat_rooms')
        .values({
          type: 'direct',
          created_by: sari,
          recipient_id: raka,
          request_status: 'pending',
        })
        .returning('id')
        .executeTakeFirstOrThrow()
        .then((r) => r.id);
      await trx
        .insertInto('chat_members')
        .values(
          [sari, raka].map((user_id) => ({ chat_room_id: request, user_id })),
        )
        .execute();
      const types = async (user: string, room: string) => {
        await actAs(trx, user);
        const allowed = await check(
          trx,
          'can_type_in_chat_topic',
          `chat:${room}`,
        );
        await sql`reset role`.execute(trx);
        return allowed;
      };

      expect(await types(raka, direct)).toBe(true);
      // The recipient of a pending request doesn't, until they reply.
      expect(await types(sari, request)).toBe(true);
      expect(await types(raka, request)).toBe(false);
      await trx
        .updateTable('chat_rooms')
        .set({ request_status: 'declined' })
        .where('id', '=', request)
        .execute();
      expect(await types(sari, request)).toBe(false);

      // A block stops both in the direct room, not in the group.
      await trx
        .insertInto('blocks')
        .values({ blocker_id: bima, blocked_id: raka })
        .execute();
      expect(await types(raka, direct)).toBe(false);
      expect(await types(bima, direct)).toBe(false);
      expect(await types(raka, crew)).toBe(true);
      expect(await types(bima, crew)).toBe(true);

      const session = await createSession(trx, raka, 'open');
      const sessionChat = await trx
        .insertInto('chat_rooms')
        .values({ type: 'session', session_id: session, created_by: raka })
        .returning('id')
        .executeTakeFirstOrThrow()
        .then((r) => r.id);
      await trx
        .insertInto('chat_members')
        .values({ chat_room_id: sessionChat, user_id: raka })
        .execute();
      expect(await types(raka, sessionChat)).toBe(true);
      for (const closed of [
        { status: 'cancelled', cancel_reason: 'Rain' },
        { status: 'rescheduled', cancel_reason: null },
      ]) {
        await trx
          .updateTable('sessions')
          .set(closed)
          .where('id', '=', session)
          .execute();
        expect(await types(raka, sessionChat)).toBe(false);
      }

      // Through the policy, a refused send is an RLS violation.
      await actAs(trx, raka);
      await onTopic(trx, `chat:${direct}`);
      await expect(
        trx
          .insertInto('realtime.messages' as never)
          .values({
            topic: `chat:${direct}`,
            extension: 'broadcast',
            event: 'typing',
            private: true,
          } as never)
          .execute(),
      ).rejects.toThrow(/row-level security/);
    }));
});

// ProfileGuard refuses a suspended or deleted account on the API, but its
// token works until it expires: Realtime refuses it too (social.md §
// Reviewing reports).
describe('a suspended or deleted account on Realtime', () => {
  const allowed = async (
    trx: Transaction<Database>,
    fn: 'can_read_chat_topic' | 'can_type_in_chat_topic',
    topic: string,
  ) =>
    (
      await sql<{
        allowed: boolean;
      }>`select private.${sql.raw(fn)}(${topic}) as allowed`.execute(trx)
    ).rows[0].allowed;

  /** What `userId` gets in `room`: messages, change signals, join, typing. */
  const access = async (
    trx: Transaction<Database>,
    userId: string,
    room: string,
  ) => {
    await actAs(trx, userId);
    const result = {
      messages: (await trx.selectFrom('messages').select('id').execute())
        .length,
      changes: (
        await trx
          .selectFrom('chat_room_changes')
          .select('chat_room_id')
          .execute()
      ).length,
      joins: await allowed(trx, 'can_read_chat_topic', `chat:${room}`),
      types: await allowed(trx, 'can_type_in_chat_topic', `chat:${room}`),
    };
    await sql`reset role`.execute(trx);
    return result;
  };

  it('gets no messages, change signals, join or typing until it is over', () =>
    rolledBack(async (trx) => {
      const raka = await createUser(trx, 'raka');
      const bima = await createUser(trx, 'bima');
      const room = await createRoom(trx, [raka, bima]);
      await trx
        .insertInto('chat_room_changes')
        .values({ chat_room_id: room })
        .execute();
      const everything = { messages: 2, changes: 1, joins: true, types: true };
      const nothing = { messages: 0, changes: 0, joins: false, types: false };
      expect(await access(trx, raka, room)).toEqual(everything);

      await trx
        .updateTable('profiles')
        .set({ suspended_until: sql<Date>`now() + interval '7 days'` })
        .where('id', '=', raka)
        .execute();
      expect(await access(trx, raka, room)).toEqual(nothing);
      // The other member still has everything.
      expect(await access(trx, bima, room)).toEqual(everything);

      // A past suspension is over (nothing clears the column).
      await trx
        .updateTable('profiles')
        .set({ suspended_until: sql<Date>`now() - interval '1 minute'` })
        .where('id', '=', raka)
        .execute();
      expect(await access(trx, raka, room)).toEqual(everything);

      await trx
        .updateTable('profiles')
        .set({ deleted_at: sql<Date>`now()` })
        .where('id', '=', raka)
        .execute();
      expect(await access(trx, raka, room)).toEqual(nothing);
    }));
});
