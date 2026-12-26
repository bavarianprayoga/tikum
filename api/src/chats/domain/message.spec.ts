import { ValidationFailed } from '../../common/domain-error.js';
import {
  EditWindowClosed,
  Message,
  MessageAttachment,
  MessageIdConflict,
  MessageNotFound,
  type MentionRange,
  type MessageAttachmentState,
  type MessageLocation,
  type MessageState,
} from './message.js';

const ID = '1b1e9b3a-0d6f-4f0e-9c8e-8b7e0b1c2d3e';
const ROOM = 'e4a20c2e-1b2c-4d3e-8f4a-5b6c7d8e9f0a';
const SENDER = '6f1c2b6e-1d7e-4a1c-9a43-1f3f6f1b2a10';
const OTHER = '0a3e6c2d-7b1f-4f0e-8d5c-2b9a4e7f1c33';
const THIRD = '9d2b4f6a-3c1e-4b7d-8a5f-6e0c2d4b8a11';
const SENT_AT = new Date('2026-11-14T10:05:00.000Z');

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

const PLACE: MessageLocation = {
  lat: -6.2722,
  lng: 106.7183,
  name: 'GOR Bintaro',
  address: 'Jl. Bintaro Utama 3A, Pondok Karya, Pondok Aren',
};

const text = (
  content: string | null,
  fields: Partial<{
    chatRoomId: string;
    senderId: string;
    replyToId: string;
    isForwarded: boolean;
    mentionIds: string[];
    mentionRanges: MentionRange[];
    location: MessageLocation;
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
    isForwarded: false,
    mentionIds: [],
    mentionRanges: [],
    location: null,
    sentAt: SENT_AT,
    editedAt: null,
    unsentAt: null,
    isRemoved: false,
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

  it('takes a location at the edge of the range, with the longest name and address', () => {
    for (const [lat, lng] of [
      [-90, -180],
      [90, 180],
    ])
      expect(() =>
        text(null, { location: { ...PLACE, lat, lng } }),
      ).not.toThrow();
    expect(() =>
      text(null, {
        location: { ...PLACE, name: 'x'.repeat(100), address: 'x'.repeat(200) },
      }),
    ).not.toThrow();
  });

  it('refuses a location out of range, a long name or address, and a location with attachments', () => {
    for (const [location, field] of [
      [{ ...PLACE, lat: -90.01 }, 'lat'],
      [{ ...PLACE, lat: 90.01 }, 'lat'],
      [{ ...PLACE, lng: -180.01 }, 'lng'],
      [{ ...PLACE, lng: 180.01 }, 'lng'],
      [{ ...PLACE, name: 'x'.repeat(101) }, 'name'],
      [{ ...PLACE, address: 'x'.repeat(201) }, 'address'],
    ] as const)
      expect(issuePaths(() => text(null, { location }))).toEqual([
        ['location', field],
      ]);
    expect(
      issuePaths(() => text(null, { location: PLACE, attachments: [PHOTO] })),
    ).toEqual([['attachments']]);
  });
});

describe('Message.checkRetry', () => {
  // A row that lost its content still belongs to the message it was.
  it('refuses the id of an unsent message, or with other mentions', () => {
    for (const [message, sent] of [
      [stored({ unsentAt: new Date(), content: null }), text('Parking')],
      [
        stored({ mentionIds: [OTHER] }),
        text('Parking is behind the hall.', { mentionIds: [THIRD] }),
      ],
      [
        stored({ content: '@Sari hi', mentionIds: [OTHER] }),
        text('@Sari hi', {
          mentionIds: [OTHER],
          mentionRanges: [{ userId: OTHER, start: 0, length: 5 }],
        }),
      ],
    ] as const)
      expect(() => message.checkRetry(sent)).toThrow(MessageIdConflict);
  });
});

describe('replies, reactions and Delete for me', () => {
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

describe('mention ranges', () => {
  const at = (start: number, length: number, userId = OTHER): MentionRange => ({
    userId,
    start,
    length,
  });
  const ranges = (mentionRanges: MentionRange[]) =>
    text('  Hi 👋 @Sari Dewi, @Raka and @Sari ', {
      mentionIds: [OTHER, THIRD],
      mentionRanges,
    }).toState().mentionRanges;

  it('are places in the trimmed text, in UTF-16 units, kept in order', () => {
    expect(ranges([at(18, 5, THIRD), at(28, 5), at(6, 10)])).toEqual([
      at(6, 10),
      at(18, 5, THIRD),
      at(28, 5),
    ]);
  });

  it('start with "@", stay inside the text, apart, and name a mentioned member', () => {
    for (const bad of [
      [at(5, 5)],
      [at(6, 1)],
      [at(28, 6)],
      [at(6, 13), at(18, 5, THIRD)],
      [at(6, 5), at(6, 10)],
      [at(6, 10, SENDER)],
    ])
      expect(issuePaths(() => ranges(bad))).toEqual([['mention_ranges']]);
  });
});

describe('Message.edit', () => {
  const minutes = (n: number) => new Date(SENT_AT.getTime() + n * 60_000);

  it("edits the sender's text up to 15 minutes after sending", () => {
    const message = stored();
    expect(message.edit('  Parking is in front.  ', [], minutes(15))).toBe(
      true,
    );
    expect(message.toState()).toMatchObject({
      content: 'Parking is in front.',
      editedAt: minutes(15),
    });
    expect(() =>
      stored().edit('Parking is in front.', [], minutes(15.01)),
    ).toThrow(EditWindowClosed);
  });

  it('takes up to 4000 characters, or removes the caption of a message with attachments', () => {
    const media = stored({ attachments: [PHOTO] });
    expect(
      issuePaths(() => media.edit('x'.repeat(4001), [], minutes(1))),
    ).toEqual([['content']]);
    expect(media.edit('  ', [], minutes(1))).toBe(true);
    expect(media.toState().content).toBeNull();
  });
});
