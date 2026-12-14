import {
  chatMessages,
  clipBody,
  MAX_BODY_BYTES,
  notificationMessages,
  pushSettingsType,
  sendOutcome,
  type PushedChatMessage,
  type PushMessage,
} from './push.js';

const SESSION = {
  id: '5d0b7a6e-62a9-4b0e-9a0f-0c2b8f1e9d11',
  name: 'Padel for Beginners',
};
const NOTIFICATION_ID = 'c2d9a1e4-3b7f-4c2a-9d1e-6f0b8a2c4e55';
const ROOM_ID = '7e3a9c1b-2d4f-4e6a-8b0c-1f2e3d4c5b66';
const MESSAGE_ID = '1b1e9b3a-0d6f-4f0e-9c8e-8b7e0b1c2d3e';

describe('notificationMessages', () => {
  it('builds the documented message for a session type, one per token', () => {
    expect(
      notificationMessages(
        {
          id: NOTIFICATION_ID,
          type: 'request_approved',
          content: 'Your request to join Padel for Beginners was approved.',
          session: SESSION,
        },
        ['token-a', 'token-b'],
      ),
    ).toEqual(
      ['token-a', 'token-b'].map((token) => ({
        token,
        title: 'Padel for Beginners',
        body: 'Your request to join Padel for Beginners was approved.',
        data: {
          type: 'request_approved',
          notification_id: NOTIFICATION_ID,
          session_id: SESSION.id,
        },
        channelId: 'session_updates',
        tag: `session:${SESSION.id}`,
        priority: 'normal',
      })),
    );
  });

  it('titles a type without a session "Tikum", untagged, and pushes types that need action with high priority', () => {
    expect(
      notificationMessages(
        {
          id: NOTIFICATION_ID,
          type: 'friend_request',
          content: 'Kevin sent you a friend request.',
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
    const priority = (type: 'join_request' | 'under_minimum' | 'invitation') =>
      notificationMessages(
        { id: NOTIFICATION_ID, type, content: '…', session: SESSION },
        ['token-a'],
      )[0].priority;
    expect(priority('join_request')).toBe('high');
    expect(priority('under_minimum')).toBe('high');
    expect(priority('invitation')).toBe('high');
  });
});

describe('pushSettingsType', () => {
  it('maps pushed types to their settings type and the others to null', () => {
    expect(pushSettingsType('session_reminder')).toBe('reminders');
    expect(pushSettingsType('invitation')).toBe('invitations');
    expect(pushSettingsType('friend_accepted')).toBe('invitations');
    expect(pushSettingsType('price_changed')).toBe('session_updates');
    expect(pushSettingsType('session_recommended')).toBe('recommendations');
    expect(pushSettingsType('participant_joined')).toBeNull();
    expect(pushSettingsType('participant_left')).toBeNull();
    expect(pushSettingsType('terms_updated')).toBeNull();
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

  it('builds the documented message, naming the sender outside direct rooms', () => {
    expect(chatMessages(message(), ['token-a'])).toEqual([
      {
        token: 'token-a',
        title: 'Sunmori crew',
        body: 'Kevin: Parking is behind the hall.',
        data: {
          type: 'message',
          chat_room_id: ROOM_ID,
          message_id: MESSAGE_ID,
        },
        channelId: 'messages',
        tag: `chat:${ROOM_ID}`,
        priority: 'high',
      },
    ]);
    expect(
      titleAndBody({ roomType: 'session', roomName: 'Padel for Beginners' }),
    ).toEqual(['Padel for Beginners', 'Kevin: Parking is behind the hall.']);
    expect(titleAndBody({ roomType: 'direct', roomName: null })).toEqual([
      'Kevin',
      'Parking is behind the hall.',
    ]);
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

  it('reads a location without a caption as 📍 and its name, else Location, and keeps a caption', () => {
    expect(
      titleAndBody({
        roomType: 'direct',
        roomName: null,
        content: null,
        location: { name: 'GOR Bintaro' },
      })[1],
    ).toBe('📍 GOR Bintaro');
    expect(titleAndBody({ content: null, location: { name: null } })[1]).toBe(
      'Kevin: 📍 Location',
    );
    expect(
      titleAndBody({
        content: 'Meet here',
        location: { name: 'GOR Bintaro' },
      })[1],
    ).toBe('Kevin: Meet here');
  });

  it('announces the message that opens a request instead of showing it', () => {
    expect(
      titleAndBody({ roomType: 'direct', roomName: null, opensRequest: true }),
    ).toEqual(['Kevin', 'Kevin wants to send you a message']);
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
  it('keeps a body within the limit as is', () => {
    expect(clipBody('Parking is behind the hall.')).toBe(
      'Parking is behind the hall.',
    );
    const exact = 'a'.repeat(MAX_BODY_BYTES);
    expect(clipBody(exact)).toBe(exact);
  });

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

  it('deletes tokens FCM no longer accepts and ignores other per-message errors', () => {
    expect(
      sendOutcome(messages, [
        null,
        'messaging/registration-token-not-registered',
        'messaging/invalid-argument',
        'messaging/invalid-registration-token',
      ]),
    ).toEqual({ unregistered: ['b', 'd'], transient: null });
  });

  it('reports the first transient error', () => {
    for (const code of [
      'messaging/internal-error',
      'messaging/server-unavailable',
      'messaging/message-rate-exceeded',
      'messaging/device-message-rate-exceeded',
      'app/network-error',
      'app/network-timeout',
    ])
      expect(sendOutcome(messages, [null, code, null, null]).transient).toBe(
        code,
      );
  });
});
