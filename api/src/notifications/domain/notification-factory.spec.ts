import {
  AFTER_ACTOR,
  NotificationFactory,
  type Notice,
  type NoticeSession,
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

const factory = new NotificationFactory();
const content = (notice: Notice, actorName: string | null = null) =>
  factory.build(notice, actorName).content;

describe('NotificationFactory', () => {
  it('starts every text that names the actor so that a deletion finds the name', () => {
    const replaced = { name: 'Morning Run', startTime: SESSION.startTime };
    const earlier = { ...replaced, startTime: new Date(0) };
    const notices: Notice[] = [
      { type: 'friend_request', actorId: HOST },
      { type: 'friend_accepted', actorId: HOST },
      ...(
        [
          { type: 'join_request' },
          { type: 'participant_joined' },
          { type: 'participant_left', reason: null },
          { type: 'participant_left', reason: 'I left town' },
          { type: 'invitation', source: 'friend' },
          { type: 'invitation', source: 'reschedule', replaced },
          { type: 'invitation', source: 'reschedule', replaced: earlier },
        ] as const
      ).map((event) => ({ ...event, session: SESSION, actorId: HOST })),
    ];
    for (const notice of notices) {
      const words = AFTER_ACTOR[notice.type as keyof typeof AFTER_ACTOR];
      const before = content(notice, 'Kevin');
      const after = content(notice, 'Deleted user');
      expect(
        before.replace(new RegExp(`^.*? (?=${words} )`), 'Deleted user '),
      ).toBe(after);
    }
  });

  it('writes dates in Asia/Jakarta', () => {
    expect(
      content({
        type: 'session_updated',
        change: 'confirmed',
        session: SESSION,
        actorId: null,
      }),
    ).toBe('Badminton Doubles is confirmed for Mon 16 Nov at 00:30.');
  });

  it('tells the host the count 3 hours before the deadline', () => {
    const notice: Notice = {
      type: 'session_reminder',
      kind: 'deadline_3h',
      session: SESSION,
      actorId: null,
    };
    expect(content(notice)).toBe(
      'Badminton Doubles has 3 of 5 minimum participants. The deadline is Sun 15 Nov at 19:00.',
    );
  });

  it('shortens rupiah, rounding up to one decimal', () => {
    const fee = (amount: number) =>
      content({
        type: 'price_changed',
        fee: amount,
        session: SESSION,
        actorId: null,
      }).replace(/^Badminton Doubles now costs /, '');
    expect(fee(500)).toBe('Rp500 per person.');
    expect(fee(62500)).toBe('Rp62.5k per person.');
    expect(fee(62401)).toBe('Rp62.5k per person.');
    expect(fee(999900)).toBe('Rp999.9k per person.');
    expect(fee(999901)).toBe('Rp1jt per person.');
    expect(fee(1250000)).toBe('Rp1.3jt per person.');
  });

  it("names the old session and the new session's start in a reschedule", () => {
    expect(
      content(
        {
          type: 'invitation',
          source: 'reschedule',
          replaced: {
            name: 'Sunday Doubles',
            startTime: new Date('2026-11-14T12:00:00.000Z'),
          },
          session: SESSION,
          actorId: HOST,
        },
        'Dimas',
      ),
    ).toBe('Dimas rescheduled Sunday Doubles to Mon 16 Nov at 00:30.');
  });
});
