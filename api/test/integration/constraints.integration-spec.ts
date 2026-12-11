import { sql, type InsertObject, type Transaction } from 'kysely';
import type { Database } from '../../src/database/executor.js';
import { createUser, db, rolledBack } from './database.js';

/** A district and one of its kelurahan in province 99, which doesn't exist, so they can't collide with seeded rows; returns the area id. */
async function createArea(trx: Transaction<Database>): Promise<number> {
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
    .execute();
  const { id } = await trx
    .insertInto('areas')
    .values({
      code: '99.90.01.1001',
      district_code: '99.90.01',
      name: 'Kelurahan Uji',
      district: 'Kecamatan Uji',
      city: 'Kota Uji',
      center,
    })
    .returning('id')
    .executeTakeFirstOrThrow();
  return id;
}

/** Every column a published session needs. */
async function openSession(
  trx: Transaction<Database>,
): Promise<InsertObject<Database, 'sessions'>> {
  const host_id = await createUser(trx, 'raka');
  return {
    host_id,
    status: 'open',
    name: 'Padel for Beginners',
    category_id: 1,
    area_id: await createArea(trx),
    start_time: '2026-12-06T09:00:00Z',
    end_time: '2026-12-06T11:00:00Z',
    confirmation_deadline: '2026-12-05T09:00:00Z',
    place_name: 'Padel Point',
    address: 'Jl. Pondok Karya 1',
    location: sql<string>`extensions.st_point(106.72, -6.27, 4326)::extensions.geography`,
    fee_type: 'free',
    min_participants: 2,
    max_participants: 4,
    privacy: 'open',
  };
}

describe('schema constraints', () => {
  afterAll(() => db.destroy());

  describe('sessions completeness', () => {
    it('accepts a draft with only a host', () =>
      rolledBack(async (trx) => {
        const host_id = await createUser(trx, 'raka');
        await trx
          .insertInto('sessions')
          .values({ host_id, status: 'draft' })
          .execute();
      }));

    it('accepts a complete open session', () =>
      rolledBack(async (trx) => {
        await trx
          .insertInto('sessions')
          .values(await openSession(trx))
          .execute();
      }));

    it('rejects an open session without an address', () =>
      rolledBack(async (trx) => {
        const session = { ...(await openSession(trx)), address: null };
        await expect(
          trx.insertInto('sessions').values(session).execute(),
        ).rejects.toMatchObject({ constraint: 'sessions_complete_check' });
      }));
  });

  it('rejects a second friendship for the same pair in the other direction', () =>
    rolledBack(async (trx) => {
      const raka = await createUser(trx, 'raka');
      const bima = await createUser(trx, 'bima');
      await trx
        .insertInto('friendships')
        .values({ requester_id: raka, addressee_id: bima, status: 'pending' })
        .execute();

      await expect(
        trx
          .insertInto('friendships')
          .values({ requester_id: bima, addressee_id: raka, status: 'pending' })
          .execute(),
      ).rejects.toMatchObject({ constraint: 'friendships_pair_key' });
    }));

  it('allows one pending invitation per session and user, beside declined ones', () =>
    rolledBack(async (trx) => {
      const { id: session_id } = await trx
        .insertInto('sessions')
        .values(await openSession(trx))
        .returning('id')
        .executeTakeFirstOrThrow();
      const user_id = await createUser(trx, 'bima');
      const invitation = { session_id, user_id, source: 'friend' } as const;
      await trx
        .insertInto('invitations')
        .values([
          { ...invitation, status: 'declined' },
          { ...invitation, status: 'pending' },
        ])
        .execute();

      await expect(
        trx
          .insertInto('invitations')
          .values({ ...invitation, status: 'pending' })
          .execute(),
      ).rejects.toMatchObject({
        constraint: 'invitations_session_id_user_id_pending_key',
      });
    }));

  describe('usernames', () => {
    it('rejects the anonymised name on a live profile', () =>
      rolledBack(async (trx) => {
        await expect(createUser(trx, 'deleted-0c7f1a2b')).rejects.toMatchObject(
          { constraint: 'profiles_username_check' },
        );
      }));

    it('accepts the anonymised name once deleted_at is set', () =>
      rolledBack(async (trx) => {
        const id = await createUser(trx, 'alvin');
        await trx
          .updateTable('profiles')
          .set({ username: 'deleted-0c7f1a2b', deleted_at: new Date() })
          .where('id', '=', id)
          .execute();
      }));
  });

  describe('chat room names', () => {
    it.each([
      { type: 'group', name: null },
      { type: 'direct', name: 'Sunmori crew' },
    ] as const)('rejects a $type room named $name', ({ type, name }) =>
      rolledBack(async (trx) => {
        const created_by = await createUser(trx, 'raka');
        await expect(
          trx
            .insertInto('chat_rooms')
            .values({ type, name, created_by })
            .execute(),
        ).rejects.toMatchObject({ constraint: 'chat_rooms_group_name_check' });
      }),
    );

    it('rejects a group name over 50 characters', () =>
      rolledBack(async (trx) => {
        const created_by = await createUser(trx, 'raka');
        await expect(
          trx
            .insertInto('chat_rooms')
            .values({ type: 'group', name: 'x'.repeat(51), created_by })
            .execute(),
        ).rejects.toMatchObject({ constraint: 'chat_rooms_name_check' });
      }));
  });

  it('rejects a chat member row both pinned and archived', () =>
    rolledBack(async (trx) => {
      const user_id = await createUser(trx, 'raka');
      const { id } = await trx
        .insertInto('chat_rooms')
        .values({ type: 'group', name: 'Sunmori crew', created_by: user_id })
        .returning('id')
        .executeTakeFirstOrThrow();
      await expect(
        trx
          .insertInto('chat_members')
          .values({
            chat_room_id: id,
            user_id,
            pinned_at: sql`now()`,
            archived_at: sql`now()`,
          })
          .execute(),
      ).rejects.toMatchObject({
        constraint: 'chat_members_pinned_or_archived_check',
      });
    }));

  describe('system messages', () => {
    /** A group room by Bima with Sari as the second person; returns the ids. */
    async function groupRoom(trx: Transaction<Database>) {
      const bima = await createUser(trx, 'bima');
      const sari = await createUser(trx, 'sari');
      const { id } = await trx
        .insertInto('chat_rooms')
        .values({ type: 'group', name: 'Sunmori crew', created_by: bima })
        .returning('id')
        .executeTakeFirstOrThrow();
      return { chat_room_id: id, sender_id: bima, sari };
    }

    it('accepts "Bima added Sari to the group"', () =>
      rolledBack(async (trx) => {
        const { sari, ...message } = await groupRoom(trx);
        await trx
          .insertInto('messages')
          .values({
            ...message,
            kind: 'system',
            event: 'member_added',
            subject_id: sari,
          })
          .execute();
      }));

    it.each([
      {
        case: 'a system message without an event',
        message: { kind: 'system' },
        constraint: 'messages_system_event_check',
      },
      {
        case: 'a text message with an event',
        message: { event: 'joined_session', content: 'Hi' },
        constraint: 'messages_system_event_check',
      },
      {
        case: 'a system message with content',
        message: {
          kind: 'system',
          event: 'joined_session',
          content: 'Bima joined the session',
        },
        constraint: 'messages_system_content_check',
      },
      {
        case: 'member_added without the added person',
        message: { kind: 'system', event: 'member_added' },
        constraint: 'messages_subject_check',
      },
      {
        case: 'another event with a second person',
        message: { kind: 'system', event: 'joined_session', subject: true },
        constraint: 'messages_subject_check',
      },
    ] as const)('rejects $case', ({ message, constraint }) =>
      rolledBack(async (trx) => {
        const { sari, ...room } = await groupRoom(trx);
        const { subject, ...columns } = { subject: false, ...message };
        await expect(
          trx
            .insertInto('messages')
            .values({
              ...room,
              ...columns,
              subject_id: subject ? sari : null,
            })
            .execute(),
        ).rejects.toMatchObject({ constraint });
      }),
    );

    // With now(), a message committed after another could sort before it
    // (chats.md § GET /chats/{id}/messages).
    it('dates a message at its insert, not at its transaction start', () =>
      rolledBack(async (trx) => {
        const { sari: _, ...room } = await groupRoom(trx);
        const { after_start } = await trx
          .insertInto('messages')
          .values({ ...room, content: 'Hi' })
          .returning(sql<boolean>`sent_at > now()`.as('after_start'))
          .executeTakeFirstOrThrow();
        expect(after_start).toBe(true);
      }));
  });

  describe('message locations', () => {
    const PLACE = {
      location_lat: -6.2722,
      location_lng: 106.7183,
      location_name: 'GOR Bintaro',
      location_address: 'Jl. Bintaro Utama 3A',
    };

    /** A group room by Bima; returns the columns of a message from him there. */
    async function groupRoom(trx: Transaction<Database>) {
      const bima = await createUser(trx, 'bima');
      const { id } = await trx
        .insertInto('chat_rooms')
        .values({ type: 'group', name: 'Sunmori crew', created_by: bima })
        .returning('id')
        .executeTakeFirstOrThrow();
      return { chat_room_id: id, sender_id: bima };
    }

    it('accepts a point with a name and address, and a bare point', () =>
      rolledBack(async (trx) => {
        const room = await groupRoom(trx);
        await trx
          .insertInto('messages')
          .values([
            { ...room, ...PLACE },
            {
              ...room,
              location_lat: 90,
              location_lng: -180,
              location_name: 'x'.repeat(100),
              location_address: 'x'.repeat(200),
            },
            { ...room, location_lat: -90, location_lng: 180 },
          ])
          .execute();
      }));

    it.each([
      {
        case: 'a latitude without a longitude',
        message: { location_lat: -6.27 },
        constraint: 'messages_location_pair_check',
      },
      {
        case: 'a longitude without a latitude',
        message: { location_lng: 106.72 },
        constraint: 'messages_location_pair_check',
      },
      {
        case: 'a name without a point',
        message: { location_name: 'GOR Bintaro' },
        constraint: 'messages_location_details_check',
      },
      {
        case: 'an address without a point',
        message: { location_address: 'Jl. Bintaro Utama 3A' },
        constraint: 'messages_location_details_check',
      },
      {
        case: 'a latitude past 90',
        message: { ...PLACE, location_lat: 90.01 },
        constraint: 'messages_location_lat_check',
      },
      {
        case: 'a longitude past -180',
        message: { ...PLACE, location_lng: -180.01 },
        constraint: 'messages_location_lng_check',
      },
      {
        case: 'a name over 100 characters',
        message: { ...PLACE, location_name: 'x'.repeat(101) },
        constraint: 'messages_location_name_check',
      },
      {
        case: 'an address over 200 characters',
        message: { ...PLACE, location_address: 'x'.repeat(201) },
        constraint: 'messages_location_address_check',
      },
      {
        case: 'a location on a system message',
        message: { ...PLACE, kind: 'system', event: 'group_created' },
        constraint: 'messages_location_text_check',
      },
      {
        case: 'a location on an unsent message',
        message: { ...PLACE, unsent_at: sql<Date>`now()` },
        constraint: 'messages_location_unsent_check',
      },
    ])('rejects $case', ({ message, constraint }) =>
      rolledBack(async (trx) => {
        await expect(
          trx
            .insertInto('messages')
            .values({ ...(await groupRoom(trx)), ...message })
            .execute(),
        ).rejects.toMatchObject({ constraint });
      }),
    );
  });
});
