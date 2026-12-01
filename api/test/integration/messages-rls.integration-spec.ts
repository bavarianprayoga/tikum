import type { Transaction } from 'kysely';
import type { Database } from '../../src/database/executor.js';
import { actAs, createUser, db, rolledBack } from './database.js';

/** A direct room with two members and one message each; returns the room id. */
async function createRoom(
  trx: Transaction<Database>,
  memberIds: [string, string],
): Promise<string> {
  const { id } = await trx
    .insertInto('chat_rooms')
    .values({ type: 'direct', created_by: memberIds[0] })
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

describe('messages RLS (Realtime path)', () => {
  afterAll(() => db.destroy());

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

  it('authenticated reads nothing from tables without a policy', () =>
    rolledBack(async (trx) => {
      const raka = await createUser(trx, 'raka');
      const bima = await createUser(trx, 'bima');
      await createRoom(trx, [raka, bima]);

      await actAs(trx, raka);

      expect(await trx.selectFrom('profiles').selectAll().execute()).toEqual(
        [],
      );
      expect(
        await trx.selectFrom('chat_members').selectAll().execute(),
      ).toEqual([]);
    }));
});
