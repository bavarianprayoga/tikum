import { z } from 'zod';
import { iso, timestampSchema } from '../../common/time.js';
import {
  presentSessionSummary,
  sessionSummarySchema,
} from '../../read-models/session-summary.js';
import type {
  SignedUrls,
  UploadsService,
} from '../../uploads/uploads.service.js';
import {
  presentProfileSummary,
  profileSummarySchema,
} from '../../read-models/profile-summary.js';
import type {
  ChatRoomDetailView,
  ChatRoomView,
  MediaView,
  MessageView,
} from '../data/chat.query.js';
import {
  isIncomingRequest,
  type ChatRoomType,
  type RequestStatus,
} from '../domain/chat-room.js';
import {
  REACTION_EMOJIS,
  type MessageKind,
  type ReactionEmoji,
} from '../domain/message.js';
import { type MediaType } from '../../uploads/domain/upload.js';

const mediaTypeSchema = z.enum(['photo', 'video']);

/** A shared location of [Message](docs/backend/api/objects.md#message), also on its previews. */
const locationSchema = z.strictObject({
  lat: z.number(),
  lng: z.number(),
  name: z.string().nullable(),
  address: z.string().nullable(),
});

/** An attachment of [Message](docs/backend/api/objects.md#message), with its signed URLs. */
const attachmentSchema = z.strictObject({
  id: z.uuid(),
  media_type: mediaTypeSchema,
  file_path: z.string(),
  url: z.string(),
  url_expires_at: timestampSchema,
  thumbnail_path: z.string().nullable(),
  thumbnail_url: z.string().nullable(),
  duration_seconds: z.int().nullable(),
  width: z.int().nullable(),
  height: z.int().nullable(),
});

/** [ChatRoom](docs/backend/api/objects.md#chatroom). */
export const chatRoomSchema = z
  .strictObject({
    id: z.uuid(),
    type: z.enum(['session', 'direct', 'group']),
    name: z.string().nullable(),
    session: sessionSummarySchema.nullable(),
    other_user: profileSummarySchema.nullable(),
    member_count: z.int(),
    members_preview: z.array(profileSummarySchema),
    request_status: z.enum(['pending', 'accepted', 'declined']).nullable(),
    is_incoming_request: z.boolean(),
    is_archived: z.boolean(),
    is_muted: z.boolean(),
    is_pinned: z.boolean(),
    is_archived_for_me: z.boolean(),
    unread_count: z.int(),
    last_message: z
      .strictObject({
        id: z.uuid(),
        sender_id: z.uuid(),
        sender_name: z.string().nullable(),
        event: z.string().nullable(),
        subject_name: z.string().nullable(),
        content: z.string().nullable(),
        location: locationSchema.nullable(),
        media_types: z.array(mediaTypeSchema),
        sent_at: timestampSchema,
        unsent_at: timestampSchema.nullable(),
        is_removed: z.boolean(),
      })
      .nullable(),
    created_at: timestampSchema,
  })
  .meta({ id: 'ChatRoom' });

/** ChatRoom with `members`, `other_last_seen_at`, `pinned_message` and `is_host` (`GET /chats/{id}`, `POST /chats/{id}/members`). */
export const chatRoomDetailSchema = chatRoomSchema.extend({
  members: z.array(
    z.strictObject({
      user: profileSummarySchema,
      joined_at: timestampSchema,
      last_read_at: timestampSchema.nullable(),
    }),
  ),
  other_last_seen_at: timestampSchema.nullable(),
  pinned_message: z
    .strictObject({
      id: z.uuid(),
      sender: profileSummarySchema,
      content: z.string().nullable(),
      location: locationSchema.nullable(),
      media_types: z.array(mediaTypeSchema),
      sent_at: timestampSchema,
    })
    .nullable(),
  is_host: z.boolean(),
});

/** One "@Name" in a message's `content` (chats.md § Mentions). */
export const mentionRangeSchema = z.strictObject({
  user_id: z.uuid(),
  start: z.int().min(0),
  length: z.int().min(2),
});

/** [Message](docs/backend/api/objects.md#message). */
export const messageSchema = z
  .strictObject({
    id: z.uuid(),
    chat_room_id: z.uuid(),
    sender: profileSummarySchema,
    kind: z.enum(['text', 'system']),
    event: z.string().nullable(),
    subject: profileSummarySchema.nullable(),
    content: z.string().nullable(),
    location: locationSchema.nullable(),
    is_forwarded: z.boolean(),
    mentions: z.array(profileSummarySchema),
    mention_ranges: z.array(mentionRangeSchema),
    reply_to: z
      .strictObject({
        id: z.uuid(),
        sender: profileSummarySchema,
        content: z.string().nullable(),
        location: locationSchema.nullable(),
        media_types: z.array(mediaTypeSchema),
        unsent_at: timestampSchema.nullable(),
        is_removed: z.boolean(),
      })
      .nullable(),
    reactions: z.array(
      z.strictObject({
        emoji: z.enum(REACTION_EMOJIS),
        users: z.array(profileSummarySchema),
      }),
    ),
    sent_at: timestampSchema,
    edited_at: timestampSchema.nullable(),
    unsent_at: timestampSchema.nullable(),
    is_removed: z.boolean(),
    attachments: z.array(attachmentSchema),
  })
  .meta({ id: 'Message' });

/** An item of `GET /chats/{id}/media` (chats.md § GET /chats/{id}/media). */
export const mediaItemSchema = z.strictObject({
  message_id: z.uuid(),
  sent_at: timestampSchema,
  sender: profileSummarySchema,
  attachment: attachmentSchema,
});

/** [ChatRoom](docs/backend/api/objects.md#chatroom) as `viewerId` sees it. */
export function presentChatRoom(
  room: ChatRoomView,
  viewerId: string,
  uploads: UploadsService,
): z.infer<typeof chatRoomSchema> {
  const requestStatus = room.request_status as RequestStatus | null;
  return {
    id: room.id,
    type: room.type as ChatRoomType,
    name: room.name,
    session: room.session && presentSessionSummary(room.session, uploads),
    other_user:
      room.other_user && presentProfileSummary(room.other_user, uploads),
    // An aggregate subquery: one row, never null.
    member_count: room.member_count!,
    members_preview: room.members_preview.map((u) =>
      presentProfileSummary(u, uploads),
    ),
    request_status: requestStatus,
    is_incoming_request: isIncomingRequest(
      requestStatus,
      room.created_by,
      viewerId,
    ),
    is_archived: room.is_archived,
    is_muted: room.is_muted,
    is_pinned: room.is_pinned,
    is_archived_for_me: room.is_archived_for_me,
    unread_count: room.unread_count,
    last_message:
      room.last_message_id === null
        ? null
        : {
            id: room.last_message_id,
            sender_id: room.last_message_sender_id!,
            sender_name: room.last_message_sender_name,
            event: room.last_message_event,
            subject_name: room.last_message_subject_name,
            content: room.last_message_content,
            location: room.last_message_location,
            media_types: room.last_message_media_types! as MediaType[],
            sent_at: iso(room.last_message_sent_at!),
            unsent_at: iso(room.last_message_unsent_at),
            is_removed: room.last_message_is_removed!,
          },
    created_at: iso(room.created_at),
  };
}

/** ChatRoom with `members`, `other_last_seen_at`, `pinned_message` and `is_host` (`GET /chats/{id}`, `POST /chats/{id}/members`). */
export function presentChatRoomDetail(
  room: ChatRoomDetailView,
  viewerId: string,
  uploads: UploadsService,
): z.infer<typeof chatRoomDetailSchema> {
  return {
    ...presentChatRoom(room, viewerId, uploads),
    members: room.members.map((member) => ({
      user: presentProfileSummary(member.user, uploads),
      joined_at: iso(member.joined_at),
      last_read_at: iso(member.last_read_at),
    })),
    other_last_seen_at: iso(room.other_last_seen_at),
    pinned_message: room.pinned_message && {
      id: room.pinned_message.id,
      sender: presentProfileSummary(room.pinned_message.sender, uploads),
      content: room.pinned_message.content,
      location: room.pinned_message.location,
      media_types: room.pinned_message.media_types as MediaType[],
      sent_at: iso(room.pinned_message.sent_at),
    },
    is_host: room.is_host,
  };
}

/**
 * Reactions by emoji (objects.md § Message): the most chosen first, ties
 * by the earliest reaction; each emoji's users in the order they reacted.
 * `rows` come oldest first.
 */
export function groupReactions<U>(
  rows: { emoji: string; user: U }[],
): { emoji: ReactionEmoji; users: U[] }[] {
  const groups = new Map<string, U[]>();
  for (const row of rows) {
    const users = groups.get(row.emoji);
    if (users) users.push(row.user);
    else groups.set(row.emoji, [row.user]);
  }
  // A stable sort keeps the first-reacted order among equal counts.
  return [...groups]
    .map(([emoji, users]) => ({ emoji: emoji as ReactionEmoji, users }))
    .sort((a, b) => b.users.length - a.users.length);
}

/** An attachment with its URLs from `media`, the response's batch of signed URLs. */
function presentAttachment(
  attachment: MessageView['attachments'][number],
  media: SignedUrls,
): z.infer<typeof attachmentSchema> {
  return {
    id: attachment.id,
    media_type: attachment.media_type as MediaType,
    file_path: attachment.file_path,
    url: media.urls.get(attachment.file_path)!,
    url_expires_at: media.expiresAt.toISOString(),
    thumbnail_path: attachment.thumbnail_path,
    thumbnail_url:
      attachment.thumbnail_path && media.urls.get(attachment.thumbnail_path)!,
    duration_seconds: attachment.duration_seconds,
    width: attachment.width,
    height: attachment.height,
  };
}

/**
 * [Message](docs/backend/api/objects.md#message). `media` holds the signed
 * URLs of the response's attachments, from one batched call.
 */
export function presentMessage(
  message: MessageView,
  uploads: UploadsService,
  media: SignedUrls,
): z.infer<typeof messageSchema> {
  return {
    id: message.id,
    chat_room_id: message.chat_room_id,
    sender: presentProfileSummary(message.sender, uploads),
    kind: message.kind as MessageKind,
    event: message.event,
    subject: message.subject && presentProfileSummary(message.subject, uploads),
    content: message.content,
    location: message.location,
    is_forwarded: message.is_forwarded,
    mentions: message.mentions.map((u) => presentProfileSummary(u, uploads)),
    mention_ranges: message.mention_ranges,
    reply_to: message.reply_to && {
      id: message.reply_to.id,
      sender: presentProfileSummary(message.reply_to.sender, uploads),
      content: message.reply_to.content,
      location: message.reply_to.location,
      media_types: message.reply_to.media_types as MediaType[],
      unsent_at: iso(message.reply_to.unsent_at),
      is_removed: message.reply_to.is_removed,
    },
    reactions: groupReactions(message.reactions).map((group) => ({
      emoji: group.emoji,
      users: group.users.map((u) => presentProfileSummary(u, uploads)),
    })),
    sent_at: iso(message.sent_at),
    edited_at: iso(message.edited_at),
    unsent_at: iso(message.unsent_at),
    is_removed: message.is_removed,
    attachments: message.attachments.map((attachment) =>
      presentAttachment(attachment, media),
    ),
  };
}

/** An item of `GET /chats/{id}/media`, its URLs from `media`. */
export function presentMediaItem(
  item: MediaView,
  uploads: UploadsService,
  media: SignedUrls,
): z.infer<typeof mediaItemSchema> {
  return {
    message_id: item.message_id,
    sent_at: iso(item.sent_at),
    sender: presentProfileSummary(item.sender, uploads),
    attachment: presentAttachment(item, media),
  };
}
