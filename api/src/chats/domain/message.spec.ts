import { ValidationFailed } from '../../common/domain-error.js';
import {
  EditWindowClosed,
  Message,
  MessageAttachment,
  MessageIdConflict,
  MessageNotFound,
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
    location: null,
    sentAt: SENT_AT,
    editedAt: null,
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

  it('takes a location with an optional caption, name and address, trimmed and null when empty', () => {
    expect(text(null, { location: PLACE }).toState()).toMatchObject({
      content: null,
      location: PLACE,
    });
    expect(
      text('  Meet here ', {
        location: { ...PLACE, name: '  ', address: ' Jl. Bintaro ' },
      }).toState(),
    ).toMatchObject({
      content: 'Meet here',
      location: { ...PLACE, name: null, address: 'Jl. Bintaro' },
    });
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

  it('compares the Forwarded label and the mentions, in any order', () => {
    expect(() =>
      stored({ isForwarded: true, mentionIds: [OTHER, THIRD] }).checkRetry(
        text('Parking is behind the hall.', {
          isForwarded: true,
          mentionIds: [THIRD, OTHER],
        }),
      ),
    ).not.toThrow();
    for (const [message, sent] of [
      [stored(), text('Parking is behind the hall.', { isForwarded: true })],
      [stored({ isForwarded: true }), text('Parking is behind the hall.')],
      [
        stored({ mentionIds: [OTHER] }),
        text('Parking is behind the hall.', { mentionIds: [THIRD] }),
      ],
      [
        stored({ mentionIds: [OTHER] }),
        text('Parking is behind the hall.', { mentionIds: [OTHER, THIRD] }),
      ],
      [
        stored({ mentionIds: [OTHER, THIRD] }),
        text('Parking is behind the hall.', { mentionIds: [OTHER] }),
      ],
    ] as const)
      expect(() => message.checkRetry(sent)).toThrow(MessageIdConflict);
  });

  it('compares the location', () => {
    expect(() =>
      stored({ content: null, location: PLACE }).checkRetry(
        text(null, { location: { ...PLACE, name: ' GOR Bintaro ' } }),
      ),
    ).not.toThrow();
    for (const location of [
      { ...PLACE, lat: -6.2723 },
      { ...PLACE, lng: 106.7184 },
      { ...PLACE, name: null },
      { ...PLACE, address: 'Jl. Pondok Karya 1' },
    ])
      expect(() =>
        stored({ content: null, location: PLACE }).checkRetry(
          text(null, { location }),
        ),
      ).toThrow(MessageIdConflict);
    expect(() =>
      stored().checkRetry(
        text('Parking is behind the hall.', { location: PLACE }),
      ),
    ).toThrow(MessageIdConflict);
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
  it('clears the content, location and attachments once, by the sender', () => {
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
    const place = stored({ location: PLACE });
    expect(place.unsend(SENDER, at)).toBe(true);
    expect(place.toState()).toMatchObject({ content: null, location: null });
  });

  it("answers 404 for someone else's message and for system messages", () => {
    expect(() => stored().unsend(OTHER, new Date())).toThrow(MessageNotFound);
    expect(() =>
      stored({ kind: 'system', content: null }).unsend(SENDER, new Date()),
    ).toThrow(MessageNotFound);
  });
});

describe('Message.checkMentions', () => {
  const members = [SENDER, OTHER, THIRD];

  it('takes other members of a group or session chat', () => {
    for (const roomType of ['group', 'session'] as const)
      expect(() =>
        text('@Sari @Raka', { mentionIds: [OTHER, THIRD] }).checkMentions(
          roomType,
          members,
        ),
      ).not.toThrow();
  });

  it('refuses direct rooms, the sender and non-members on mentions', () => {
    for (const [mentionIds, roomType] of [
      [[OTHER], 'direct'],
      [[SENDER], 'group'],
      [['5e8a1c3b-2d4f-4a6e-9b7c-1f3d5e7a9c22'], 'session'],
    ] as const)
      expect(
        issuePaths(() =>
          text('@Sari', { mentionIds: [...mentionIds] }).checkMentions(
            roomType,
            members,
          ),
        ),
      ).toEqual([['mentions']]);
  });
});

describe('Message.edit', () => {
  const minutes = (n: number) => new Date(SENT_AT.getTime() + n * 60_000);

  it("edits the sender's text up to 15 minutes after sending", () => {
    const message = stored();
    expect(message.edit('  Parking is in front.  ', minutes(15))).toBe(true);
    expect(message.toState()).toMatchObject({
      content: 'Parking is in front.',
      editedAt: minutes(15),
    });
    expect(() => stored().edit('Parking is in front.', minutes(15.01))).toThrow(
      EditWindowClosed,
    );
  });

  it('changes nothing for the same text', () => {
    const message = stored();
    expect(message.edit(' Parking is behind the hall. ', minutes(1))).toBe(
      false,
    );
    expect(message.toState().editedAt).toBeNull();
  });

  it('takes 1–4000 characters, or removes the caption of a message with attachments or a location', () => {
    for (const content of ['', '  ', 'x'.repeat(4001)])
      expect(issuePaths(() => stored().edit(content, minutes(1)))).toEqual([
        ['content'],
      ]);
    const media = stored({ attachments: [PHOTO] });
    expect(media.edit('  ', minutes(1))).toBe(true);
    expect(media.toState().content).toBeNull();
    const place = stored({ location: PLACE });
    expect(place.edit('', minutes(1))).toBe(true);
    expect(place.toState()).toMatchObject({ content: null, location: PLACE });
  });

  it("answers 404 for someone else's, unsent and system messages", () => {
    expect(() => stored().checkEditable(SENDER)).not.toThrow();
    for (const [message, by] of [
      [stored(), OTHER],
      [stored({ unsentAt: new Date(), content: null }), SENDER],
      [stored({ kind: 'system', content: null }), SENDER],
    ] as const)
      expect(() => message.checkEditable(by)).toThrow(MessageNotFound);
  });
});

describe('Message.checkPinnable', () => {
  it('pins text messages that are still there, else 404', () => {
    expect(() => stored().checkPinnable()).not.toThrow();
    for (const message of [
      stored({ unsentAt: new Date(), content: null }),
      stored({ kind: 'system', content: null }),
    ])
      expect(() => message.checkPinnable()).toThrow(MessageNotFound);
  });
});
