import { z } from 'zod';
import {
  cursorPageSchema,
  cursorSchema,
  limitSchema,
} from '../../common/pagination.js';
import { MAX_MENTIONS, REACTION_EMOJIS } from '../domain/message.js';
import { chatRoomSchema, messageSchema } from './chat.presenter.js';

// docs/backend/api/chats.md. Request schemas are strict
// (conventions.md § Requests).

export const chatIdParamSchema = z.uuid();
export const messageIdParamSchema = z.uuid();

const distinct = (ids: string[]) => new Set(ids).size === ids.length;

/** 1–49 distinct users: a group has at most 50 members with its creator. */
const userIds = (field: string) =>
  z
    .array(z.uuid())
    .min(1)
    .max(49)
    .refine(distinct, { message: `${field} must be distinct` });

const groupName = z.string().trim().min(1).max(50);

/** `GET /chats`. A cursor only continues the list it came from. */
export const listChatsQuerySchema = z
  .strictObject({
    filter: z.enum(['active', 'archived', 'requests']).default('active'),
    cursor: cursorSchema(
      z.tuple([
        z.enum(['active', 'archived', 'requests']),
        z.iso.datetime(),
        z.uuid(),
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
  z.strictObject({ type: z.literal('direct'), user_id: z.uuid() }),
  z.strictObject({
    type: z.literal('group'),
    name: groupName,
    member_ids: userIds('member_ids'),
  }),
]);

/** `PATCH /chats/{id}`: any combination. */
export const updateChatSchema = z.strictObject({
  request_status: z.enum(['accepted', 'declined']).optional(),
  is_muted: z.boolean().optional(),
  name: groupName.optional(),
});

/** `POST /chats/{id}/members`. */
export const addMembersSchema = z.strictObject({
  user_ids: userIds('user_ids'),
});

/** `GET /chats/{id}/messages`: `before` or `after`, not both. */
export const listMessagesQuerySchema = z
  .strictObject({
    before: z.uuid().optional(),
    after: z.uuid().optional(),
    limit: z
      .string()
      .trim()
      .min(1)
      .pipe(z.coerce.number<string>().int().min(1).max(100))
      .default(30),
  })
  .superRefine((query, ctx) => {
    if (query.before && query.after)
      ctx.addIssue({
        code: 'custom',
        path: ['after'],
        message: 'before and after are mutually exclusive',
      });
  });

/**
 * `POST /chats/{id}/messages`. The content length, the number of
 * attachments and the photo/video rules are the domain's (`Message.text`);
 * the paths are checked against Storage (`400 INVALID_FILE_PATH`).
 * `file_path` is unique in `message_attachments`.
 */
export const sendMessageSchema = z.strictObject({
  id: z.uuidv4(),
  content: z.string().optional(),
  /** A reply's quoted message, checked against the room (`Message.checkQuotable`). */
  reply_to_id: z.uuid().optional(),
  /** The "Forwarded" label, set by the app (chats.md § Forward). */
  is_forwarded: z.boolean().default(false),
  /** Members of the group or session chat, checked against the room (`Message.checkMentions`). */
  mentions: z
    .array(z.uuid())
    .max(MAX_MENTIONS)
    .refine(distinct, { message: 'mentions must be distinct' })
    .default([]),
  attachments: z
    .array(
      z.strictObject({
        file_path: z.string(),
        media_type: z.enum(['photo', 'video']),
        thumbnail_path: z.string().optional(),
        duration_seconds: z.int().optional(),
        width: z.int().positive().optional(),
        height: z.int().positive().optional(),
      }),
    )
    .refine((attachments) => distinct(attachments.map((a) => a.file_path)), {
      message: 'attachments must have distinct file_path values',
    })
    .default([]),
});

/** `PATCH /chats/{id}/messages/{message_id}`. The content rules are the domain's (`Message.edit`). */
export const editMessageSchema = z.strictObject({
  content: z.string(),
});

/** `PUT /chats/{id}/pinned-message`. */
export const pinMessageSchema = z.strictObject({
  message_id: z.uuid(),
});

/** `PUT /chats/{id}/messages/{message_id}/reaction`. */
export const reactSchema = z.strictObject({
  emoji: z.enum(REACTION_EMOJIS),
});

/** `GET /chats`. */
export const listChatsResponseSchema = cursorPageSchema(chatRoomSchema);

/** `GET /chats/{id}/messages`. */
export const listMessagesResponseSchema = cursorPageSchema(messageSchema);

export type ListChatsQuery = z.infer<typeof listChatsQuerySchema>;
export type CreateChatBody = z.infer<typeof createChatSchema>;
export type UpdateChatBody = z.infer<typeof updateChatSchema>;
export type AddMembersBody = z.infer<typeof addMembersSchema>;
export type ListMessagesQuery = z.infer<typeof listMessagesQuerySchema>;
export type SendMessageBody = z.infer<typeof sendMessageSchema>;
export type ReactBody = z.infer<typeof reactSchema>;
export type EditMessageBody = z.infer<typeof editMessageSchema>;
export type PinMessageBody = z.infer<typeof pinMessageSchema>;
