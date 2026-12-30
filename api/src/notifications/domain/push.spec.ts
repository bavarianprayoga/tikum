import {
  chatMessages,
  clipBody,
  MAX_BODY_BYTES,
  notificationMessages,
  sendOutcome,
  type PushedChatMessage,
  type PushMessage,
} from './push.js';

const SESSION = {
  id: '5d0b7a6e-62a9-4b0e-9a0f-0c2b8f1e9d11',
  name: 'Padel for Beginners',
  endTime: new Date('2026-11-16T12:00:00Z'),
};
const SENT_AT = new Date('2026-11-14T12:00:00Z');
const NOTIFICATION_ID = 'c2d9a1e4-3b7f-4c2a-9d1e-6f0b8a2c4e55';
const ROOM_ID = '7e3a9c1b-2d4f-4e6a-8b0c-1f2e3d4c5b66';
const MESSAGE_ID = '1b1e9b3a-0d6f-4f0e-9c8e-8b7e0b1c2d3e';

describe('notificationMessages', () => {
  it('titles a type without a session "Tikum", untagged, and pushes types that need action with high priority', () => {
    expect(
      notificationMessages(
        {
          id: NOTIFICATION_ID,
          type: 'friend_request',
          content: 'Kevin sent you a friend request.',
          sentAt: SENT_AT,
          session: null,
        },
        ['token-a'],
      ),
    ).toEqual([
      {
        token: 'token-a',
        title: 'Tikum',
        body: 'Kevin sent you a friend request.',
        data: { type: 'friend_request', notification_id: NOTIFICATION_ID },
        channelId: 'invitations',
        tag: null,
        priority: 'high',
      },
    ]);
    const priority = (
      type:
        'join_request' | 'under_minimum' | 'invitation' | 'request_approved',
    ) =>
      notificationMessages(
        {
          id: NOTIFICATION_ID,
          type,
          content: '…',
          sentAt: SENT_AT,
          session: SESSION,
        },
        ['token-a'],
      )[0].priority;
    expect(priority('join_request')).toBe('high');
    expect(priority('under_minimum')).toBe('high');
    expect(priority('invitation')).toBe('high');
    expect(priority('request_approved')).toBe('normal');
  });
});

describe('chatMessages', () => {
  const message = (
    fields: Partial<PushedChatMessage> = {},
  ): PushedChatMessage => ({
    id: MESSAGE_ID,
    roomId: ROOM_ID,
    roomType: 'group',
    roomName: 'Sunmori crew',
    senderName: 'Kevin',
    content: 'Parking is behind the hall.',
    location: null,
    mediaTypes: [],
    opensRequest: false,
    ...fields,
  });
  const titleAndBody = (fields: Partial<PushedChatMessage>) => {
    const [m] = chatMessages(message(fields), ['token-a']);
    return [m.title, m.body];
  };

  it('titles a session chat with the session and names the sender', () => {
    expect(
      titleAndBody({ roomType: 'session', roomName: 'Padel for Beginners' }),
    ).toEqual(['Padel for Beginners', 'Kevin: Parking is behind the hall.']);
  });

  it('reads media without a caption as the app does, and keeps a caption', () => {
    const direct = { roomType: 'direct' as const, roomName: null };
    expect(
      titleAndBody({ ...direct, content: null, mediaTypes: ['photo'] })[1],
    ).toBe('Photo');
    expect(
      titleAndBody({ ...direct, content: null, mediaTypes: ['video'] })[1],
    ).toBe('Video');
    expect(
      titleAndBody({
        content: null,
        mediaTypes: ['photo', 'video', 'photo'],
      })[1],
    ).toBe('Kevin: 3 items');
    expect(
      titleAndBody({
        content: null,
        mediaTypes: ['photo', 'photo', 'photo'],
      })[1],
    ).toBe('Kevin: 3 photos');
    expect(
      titleAndBody({ content: null, mediaTypes: ['video', 'video'] })[1],
    ).toBe('Kevin: 2 videos');
    expect(
      titleAndBody({ content: 'Court 3', mediaTypes: ['photo', 'photo'] })[1],
    ).toBe('Kevin: Court 3');
  });

  it('clips a long text so the message stays under FCM’s 4096-byte payload', () => {
    // 4000 characters, the most `content` holds, of 3 bytes each.
    const [m] = chatMessages(message({ content: 'あ'.repeat(4000) }), [
      'token-a',
    ]);
    expect(m.body.startsWith('Kevin: あ')).toBe(true);
    expect(m.body.endsWith('…')).toBe(true);
    expect(Buffer.byteLength(m.body)).toBeLessThanOrEqual(MAX_BODY_BYTES);
    expect(Buffer.byteLength(JSON.stringify(m))).toBeLessThan(4096);
  });
});

describe('clipBody', () => {
  it('cuts between graphemes, never inside an emoji', () => {
    // 👨‍👩‍👧 is one grapheme of 18 bytes.
    const family = '👨‍👩‍👧';
    const clipped = clipBody(family.repeat(100));
    expect(Buffer.byteLength(clipped)).toBeLessThanOrEqual(MAX_BODY_BYTES);
    expect(
      clipped
        .slice(0, -1)
        .split(family)
        .every((s) => s === ''),
    ).toBe(true);
  });
});

describe('sendOutcome', () => {
  const messages = ['a', 'b', 'c', 'd'].map(
    (token) => ({ token }) as PushMessage,
  );

  it('deletes tokens FCM no longer accepts, and reports the errors a retry would not help', () => {
    expect(
      sendOutcome(messages, [
        null,
        'messaging/registration-token-not-registered',
        'messaging/mismatched-credential',
        'messaging/invalid-registration-token',
      ]),
    ).toEqual({
      unregistered: ['b', 'd'],
      transient: null,
      other: ['messaging/mismatched-credential'],
    });
  });

  // A push lost to the network, or to a dead service-account key, was once
  // neither sent again nor reported.
  it.each([
    'app/network-error',
    'app/invalid-credential',
    'messaging/unknown-error',
  ] as const)('retries after %s', (code) => {
    expect(sendOutcome(messages, [null, code, null, null])).toEqual({
      unregistered: [],
      transient: code,
      other: [],
    });
  });
});
