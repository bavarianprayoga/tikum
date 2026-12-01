import { presentSessionSummary } from '../../sessions/http/session.presenter.js';
import type {
  SignedUrls,
  UploadsService,
} from '../../uploads/uploads.service.js';
import { presentProfileSummary } from '../../users/http/profile-summary.presenter.js';
import type {
  ChatRoomDetailView,
  ChatRoomView,
  MessageView,
} from '../data/chat.query.js';
import { isIncomingRequest, type RequestStatus } from '../domain/chat-room.js';

/** Timestamps arrive as `Date` from columns and as strings from JSON subqueries. */
function iso(value: Date | string): string;
function iso(value: Date | string | null): string | null;
function iso(value: Date | string | null): string | null {
  return value === null ? null : new Date(value).toISOString();
}

/** [ChatRoom](docs/backend/api/objects.md#chatroom) as `viewerId` sees it. */
export function presentChatRoom(
  room: ChatRoomView,
  viewerId: string,
  uploads: UploadsService,
) {
  const requestStatus = room.request_status as RequestStatus | null;
  return {
    id: room.id,
    type: room.type,
    name: room.name,
    session: room.session && presentSessionSummary(room.session, uploads),
    other_user:
      room.other_user && presentProfileSummary(room.other_user, uploads),
    member_count: room.member_count,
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
    unread_count: room.unread_count,
    last_message:
      room.last_message_id === null
        ? null
        : {
            id: room.last_message_id,
            sender_id: room.last_message_sender_id,
            event: room.last_message_event,
            content: room.last_message_content,
            media_types: room.last_message_media_types!,
            sent_at: iso(room.last_message_sent_at!),
            unsent_at: iso(room.last_message_unsent_at),
          },
    created_at: iso(room.created_at),
  };
}

/** ChatRoom with `members` (`GET /chats/{id}`, `POST /chats/{id}/members`). */
export function presentChatRoomDetail(
  room: ChatRoomDetailView,
  viewerId: string,
  uploads: UploadsService,
) {
  return {
    ...presentChatRoom(room, viewerId, uploads),
    members: room.members.map((member) => ({
      user: presentProfileSummary(member.user, uploads),
      joined_at: iso(member.joined_at),
      last_read_at: iso(member.last_read_at),
    })),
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
) {
  const urlExpiresAt = media.expiresAt.toISOString();
  return {
    id: message.id,
    chat_room_id: message.chat_room_id,
    sender: presentProfileSummary(message.sender, uploads),
    kind: message.kind,
    event: message.event,
    subject: message.subject && presentProfileSummary(message.subject, uploads),
    content: message.content,
    sent_at: iso(message.sent_at),
    unsent_at: iso(message.unsent_at),
    attachments: message.attachments.map((attachment) => ({
      id: attachment.id,
      media_type: attachment.media_type,
      file_path: attachment.file_path,
      url: media.urls.get(attachment.file_path)!,
      url_expires_at: urlExpiresAt,
      thumbnail_path: attachment.thumbnail_path,
      thumbnail_url:
        attachment.thumbnail_path && media.urls.get(attachment.thumbnail_path)!,
      duration_seconds: attachment.duration_seconds,
      width: attachment.width,
      height: attachment.height,
    })),
  };
}
