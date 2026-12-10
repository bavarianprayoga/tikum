import { ValidationFailed } from '../../common/domain-error.js';
import {
  Message,
  MessageAttachment,
  MessageIdConflict,
  MessageNotFound,
  type MessageAttachmentState,
  type MessageState,
} from './message.js';

const ID = '1b1e9b3a-0d6f-4f0e-9c8e-8b7e0b1c2d3e';
const ROOM = 'e4a20c2e-1b2c-4d3e-8f4a-5b6c7d8e9f0a';
const SENDER = '6f1c2b6e-1d7e-4a1c-9a43-1f3f6f1b2a10';
const OTHER = '0a3e6c2d-7b1f-4f0e-8d5c-2b9a4e7f1c33';

const PHOTO: MessageAttachmentState = {
  filePath: `${ROOM}/${ID}/8c1d0c2e-1b2c-4d3e-8f4a-5b6c7d8e9f0a.jpg`,
  mediaType: 'photo',
  thumbnailPath: null,
  durationSeconds: null,
  width: 1600,
  height: 1200,
};

const VIDEO: MessageAttachmentState = {
  filePath: `${ROOM}/${ID}/77aa0c2e-1b2c-4d3e-8f4a-5b6c7d8e9f0a.mp4`,
  mediaType: 'video',
  thumbnailPath: `${ROOM}/${ID}/52f00c2e-1b2c-4d3e-8f4a-5b6c7d8e9f0a.jpg`,
  durationSeconds: 42,
  width: 1080,
  height: 1920,
};

const text = (
  content: string | null,
  fields: Partial<{
    chatRoomId: string;
    senderId: string;
    replyToId: string;
    attachments: MessageAttachmentState[];
  }> = {},
) =>
  Message.text({
    id: ID,
    chatRoomId: ROOM,
    senderId: SENDER,
    content,
    attachments: [],
    ...fields,
  });

const stored = (
  state: Partial<Omit<MessageState, 'attachments'>> & {
    attachments?: MessageAttachmentState[];
  } = {},
) =>
  Message.fromPersistence({
    id: ID,
    chatRoomId: ROOM,
    senderId: SENDER,
    kind: 'text',
    content: 'Parking is behind the hall.',
    replyToId: null,
    unsentAt: null,
    ...state,
    attachments: (state.attachments ?? []).map((a) =>
      MessageAttachment.fromPersistence(a),
    ),
  });

/** The issue paths of the `ValidationFailed` that `fn` throws. */
function issuePaths(fn: () => unknown): PropertyKey[][] {
  try {
    fn();
  } catch (error) {
    expect(error).toBeInstanceOf(ValidationFailed);
    return (
      (error as ValidationFailed).extra.issues as { path: PropertyKey[] }[]
    ).map((issue) => issue.path);
  }
  throw new Error('Expected ValidationFailed');
}

describe('Message.text', () => {
  it('trims content and takes 1–4000 characters', () => {
    expect(text('  Parking is behind the hall. ').toState().content).toBe(
      'Parking is behind the hall.',
    );
    expect(() => text('x'.repeat(4000))).not.toThrow();
    for (const content of ['', '   ', 'x'.repeat(4001)])
      expect(() => text(content)).toThrow(ValidationFailed);
  });

  it('makes content optional with attachments, null when empty', () => {
    expect(text(null, { attachments: [PHOTO] }).toState().content).toBeNull();
    expect(text('  ', { attachments: [PHOTO] }).toState().content).toBeNull();
    expect(text(null, { attachments: [PHOTO] }).mediaPaths).toEqual([
      PHOTO.filePath,
    ]);
    expect(issuePaths(() => text(null))).toEqual([['content']]);
    expect(
      issuePaths(() => text('x'.repeat(4001), { attachments: [PHOTO] })),
    ).toEqual([['content']]);
  });

  it('takes at most 10 attachments', () => {
    const photos = (n: number) =>
      Array.from({ length: n }, (_, i) => ({
        ...PHOTO,
        filePath: `${ROOM}/${ID}/${i}.jpg`,
      }));
    expect(() => text(null, { attachments: photos(10) })).not.toThrow();
    expect(issuePaths(() => text(null, { attachments: photos(11) }))).toEqual([
      ['attachments'],
    ]);
  });

  it('requires a thumbnail and 1–60 seconds for videos, and neither for photos', () => {
    expect(text(null, { attachments: [VIDEO] }).mediaPaths).toEqual([
      VIDEO.filePath,
      VIDEO.thumbnailPath,
    ]);
    for (const durationSeconds of [1, 60])
      expect(() =>
        text(null, { attachments: [{ ...VIDEO, durationSeconds }] }),
      ).not.toThrow();
    for (const [attachment, field] of [
      [{ ...VIDEO, thumbnailPath: null }, 'thumbnail_path'],
      [{ ...VIDEO, durationSeconds: null }, 'duration_seconds'],
      [{ ...VIDEO, durationSeconds: 0 }, 'duration_seconds'],
      [{ ...VIDEO, durationSeconds: 61 }, 'duration_seconds'],
      [{ ...PHOTO, thumbnailPath: VIDEO.thumbnailPath }, 'thumbnail_path'],
      [{ ...PHOTO, durationSeconds: 5 }, 'duration_seconds'],
    ] as const)
      expect(
        issuePaths(() => text(null, { attachments: [PHOTO, attachment] })),
      ).toEqual([['attachments', 1, field]]);
  });
});

describe('Message.checkRetry', () => {
  it("accepts the same sender's identical text in the same room", () => {
    expect(() =>
      stored().checkRetry(text(' Parking is behind the hall.')),
    ).not.toThrow();
  });

  it('compares the attachments in order', () => {
    expect(() =>
      stored({ content: null, attachments: [PHOTO, VIDEO] }).checkRetry(
        text(null, { attachments: [PHOTO, VIDEO] }),
      ),
    ).not.toThrow();
    for (const attachments of [
      [VIDEO, PHOTO],
      [PHOTO],
      [PHOTO, VIDEO, { ...PHOTO, filePath: `${ROOM}/${ID}/other.jpg` }],
      [{ ...PHOTO, width: 800 }, VIDEO],
      [PHOTO, { ...VIDEO, durationSeconds: 41 }],
    ])
      expect(() =>
        stored({ content: null, attachments: [PHOTO, VIDEO] }).checkRetry(
          text(null, { attachments }),
        ),
      ).toThrow(MessageIdConflict);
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
      [stored(), text('Parking is behind the hall.', { replyToId: OTHER })],
      [stored({ replyToId: OTHER }), text('Parking is behind the hall.')],
    ] as const)
      expect(() => message.checkRetry(sent)).toThrow(MessageIdConflict);
  });

  it('accepts the same reply', () => {
    expect(() =>
      stored({ replyToId: OTHER }).checkRetry(
        text('Parking is behind the hall.', { replyToId: OTHER }),
      ),
    ).not.toThrow();
  });
});

describe('replies, reactions and Delete for me', () => {
  it('quotes a text message that is still there', () => {
    expect(() => Message.checkQuotable(stored())).not.toThrow();
    expect(() =>
      Message.checkQuotable(stored({ content: null, attachments: [PHOTO] })),
    ).not.toThrow();
    for (const quoted of [
      null,
      stored({ unsentAt: new Date(), content: null }),
      stored({ kind: 'system', content: null }),
    ])
      expect(issuePaths(() => Message.checkQuotable(quoted))).toEqual([
        ['reply_to_id'],
      ]);
  });

  it('reacts to text messages that are still there, else 404', () => {
    expect(() => stored().checkReactable()).not.toThrow();
    expect(() =>
      stored({ unsentAt: new Date(), content: null }).checkReactable(),
    ).toThrow(MessageNotFound);
    expect(() =>
      stored({ kind: 'system', content: null }).checkReactable(),
    ).toThrow(MessageNotFound);
  });

  it('hides any text message, unsent ones too, but not system lines', () => {
    expect(() => stored().checkHideable()).not.toThrow();
    expect(() =>
      stored({ unsentAt: new Date(), content: null }).checkHideable(),
    ).not.toThrow();
    expect(() =>
      stored({ kind: 'system', content: null }).checkHideable(),
    ).toThrow(MessageNotFound);
  });
});

describe('Message.unsend', () => {
  it('clears the content and attachments once, by the sender', () => {
    const message = stored({ attachments: [VIDEO] });
    const at = new Date('2026-11-14T10:06:00.000Z');
    expect(message.unsend(SENDER, at)).toBe(true);
    expect(message.toState()).toMatchObject({
      content: null,
      unsentAt: at,
      attachments: [],
    });
    expect(message.mediaPaths).toEqual([]);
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
