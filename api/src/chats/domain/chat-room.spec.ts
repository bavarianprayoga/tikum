import { ValidationFailed } from '../../common/domain-error.js';
import { NotHost } from '../../sessions/domain/session.js';
import {
  ChatArchived,
  ChatRoom,
  MessageNotAllowed,
  MessageRequestDeclined,
  MessageRequestNotPending,
  type ChatRoomState,
} from './chat-room.js';

const SENDER = '6f1c2b6e-1d7e-4a1c-9a43-1f3f6f1b2a10';
const RECIPIENT = '0a3e6c2d-7b1f-4f0e-8d5c-2b9a4e7f1c33';

const room = (state: Partial<ChatRoomState> = {}) =>
  ChatRoom.fromPersistence({
    id: '1b4f7d3e-8c2a-4a1f-9e6d-3c0b5f8a2d44',
    type: 'direct',
    name: null,
    requestStatus: 'pending',
    isArchived: false,
    createdBy: SENDER,
    pinnedMessageId: null,
    ...state,
  });

const pathOf = (fn: () => unknown) => {
  try {
    fn();
  } catch (error) {
    expect(error).toBeInstanceOf(ValidationFailed);
    return ((error as ValidationFailed).extra.issues as { path: string[] }[])[0]
      .path;
  }
  throw new Error('expected ValidationFailed');
};

describe('ChatRoom.openDirect', () => {
  it('opens a chat with friends and a message request with others', () => {
    expect(
      ChatRoom.openDirect({
        messagePermission: 'everyone',
        isFriend: true,
        blocked: false,
      }),
    ).toBeNull();
    expect(
      ChatRoom.openDirect({
        messagePermission: 'friends',
        isFriend: true,
        blocked: false,
      }),
    ).toBeNull();
    expect(
      ChatRoom.openDirect({
        messagePermission: 'everyone',
        isFriend: false,
        blocked: false,
      }),
    ).toBe('pending');
  });

  it('refuses what message_permission or a block refuses', () => {
    for (const recipient of [
      { messagePermission: 'friends', isFriend: false, blocked: false },
      { messagePermission: 'nobody', isFriend: true, blocked: false },
      { messagePermission: 'everyone', isFriend: true, blocked: true },
    ] as const)
      expect(() => ChatRoom.openDirect(recipient)).toThrow(MessageNotAllowed);
  });
});

describe('ChatRoom request transitions', () => {
  it('lets the recipient accept or decline a pending request', () => {
    for (const status of ['accepted', 'declined'] as const) {
      const r = room();
      r.decide(RECIPIENT, status);
      expect(r.toState().requestStatus).toBe(status);
    }
  });

  it('answers 409 once decided', () => {
    for (const requestStatus of ['accepted', 'declined'] as const)
      expect(() =>
        room({ requestStatus }).decide(RECIPIENT, 'accepted'),
      ).toThrow(MessageRequestNotPending);
  });

  it('refuses the sender and rooms that never were requests on request_status', () => {
    expect(pathOf(() => room().decide(SENDER, 'accepted'))).toEqual([
      'request_status',
    ]);
    expect(
      pathOf(() => room({ requestStatus: null }).decide(RECIPIENT, 'declined')),
    ).toEqual(['request_status']);
    expect(
      pathOf(() =>
        room({ type: 'group', name: 'Crew', requestStatus: null }).decide(
          RECIPIENT,
          'accepted',
        ),
      ),
    ).toEqual(['request_status']);
  });

  it("accepts a pending request on the recipient's reply, not the sender's", () => {
    const r = room();
    expect(r.acceptOnReply(SENDER)).toBe(false);
    expect(r.toState().requestStatus).toBe('pending');
    expect(r.acceptOnReply(RECIPIENT)).toBe(true);
    expect(r.toState().requestStatus).toBe('accepted');
    expect(r.acceptOnReply(RECIPIENT)).toBe(false);
  });
});

describe('ChatRoom.checkSend', () => {
  it('refuses archived rooms first', () => {
    expect(() =>
      room({
        type: 'session',
        requestStatus: null,
        isArchived: true,
      }).checkSend({ blocked: true }),
    ).toThrow(ChatArchived);
  });

  it('refuses a direct room across a block or after a decline', () => {
    expect(() => room().checkSend({ blocked: true })).toThrow(
      MessageNotAllowed,
    );
    expect(() =>
      room({ requestStatus: 'declined' }).checkSend({ blocked: false }),
    ).toThrow(MessageRequestDeclined);
  });

  it('lets a pending request be sent to, and ignores blocks outside direct rooms', () => {
    expect(() => room().checkSend({ blocked: false })).not.toThrow();
    expect(() =>
      room({ type: 'group', name: 'Crew', requestStatus: null }).checkSend({
        blocked: true,
      }),
    ).not.toThrow();
  });
});

describe('ChatRoom group rules', () => {
  it('renames groups only', () => {
    const group = room({ type: 'group', name: 'Crew', requestStatus: null });
    group.rename('Sunmori crew');
    expect(group.toState().name).toBe('Sunmori crew');
    expect(pathOf(() => room().rename('x'))).toEqual(['name']);
  });

  it('adds members to groups only, up to 50', () => {
    const group = room({ type: 'group', name: 'Crew', requestStatus: null });
    expect(() => group.checkAddMembers(45, 5)).not.toThrow();
    expect(pathOf(() => group.checkAddMembers(45, 6))).toEqual(['user_ids']);
    expect(pathOf(() => room().checkAddMembers(2, 1))).toEqual(['user_ids']);
  });
});

describe('ChatRoom pins', () => {
  const MESSAGE = '7c3a5e1f-9b2d-4e6a-8c4f-2a6e8c0b4d55';
  const OTHER_MESSAGE = '2e4c6a8f-1d3b-4f5a-9e7c-3b5d7f9a1c66';

  it('lets only the host pin in a session chat, and any member elsewhere', () => {
    expect(() =>
      room({ type: 'session', requestStatus: null }).checkPinner(SENDER),
    ).not.toThrow();
    expect(() =>
      room({ type: 'session', requestStatus: null }).checkPinner(RECIPIENT),
    ).toThrow(NotHost);
    for (const type of ['direct', 'group'] as const)
      expect(() => room({ type }).checkPinner(RECIPIENT)).not.toThrow();
  });

  it('replaces the pin, and pinning the pinned message changes nothing', () => {
    const pinned = room();
    expect(pinned.pin(MESSAGE)).toBe(true);
    expect(pinned.pin(MESSAGE)).toBe(false);
    expect(pinned.toState().pinnedMessageId).toBe(MESSAGE);
    expect(pinned.pin(OTHER_MESSAGE)).toBe(true);
    expect(pinned.toState().pinnedMessageId).toBe(OTHER_MESSAGE);
  });

  it('clears the pin, for an unsent message only when it is the pinned one', () => {
    const pinned = room({ pinnedMessageId: MESSAGE });
    expect(pinned.unpin(OTHER_MESSAGE)).toBe(false);
    expect(pinned.unpin(MESSAGE)).toBe(true);
    expect(pinned.toState().pinnedMessageId).toBeNull();
    expect(pinned.unpin()).toBe(false);
  });
});
