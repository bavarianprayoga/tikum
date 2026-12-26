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
const USER = '0a3e6c2d-7b1f-4f0e-8d5c-2b9a4e7f1c33';

const factory = new NotificationFactory();
const content = (notice: Notice, actorName: string | null = null) =>
  factory.build(notice, actorName).content;

describe('NotificationFactory', () => {
  it("fills the row's columns from the notice, naming the actor", () => {
    const notice: Notice = {
      type: 'participant_joined',
      session: SESSION,
      actorId: HOST,
    };
    expect(factory.build(notice, 'Kevin')).toEqual({
      session_id: SESSION.id,
      actor_id: HOST,
      type: 'participant_joined',
      content: 'Kevin joined Badminton Doubles.',
    });
  });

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

  it("gives the participant's reason for leaving, none for a deleted account", () => {
    const left = (reason: string | null): Notice => ({
      type: 'participant_left',
      reason,
      session: SESSION,
      actorId: USER,
    });
    expect(content(left('Misclick'), 'Bima')).toBe(
      'Bima left Badminton Doubles. Reason: Misclick',
    );
    expect(content(left(null), 'Bima')).toBe('Bima left Badminton Doubles.');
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

  it('invites friends, and old participants with "rescheduled" only when the start moved', () => {
    const invitation = (
      event:
        | { source: 'friend' }
        | {
            source: 'reschedule';
            replaced: { name: string; startTime: Date };
          },
    ) =>
      content(
        { type: 'invitation', ...event, session: SESSION, actorId: HOST },
        'Dimas',
      );
    expect(invitation({ source: 'friend' })).toBe(
      'Dimas invited you to Badminton Doubles.',
    );
    // The old session's name, the new session's start.
    expect(
      invitation({
        source: 'reschedule',
        replaced: {
          name: 'Sunday Doubles',
          startTime: new Date('2026-11-14T12:00:00.000Z'),
        },
      }),
    ).toBe('Dimas rescheduled Sunday Doubles to Mon 16 Nov at 00:30.');
    expect(
      invitation({
        source: 'reschedule',
        replaced: { name: 'Sunday Doubles', startTime: SESSION.startTime },
      }),
    ).toBe('Dimas replaced Sunday Doubles with a new session.');
  });
});
