import {
  ChatRoom,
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
    recipientId: RECIPIENT,
    pinnedMessageId: null,
    ...state,
  });

describe('ChatRoom request transitions', () => {
  it('answers 409 once decided', () => {
    for (const requestStatus of ['accepted', 'declined'] as const)
      expect(() =>
        room({ requestStatus }).decide(RECIPIENT, 'accepted'),
      ).toThrow(MessageRequestNotPending);
  });
});

describe('ChatRoom pins', () => {
  const MESSAGE = '7c3a5e1f-9b2d-4e6a-8c4f-2a6e8c0b4d55';
  const OTHER_MESSAGE = '2e4c6a8f-1d3b-4f5a-9e7c-3b5d7f9a1c66';

  it('clears the pin, for an unsent message only when it is the pinned one', () => {
    const pinned = room({ pinnedMessageId: MESSAGE });
    expect(pinned.unpin(OTHER_MESSAGE)).toBe(false);
    expect(pinned.unpin(MESSAGE)).toBe(true);
    expect(pinned.toState().pinnedMessageId).toBeNull();
    expect(pinned.unpin()).toBe(false);
  });
});
