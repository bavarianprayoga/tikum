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
const USER: Recipient = { id: '0a3e6c2d-7b1f-4f0e-8d5c-2b9a4e7f1c33' };
const OTHER: Recipient = { id: '1b4f7d3e-8c2a-4a1f-9e6d-3c0b5f8a2d44' };

const factory = new NotificationFactory();
const contents = (
  notice: Notice,
  recipients: readonly Recipient[] = [USER],
  actorName: string | null = null,
) => factory.build(notice, recipients, actorName).map((row) => row.content);

describe('NotificationFactory', () => {
  it('writes one row per recipient, naming the actor', () => {
    const notice: Notice = {
      type: 'participant_joined',
      session: SESSION,
      actorId: HOST,
    };
    expect(factory.build(notice, [USER, OTHER], 'Kevin')).toEqual([
      {
        user_id: USER.id,
        session_id: SESSION.id,
        actor_id: HOST,
        type: 'participant_joined',
        content: 'Kevin joined Badminton Doubles.',
      },
      {
        user_id: OTHER.id,
        session_id: SESSION.id,
        actor_id: HOST,
        type: 'participant_joined',
        content: 'Kevin joined Badminton Doubles.',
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
    ).toEqual(['Badminton Doubles is confirmed for Mon 16 Nov at 00:30.']);
  });

  it('tells the host the count 3 hours before the deadline', () => {
    const notice: Notice = {
      type: 'session_reminder',
      kind: 'deadline_3h',
      session: SESSION,
      actorId: null,
    };
    expect(contents(notice, [{ id: HOST }])).toEqual([
      'Badminton Doubles has 3 of 5 minimum participants. The deadline is Sun 15 Nov at 19:00.',
    ]);
  });

  it("gives the participant's reason for leaving, none for a deleted account", () => {
    const left = (reason: string | null): Notice => ({
      type: 'participant_left',
      reason,
      session: SESSION,
      actorId: USER.id,
    });
    expect(contents(left('Misclick'), [{ id: HOST }], 'Bima')).toEqual([
      'Bima left Badminton Doubles. Reason: Misclick',
    ]);
    expect(contents(left(null), [{ id: HOST }], 'Bima')).toEqual([
      'Bima left Badminton Doubles.',
    ]);
  });

  it('recommends a session with its time and place', () => {
    const notice: Notice = {
      type: 'session_recommended',
      session: SESSION,
      actorId: HOST,
    };
    expect(contents(notice)).toEqual([
      'New near you: Badminton Doubles, Mon 16 Nov at 00:30 at GOR Bintaro.',
    ]);
  });

  it('shortens rupiah, rounding up to one decimal', () => {
    const fee = (amount: number) =>
      contents({
        type: 'price_changed',
        fee: amount,
        session: SESSION,
        actorId: null,
      }).map((content) => content.replace(/^Badminton Doubles now costs /, ''));
    expect(fee(500)).toEqual(['Rp500 per person.']);
    expect(fee(62500)).toEqual(['Rp62.5k per person.']);
    expect(fee(62401)).toEqual(['Rp62.5k per person.']);
    expect(fee(999900)).toEqual(['Rp999.9k per person.']);
    expect(fee(999901)).toEqual(['Rp1jt per person.']);
    expect(fee(1250000)).toEqual(['Rp1.3jt per person.']);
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
        [USER],
        'Dimas',
      );
    expect(invitation({ source: 'friend' })).toEqual([
      'Dimas invited you to Badminton Doubles.',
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
    ).toEqual(['Dimas rescheduled Sunday Doubles to Mon 16 Nov at 00:30.']);
    expect(
      invitation({
        source: 'reschedule',
        replaced: { name: 'Sunday Doubles', startTime: SESSION.startTime },
      }),
    ).toEqual(['Dimas replaced Sunday Doubles with a new session.']);
  });

  it('writes friend notices without a session, naming the actor', () => {
    const notice = (type: 'friend_request' | 'friend_accepted'): Notice => ({
      type,
      actorId: HOST,
    });
    expect(factory.build(notice('friend_request'), [USER], 'Tika')).toEqual([
      {
        user_id: USER.id,
        session_id: null,
        actor_id: HOST,
        type: 'friend_request',
        content: 'Tika sent you a friend request.',
      },
    ]);
    expect(contents(notice('friend_accepted'), [USER], 'Tika')).toEqual([
      'Tika accepted your friend request.',
    ]);
  });

  it('writes system notices without a session or an actor', () => {
    expect(
      factory.build({ type: 'password_changed', actorId: null }, [USER], null),
    ).toEqual([
      {
        user_id: USER.id,
        session_id: null,
        actor_id: null,
        type: 'password_changed',
        content: "You're signed out on your other devices.",
      },
    ]);
    expect(contents({ type: 'report_reviewed', actorId: null })).toEqual([
      "We've reviewed your report.",
    ]);
    expect(contents({ type: 'terms_updated', actorId: null })).toEqual([
      'Tap to read what changed.',
    ]);
  });

  it('names what a warning removed and why', () => {
    const warning = (
      target: Extract<Notice, { type: 'account_warning' }>['target'],
    ) =>
      contents({
        type: 'account_warning',
        target,
        reason: 'spam or scams',
        actorId: null,
      });
    expect(warning({ type: 'message' })).toEqual([
      'We removed your message for spam or scams.',
    ]);
    expect(warning({ type: 'session', name: 'Badminton Doubles' })).toEqual([
      'We removed Badminton Doubles for spam or scams.',
    ]);
    expect(warning({ type: 'user' })).toEqual([
      'You were reported for spam or scams.',
    ]);
  });

  it('writes a removal without an actor', () => {
    expect(
      factory.build(
        {
          type: 'session_cancelled',
          by: 'removed',
          session: SESSION,
          actorId: null,
        },
        [USER],
        null,
      ),
    ).toEqual([
      {
        user_id: USER.id,
        session_id: SESSION.id,
        actor_id: null,
        type: 'session_cancelled',
        content: 'Tikum removed Badminton Doubles.',
      },
    ]);
  });
});
