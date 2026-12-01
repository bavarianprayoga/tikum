import { ValidationFailed } from '../../common/domain-error.js';
import {
  Message,
  MessageIdConflict,
  MessageNotFound,
  type MessageState,
} from './message.js';

const ID = '1b1e9b3a-0d6f-4f0e-9c8e-8b7e0b1c2d3e';
const ROOM = 'e4a20c2e-1b2c-4d3e-8f4a-5b6c7d8e9f0a';
const SENDER = '6f1c2b6e-1d7e-4a1c-9a43-1f3f6f1b2a10';
const OTHER = '0a3e6c2d-7b1f-4f0e-8d5c-2b9a4e7f1c33';

const text = (
  content: string,
  fields: Partial<Pick<MessageState, 'chatRoomId' | 'senderId'>> = {},
) =>
  Message.text({
    id: ID,
    chatRoomId: ROOM,
    senderId: SENDER,
    content,
    ...fields,
  });

const stored = (state: Partial<MessageState> = {}) =>
  Message.fromPersistence({
    id: ID,
    chatRoomId: ROOM,
    senderId: SENDER,
    kind: 'text',
    content: 'Parking is behind the hall.',
    unsentAt: null,
    ...state,
  });

describe('Message.text', () => {
  it('trims content and takes 1–4000 characters', () => {
    expect(text('  Parking is behind the hall. ').toState().content).toBe(
      'Parking is behind the hall.',
    );
    expect(() => text('x'.repeat(4000))).not.toThrow();
    for (const content of ['', '   ', 'x'.repeat(4001)])
      expect(() => text(content)).toThrow(ValidationFailed);
  });
});

describe('Message.checkRetry', () => {
  it("accepts the same sender's identical text in the same room", () => {
    expect(() =>
      stored().checkRetry(text(' Parking is behind the hall.')),
    ).not.toThrow();
  });

  it('refuses any other use of the id', () => {
    for (const [message, sent] of [
      [stored(), text('Something else')],
      [stored(), text('Parking is behind the hall.', { senderId: OTHER })],
      [stored(), text('Parking is behind the hall.', { chatRoomId: OTHER })],
      [stored({ unsentAt: new Date(), content: null }), text('Parking')],
      [
        stored({ kind: 'system', content: null }),
        text('Parking is behind the hall.'),
      ],
    ] as const)
      expect(() => message.checkRetry(sent)).toThrow(MessageIdConflict);
  });
});

describe('Message.unsend', () => {
  it('clears the content once, by the sender', () => {
    const message = stored();
    const at = new Date('2026-11-14T10:06:00.000Z');
    expect(message.unsend(SENDER, at)).toBe(true);
    expect(message.toState()).toMatchObject({ content: null, unsentAt: at });
    expect(message.unsend(SENDER, new Date())).toBe(false);
    expect(message.toState().unsentAt).toBe(at);
  });

  it("answers 404 for someone else's message and for system messages", () => {
    expect(() => stored().unsend(OTHER, new Date())).toThrow(MessageNotFound);
    expect(() =>
      stored({ kind: 'system', content: null }).unsend(SENDER, new Date()),
    ).toThrow(MessageNotFound);
  });
});
