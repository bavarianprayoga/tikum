import { ValidationFailed } from '../../common/domain-error.js';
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
