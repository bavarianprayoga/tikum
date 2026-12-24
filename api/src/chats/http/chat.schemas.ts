import { z } from 'zod';
import {
  nameSchema,
  uuidSchema,
  uuidV4Schema,
} from '../../common/validation.js';
import {
  cursorPageSchema,
  cursorSchema,
  cursorTimeSchema,
  limitSchema,
} from '../../common/pagination.js';
import {
  MAX_MENTION_RANGES,
  MAX_MENTIONS,
  REACTION_EMOJIS,
} from '../domain/message.js';
import {
  chatRoomSchema,
  mediaItemSchema,
  mentionRangeSchema,
  messageSchema,
} from './chat.presenter.js';

// docs/backend/api/chats.md. Request schemas are strict
// (conventions.md § Requests).

export const chatIdParamSchema = uuidSchema;
export const messageIdParamSchema = uuidSchema;

const distinct = (ids: string[]) => new Set(ids).size === ids.length;

/** 1–49 distinct users: a group has at most 50 members with its creator. */
const userIds = (field: string) =>
  z
    .array(uuidSchema)
    .min(1)
    .max(49)
    .refine(distinct, { message: `${field} must be distinct` });

const groupName = nameSchema(50);

/** `GET /chats`. A cursor only continues the list it came from. */
export const listChatsQuerySchema = z
  .strictObject({
    filter: z.enum(['active', 'archived', 'requests']).default('active'),
    cursor: cursorSchema(
      z.tuple([
        z.enum(['active', 'archived', 'requests']),
        cursorTimeSchema.nullable(),
        cursorTimeSchema,
        uuidSchema,
      ]),
    ).optional(),
    limit: limitSchema,
  })
  .superRefine((query, ctx) => {
    if (query.cursor && query.cursor[0] !== query.filter)
      ctx.addIssue({
        code: 'custom',
        path: ['cursor'],
        message: 'cursor is not a valid cursor',
      });
  });

/** `POST /chats`: a direct chat or a group. */
export const createChatSchema = z.discriminatedUnion('type', [
  z.strictObject({ type: z.literal('direct'), user_id: uuidSchema }),
  z.strictObject({
    type: z.literal('group'),
    name: groupName,
    member_ids: userIds('member_ids'),
  }),
]);

/** `PATCH /chats/{id}`: any combination, but pinning and archiving not both. */
export const updateChatSchema = z
  .strictObject({
    request_status: z.enum(['accepted', 'declined']).optional(),
    is_muted: z.boolean().optional(),
    name: groupName.optional(),
    is_pinned: z.boolean().optional(),
    is_archived_for_me: z.boolean().optional(),
  })
  .superRefine((body, ctx) => {
    if (body.is_pinned && body.is_archived_for_me)
      ctx.addIssue({
        code: 'custom',
        path: ['is_archived_for_me'],
        message: "A chat can't be pinned and archived",
      });
  });

/** `POST /chats/{id}/members`. */
export const addMembersSchema = z.strictObject({
  user_ids: userIds('user_ids'),
});

/**
 * `GET /chats/{id}/messages`: at most one of `before`, `after` and
 * `around`. `q` searches, with `before` only; its `limit` is 20 by
 * default, at most 50, else 30 and 100.
 */
export const listMessagesQuerySchema = z
  .strictObject({
    before: uuidSchema.optional(),
    after: uuidSchema.optional(),
    around: uuidSchema.optional(),
    q: z.string().trim().min(2).max(100).optional(),
    limit: z
      .string()
      .trim()
      .min(1)
      .pipe(z.coerce.number<string>().int().min(1).max(100))
      .optional(),
  })
  .superRefine((query, ctx) => {
    if (query.before && query.after)
      ctx.addIssue({
        code: 'custom',
        path: ['after'],
        message: 'before and after are mutually exclusive',
      });
    if (query.q !== undefined && (query.after || query.around))
      ctx.addIssue({
        code: 'custom',
        path: ['q'],
        message: 'q pages with before only',
      });
    if (query.around && (query.before || query.after))
      ctx.addIssue({
        code: 'custom',
        path: ['around'],
        message: 'around is not combined with before or after',
      });
    if (query.q !== undefined && query.limit !== undefined && query.limit > 50)
      ctx.addIssue({
        code: 'too_big',
        origin: 'number',
        maximum: 50,
        inclusive: true,
        path: ['limit'],
        message: 'limit is at most 50 with q',
      });
  })
  .transform((query) => ({
    ...query,
    limit: query.limit ?? (query.q === undefined ? 30 : 20),
  }));

/** `GET /chats/{id}/media`: limit default 30, at most 60. */
export const listMediaQuerySchema = z.strictObject({
  cursor: cursorSchema(
    // `message_attachments.position` is a smallint.
    z.tuple([cursorTimeSchema, uuidSchema, z.int().min(0).max(32_767)]),
  ).optional(),
  limit: z
    .string()
    .trim()
    .min(1)
    .pipe(z.coerce.number<string>().int().min(1).max(60))
    .default(30),
});

/** Where `content` names the mentioned members, checked against both (`mentionRanges` in message.ts). */
const mentionRangesSchema = z
  .array(mentionRangeSchema.extend({ user_id: uuidSchema }))
  .max(MAX_MENTION_RANGES)
  .default([]);

/**
 * `POST /chats/{id}/messages`. The content length, the number of
 * attachments, the photo/video rules and the location's ranges and lengths
 * are the domain's (`Message.text`);
 * the paths are checked against Storage (`400 INVALID_FILE_PATH`).
 * `file_path` is unique in `message_attachments`.
 */
export const sendMessageSchema = z.strictObject({
  id: uuidV4Schema,
  content: z.string().optional(),
  /** A reply's quoted message, checked against the room (`Message.checkQuotable`). */
  reply_to_id: uuidSchema.optional(),
  /** The "Forwarded" label, set by the app (chats.md § Forward). */
  is_forwarded: z.boolean().default(false),
  /** Members of the group or session chat, checked against the room (`Message.checkMentions`). */
  mentions: z
    .array(uuidSchema)
    .max(MAX_MENTIONS)
    .refine(distinct, { message: 'mentions must be distinct' })
    .default([]),
  mention_ranges: mentionRangesSchema,
  attachments: z
    .array(
      z.strictObject({
        file_path: z.string(),
        media_type: z.enum(['photo', 'video']),
        thumbnail_path: z.string().optional(),
        duration_seconds: z.int().optional(),
        width: z.int32().positive().optional(),
        height: z.int32().positive().optional(),
      }),
    )
    .refine((attachments) => distinct(attachments.map((a) => a.file_path)), {
      message: 'attachments must have distinct file_path values',
    })
    .default([]),
  /** A shared location (chats.md § Share a location). */
  location: z
    .strictObject({
      lat: z.number(),
      lng: z.number(),
      name: z.string().optional(),
      address: z.string().optional(),
    })
    .optional(),
});

/** `PATCH /chats/{id}/messages/{message_id}`. The content rules are the domain's (`Message.edit`). */
export const editMessageSchema = z.strictObject({
  content: z.string(),
  mention_ranges: mentionRangesSchema,
});

/** `PUT /chats/{id}/pinned-message`. */
export const pinMessageSchema = z.strictObject({
  message_id: uuidSchema,
});

/** `PUT /chats/{id}/messages/{message_id}/reaction`. */
export const reactSchema = z.strictObject({
  emoji: z.enum(REACTION_EMOJIS),
});

/** `GET /chats`. */
export const listChatsResponseSchema = cursorPageSchema(chatRoomSchema);

/** `GET /chats/{id}/messages`. */
export const listMessagesResponseSchema = cursorPageSchema(messageSchema);

/** `GET /chats/{id}/media`. */
export const listMediaResponseSchema = cursorPageSchema(mediaItemSchema);

export type ListChatsQuery = z.infer<typeof listChatsQuerySchema>;
export type CreateChatBody = z.infer<typeof createChatSchema>;
export type UpdateChatBody = z.infer<typeof updateChatSchema>;
export type AddMembersBody = z.infer<typeof addMembersSchema>;
export type ListMessagesQuery = z.infer<typeof listMessagesQuerySchema>;
export type ListMediaQuery = z.infer<typeof listMediaQuerySchema>;
export type SendMessageBody = z.infer<typeof sendMessageSchema>;
export type ReactBody = z.infer<typeof reactSchema>;
export type EditMessageBody = z.infer<typeof editMessageSchema>;
export type PinMessageBody = z.infer<typeof pinMessageSchema>;
