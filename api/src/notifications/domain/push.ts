import type { MediaType } from '../../uploads/domain/upload.js';
import type { NotificationType as SettingsType } from './notification-setting.js';
import type { NotificationType } from './notification.js';

/**
 * One FCM message to one device (docs/backend/notifications.md § Message
 * format). `channelId` is the settings type: the app creates one Android
 * channel per settings type.
 */
export interface PushMessage {
  token: string;
  title: string;
  body: string;
  /** String values only (FCM). */
  data: Record<string, string>;
  channelId: SettingsType;
  /** Replaces the older tray entry with the same tag; `null` for none. */
  tag: string | null;
  priority: 'high' | 'normal';
}

/**
 * Port to Firebase Cloud Messaging (docs/backend/architecture.md § Layers).
 * An abstract class so it doubles as the injection token.
 */
export abstract class PushSender {
  /**
   * Sends one message per entry and returns, in the same order, each one's
   * FCM error code (`messaging/…`), or `null` when FCM accepted it. Throws
   * when the request as a whole fails.
   */
  abstract sendEach(
    messages: readonly PushMessage[],
  ): Promise<(PushErrorCode | null)[]>;
}

/**
 * What each code the Admin SDK gives a failed message asks for
 * (notifications.md § Delivery). Every code is listed: `FirebasePushSender`
 * doesn't compile with one that isn't.
 *
 * - `unregister`: the token is deleted (FCM: error codes, manage tokens).
 * - `retry`: the job fails, so pg-boss retries it. Internal errors, an
 *   unavailable server, the quota errors (FCM's `QUOTA_EXCEEDED`, which the
 *   Admin SDK reports as one of the two rate codes), and the codes the Admin
 *   SDK reports for a message whose request got no response. Those are the
 *   `app/network-…` ones, `messaging/unknown-error` once the HTTP/2 session
 *   has an error, and `app/invalid-credential` when Google's token server
 *   can't be reached. A revoked key gives the last one too: the retries then
 *   fail as well, and Sentry has the error.
 * - `report`: a retry wouldn't help.
 */
const OUTCOMES = {
  'messaging/registration-token-not-registered': 'unregister',
  'messaging/invalid-registration-token': 'unregister',
  'messaging/internal-error': 'retry',
  'messaging/server-unavailable': 'retry',
  'messaging/message-rate-exceeded': 'retry',
  'messaging/device-message-rate-exceeded': 'retry',
  'messaging/unknown-error': 'retry',
  'app/network-error': 'retry',
  'app/network-timeout': 'retry',
  'app/invalid-credential': 'retry',
  'messaging/invalid-argument': 'report',
  'messaging/invalid-recipient': 'report',
  'messaging/invalid-payload': 'report',
  'messaging/invalid-data-payload-key': 'report',
  'messaging/payload-size-limit-exceeded': 'report',
  'messaging/invalid-options': 'report',
  'messaging/installation-id-not-registered': 'report',
  'messaging/mismatched-credential': 'report',
  'messaging/invalid-package-name': 'report',
  'messaging/topics-message-rate-exceeded': 'report',
  'messaging/topics-subscription-rate-exceeded': 'report',
  'messaging/third-party-auth-error': 'report',
  'messaging/too-many-topics': 'report',
  'messaging/authentication-error': 'report',
  'app/app-deleted': 'report',
  'app/duplicate-app': 'report',
  'app/invalid-argument': 'report',
  'app/internal-error': 'report',
  'app/invalid-app-name': 'report',
  'app/invalid-app-options': 'report',
  'app/no-app': 'report',
  'app/unable-to-parse-response': 'report',
} as const;

/** `messaging/…` or `app/…`. */
export type PushErrorCode = keyof typeof OUTCOMES;

/**
 * What a send's codes ask for: the tokens to delete, the first transient
 * code, if any, and the codes in neither list, which a retry wouldn't help.
 */
export function sendOutcome(
  messages: readonly PushMessage[],
  codes: readonly (PushErrorCode | null)[],
): { unregistered: string[]; transient: string | null; other: string[] } {
  const asks = codes.map((code) => code && OUTCOMES[code]);
  return {
    unregistered: messages
      .filter((_, i) => asks[i] === 'unregister')
      .map((m) => m.token),
    transient: codes.find((_, i) => asks[i] === 'retry') ?? null,
    other: [
      ...new Set(
        codes.filter(
          (code, i) =>
            code !== null && asks[i] !== 'unregister' && asks[i] !== 'retry',
        ),
      ),
    ] as string[],
  };
}

/**
 * The settings type of each type that is pushed (notifications.md § Types,
 * "Push: yes"). Joins and leaves and the reserved System types aren't.
 */
const PUSHED: Partial<Record<NotificationType, SettingsType>> = {
  join_request: 'session_updates',
  request_approved: 'session_updates',
  request_rejected: 'session_updates',
  request_expired: 'session_updates',
  session_updated: 'session_updates',
  price_changed: 'session_updates',
  session_cancelled: 'session_updates',
  under_minimum: 'session_updates',
  invitation: 'invitations',
  session_reminder: 'reminders',
  session_recommended: 'recommendations',
  friend_request: 'invitations',
  friend_accepted: 'invitations',
};

/** The types the recipient has to act on ("Needs action" in § Types): pushed with `high` priority. */
const NEEDS_ACTION = new Set<NotificationType>([
  'join_request',
  'under_minimum',
  'invitation',
  'friend_request',
]);

/** The settings type whose `push` toggle controls the type, or `null` when the type isn't pushed. */
export function pushSettingsType(type: NotificationType): SettingsType | null {
  return PUSHED[type] ?? null;
}

/** A stored notification, as delivery reads it. */
export interface DeliveredNotification {
  id: string;
  type: NotificationType;
  content: string;
  sentAt: Date;
  session: { id: string; name: string; endTime: Date } | null;
}

/**
 * The messages of a pushed notification, one per token (notifications.md §
 * Message format): titled with the session's name, or "Tikum" without a
 * session, the row's `content` as the body. The only reminder sent at or
 * after the end asks the host to mark attendance (jobs.md §
 * session-reminder); its `session_end_time` tells the app so.
 */
export function notificationMessages(
  notification: DeliveredNotification,
  tokens: readonly string[],
): PushMessage[] {
  const { id, type, content, sentAt, session } = notification;
  const attendance =
    type === 'session_reminder' && session && sentAt >= session.endTime;
  return tokens.map((token) => ({
    token,
    title: session ? session.name : 'Tikum',
    body: content,
    data: {
      type,
      notification_id: id,
      ...(session && { session_id: session.id }),
      ...(attendance && { session_end_time: session.endTime.toISOString() }),
    },
    channelId: PUSHED[type]!,
    tag: session ? `session:${session.id}` : null,
    priority: NEEDS_ACTION.has(type) ? 'high' : 'normal',
  }));
}

/**
 * The longest chat `body`, in UTF-8 bytes. FCM rejects a payload over 4096
 * bytes (`messaging/invalid-argument`, dropped without a push); 1000 leaves
 * room for the title, `data` and the Android options.
 */
export const MAX_BODY_BYTES = 1000;

const GRAPHEMES = new Intl.Segmenter(undefined, { granularity: 'grapheme' });
const ELLIPSIS = '…';

/** `text` within `MAX_BODY_BYTES`, cut on a grapheme boundary (never inside an emoji) and ended with "…". */
export function clipBody(text: string): string {
  if (Buffer.byteLength(text) <= MAX_BODY_BYTES) return text;
  const room = MAX_BODY_BYTES - Buffer.byteLength(ELLIPSIS);
  let clipped = '';
  let bytes = 0;
  for (const { segment } of GRAPHEMES.segment(text)) {
    bytes += Buffer.byteLength(segment);
    if (bytes > room) break;
    clipped += segment;
  }
  return clipped + ELLIPSIS;
}

/** A text message, as `chat-message-push` reads it. */
export interface PushedChatMessage {
  id: string;
  roomId: string;
  roomType: 'session' | 'direct' | 'group';
  /** The session's or the group's name; `null` for a direct room. */
  roomName: string | null;
  senderName: string;
  content: string | null;
  /** A shared location's name, when the message is one. */
  location: { name: string | null } | null;
  mediaTypes: MediaType[];
  /** The first message of a pending message request. */
  opensRequest: boolean;
}

/**
 * "Photo", "Video", "3 photos", "2 videos" or "4 items", as the app's
 * `mediaSummary` reads it; empty for none.
 */
function mediaSummary(mediaTypes: readonly string[]): string {
  if (mediaTypes.length === 0) return '';
  const photos = mediaTypes.filter((type) => type === 'photo').length;
  const videos = mediaTypes.length - photos;
  if (mediaTypes.length === 1) return photos === 1 ? 'Photo' : 'Video';
  if (videos === 0) return `${photos} photos`;
  if (photos === 0) return `${videos} videos`;
  return `${mediaTypes.length} items`;
}

/**
 * The messages of a chat message, one per token (notifications.md § Chat
 * messages): titled with the room's name or, in a direct room, the sender's;
 * the body names the sender outside direct rooms.
 */
export function chatMessages(
  message: PushedChatMessage,
  tokens: readonly string[],
): PushMessage[] {
  const { id, roomId, roomType, roomName, senderName, location, mediaTypes } =
    message;
  let text: string;
  if (message.content !== null) text = message.content;
  else if (location) text = `📍 ${location.name ?? 'Location'}`;
  else text = mediaSummary(mediaTypes);
  let body: string;
  if (message.opensRequest) body = `${senderName} wants to send you a message`;
  else if (roomType === 'direct') body = text;
  else body = `${senderName}: ${text}`;
  return tokens.map((token) => ({
    token,
    title: roomType === 'direct' ? senderName : roomName!,
    body: clipBody(body),
    data: { type: 'message', chat_room_id: roomId, message_id: id },
    channelId: 'messages',
    tag: `chat:${roomId}`,
    priority: 'high',
  }));
}
