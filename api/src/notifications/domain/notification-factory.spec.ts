import {
  AFTER_ACTOR,
  NotificationFactory,
  type Notice,
  type NoticeSession,
} from './notification-factory.js';

const HOST = '6f1c2b6e-1d7e-4a1c-9a43-1f3f6f1b2a10';
const SESSION: NoticeSession = {
  id: '5d0b7a6e-62a9-4b0e-9a0f-0c2b8f1e9d11',
  // 00:30 on Monday 16 Nov in Asia/Jakarta, still Sunday in UTC.
  startTime: new Date('2026-11-15T17:30:00.000Z'),
};

const factory = new NotificationFactory();
const content = (notice: Notice, actorName: string | null = null) =>
  factory.build(notice, actorName).content;

describe('NotificationFactory', () => {
  it('starts every text that names the actor so that a deletion finds the name', () => {
    const notices: Notice[] = [
      { type: 'friend_request', actorId: HOST },
      { type: 'friend_accepted', actorId: HOST },
      ...(
        [
          { type: 'join_request' },
          { type: 'participant_joined' },
          { type: 'participant_left', reason: null },
          { type: 'participant_left', reason: 'I left town' },
          { type: 'invitation' },
        ] as const
      ).map((event) => ({ ...event, session: SESSION, actorId: HOST })),
    ];
    for (const notice of notices) {
      const words = AFTER_ACTOR[notice.type as keyof typeof AFTER_ACTOR];
      const before = content(notice, 'Kevin');
      const after = content(notice, 'Deleted user');
      expect(
        before.replace(new RegExp(`^.*? (?=${words}[ .])`), 'Deleted user '),
      ).toBe(after);
    }
  });

  it('writes dates in Asia/Jakarta', () => {
    expect(
      content({
        type: 'session_reminder',
        kind: 'start_72h',
        session: SESSION,
        actorId: null,
      }),
    ).toBe('Starts Mon 16 Nov at 00:30.');
  });
});
