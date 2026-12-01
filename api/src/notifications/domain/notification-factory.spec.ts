import {
  NotificationFactory,
  type Notice,
  type NoticeSession,
  type Recipient,
} from './notification-factory.js';

const HOST = '6f1c2b6e-1d7e-4a1c-9a43-1f3f6f1b2a10';
const SESSION: NoticeSession = {
  id: '5d0b7a6e-62a9-4b0e-9a0f-0c2b8f1e9d11',
  hostId: HOST,
  name: 'Badminton Doubles',
  // 00:30 on Monday 16 Nov in Asia/Jakarta, still Sunday in UTC.
  startTime: new Date('2026-11-15T17:30:00.000Z'),
  confirmationDeadline: new Date('2026-11-15T12:00:00.000Z'),
  placeName: 'GOR Bintaro',
  minParticipants: 5,
  filled: 3,
};
const EN: Recipient = {
  id: '0a3e6c2d-7b1f-4f0e-8d5c-2b9a4e7f1c33',
  language: 'en',
};
const ID: Recipient = {
  id: '1b4f7d3e-8c2a-4a1f-9e6d-3c0b5f8a2d44',
  language: 'id',
};

const factory = new NotificationFactory();
const contents = (
  notice: Notice,
  recipients: readonly Recipient[] = [EN, ID],
  actorName: string | null = null,
) => factory.build(notice, recipients, actorName).map((row) => row.content);

describe('NotificationFactory', () => {
  it('writes one row per recipient in their language, naming the actor', () => {
    const notice: Notice = {
      type: 'participant_joined',
      session: SESSION,
      actorId: EN.id,
    };
    expect(factory.build(notice, [EN, ID], 'Kevin')).toEqual([
      {
        user_id: EN.id,
        session_id: SESSION.id,
        actor_id: EN.id,
        type: 'participant_joined',
        content: 'Kevin joined Badminton Doubles.',
      },
      {
        user_id: ID.id,
        session_id: SESSION.id,
        actor_id: EN.id,
        type: 'participant_joined',
        content: 'Kevin bergabung ke Badminton Doubles.',
      },
    ]);
  });

  it('writes dates in Asia/Jakarta', () => {
    expect(
      contents({
        type: 'session_updated',
        change: 'confirmed',
        session: SESSION,
        actorId: null,
      }),
    ).toEqual([
      'Badminton Doubles is confirmed for Mon 16 Nov at 00:30.',
      'Badminton Doubles sudah dikonfirmasi untuk Sen, 16 Nov pukul 00.30.',
    ]);
  });

  it('tells the host the count and participants how long they can leave, 3 hours before the deadline', () => {
    const notice: Notice = {
      type: 'session_reminder',
      kind: 'deadline_3h',
      session: SESSION,
      actorId: null,
    };
    expect(contents(notice, [{ id: HOST, language: 'en' }, EN])).toEqual([
      'Badminton Doubles has 3 of 5 minimum participants. The deadline is Sun 15 Nov at 19:00.',
      'You can leave Badminton Doubles until Sun 15 Nov at 19:00.',
    ]);
  });

  it('shortens rupiah, rounding up to one decimal', () => {
    const fee = (amount: number) =>
      contents({
        type: 'price_changed',
        fee: amount,
        session: SESSION,
        actorId: null,
      }).map((content) =>
        content.replace(/^Badminton Doubles (now costs|sekarang) /, ''),
      );
    expect(fee(500)).toEqual(['Rp500 per person.', 'Rp500 per orang.']);
    expect(fee(62500)).toEqual(['Rp62.5k per person.', 'Rp62,5 rb per orang.']);
    expect(fee(62401)).toEqual(['Rp62.5k per person.', 'Rp62,5 rb per orang.']);
    expect(fee(999900)).toEqual([
      'Rp999.9k per person.',
      'Rp999,9 rb per orang.',
    ]);
    expect(fee(999901)).toEqual(['Rp1M per person.', 'Rp1 jt per orang.']);
    expect(fee(1250000)).toEqual(['Rp1.3M per person.', 'Rp1,3 jt per orang.']);
  });

  it('invites friends, and old participants with "rescheduled" only when the start moved', () => {
    const invitation = (
      event:
        | { source: 'friend' }
        | {
            source: 'reschedule';
            replaced: { name: string; startTime: Date };
          },
    ) =>
      contents(
        { type: 'invitation', ...event, session: SESSION, actorId: HOST },
        [EN, ID],
        'Dimas',
      );
    expect(invitation({ source: 'friend' })).toEqual([
      'Dimas invited you to Badminton Doubles.',
      'Dimas mengundangmu ke Badminton Doubles.',
    ]);
    // The old session's name, the new session's start.
    expect(
      invitation({
        source: 'reschedule',
        replaced: {
          name: 'Sunday Doubles',
          startTime: new Date('2026-11-14T12:00:00.000Z'),
        },
      }),
    ).toEqual([
      'Dimas rescheduled Sunday Doubles to Mon 16 Nov at 00:30.',
      'Dimas menjadwalkan ulang Sunday Doubles ke Sen, 16 Nov pukul 00.30.',
    ]);
    expect(
      invitation({
        source: 'reschedule',
        replaced: { name: 'Sunday Doubles', startTime: SESSION.startTime },
      }),
    ).toEqual([
      'Dimas replaced Sunday Doubles with a new session.',
      'Dimas mengganti Sunday Doubles dengan sesi baru.',
    ]);
  });

  it('writes friend notices without a session, naming the actor', () => {
    const notice = (type: 'friend_request' | 'friend_accepted'): Notice => ({
      type,
      actorId: HOST,
    });
    expect(factory.build(notice('friend_request'), [EN], 'Tika')).toEqual([
      {
        user_id: EN.id,
        session_id: null,
        actor_id: HOST,
        type: 'friend_request',
        content: 'Tika sent you a friend request.',
      },
    ]);
    expect(contents(notice('friend_request'), [ID], 'Tika')).toEqual([
      'Tika ingin berteman denganmu.',
    ]);
    expect(contents(notice('friend_accepted'), [EN, ID], 'Tika')).toEqual([
      'Tika accepted your friend request.',
      'Tika menerima permintaan pertemananmu.',
    ]);
  });
});
