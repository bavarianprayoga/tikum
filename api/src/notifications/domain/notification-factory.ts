import { JAKARTA_DATE, JAKARTA_TIME } from '../../common/time.js';

/** The published session a notice is about, as the templates render it. */
export interface NoticeSession {
  id: string;
  startTime: Date;
}

/** What happened to a session. */
type SessionEvent =
  | {
      type:
        | 'session_updated'
        | 'price_changed'
        | 'session_cancelled'
        | 'request_approved'
        | 'request_rejected'
        | 'request_expired'
        | 'under_minimum'
        | 'join_request'
        | 'participant_joined'
        | 'session_recommended'
        | 'invitation';
    }
  | {
      type: 'session_reminder';
      kind:
        'deadline_3h' | 'start_72h' | 'start_24h' | 'start_1h' | 'attendance';
    }
  /** `reason`: the participant's, `null` when their account was deleted. */
  | { type: 'participant_left'; reason: string | null };

/** A friend request and its acceptance (social.md § POST /friends): no session. */
type FriendEvent = { type: 'friend_request' } | { type: 'friend_accepted' };

/** An account notice of the System tab (notifications.md § Types): no session, no actor. */
type SystemEvent =
  | { type: 'password_changed' }
  | { type: 'report_reviewed' }
  | {
      type: 'account_warning';
      /** The phrase for the report's `reason` (social.md § Reviewing reports). */
      reason: string;
    }
  | { type: 'terms_updated' };

export type NoticeEvent = SessionEvent | FriendEvent | SystemEvent;

export type Notice =
  | (SessionEvent & {
      session: NoticeSession;
      /** The user whose action caused it (the host, a participant), `null` for a job's transition. */
      actorId: string | null;
    })
  | (FriendEvent & {
      /** The requester, or the user who accepted. */
      actorId: string;
    })
  | (SystemEvent & { actorId: null });

/** The columns of a notice's `notifications` rows, the same for every recipient. */
export interface NewNotification {
  session_id: string | null;
  actor_id: string | null;
  type: NoticeEvent['type'];
  content: string;
}

/**
 * What follows the actor's name in the templates that start with it, as a
 * regular expression. A deleted account's name is replaced up to there
 * (me.md § DELETE /me). "rescheduled" and "replaced" are in invitations sent
 * before every invitation read the same.
 */
export const AFTER_ACTOR = {
  friend_request: 'sent you',
  friend_accepted: 'accepted your',
  join_request: 'asked to join',
  participant_joined: 'joined',
  participant_left: 'left',
  invitation: '(?:invited you|rescheduled|replaced)',
} satisfies Partial<Record<NoticeEvent['type'], string>>;

/**
 * Renders `content` (docs/backend/notifications.md § Content templates): one
 * sentence that names the event. The session page shows the rest. The text is
 * written once, when the row is created.
 */
function render(notice: Notice, actorName: string | null): string {
  switch (notice.type) {
    case 'session_updated':
    case 'price_changed':
      return 'The session was updated.';
    case 'session_cancelled':
      return 'The session was cancelled.';
    case 'request_approved':
      return 'Your request was approved.';
    case 'request_rejected':
    case 'request_expired':
      return "Your request wasn't accepted.";
    case 'under_minimum':
      return 'Not enough participants yet.';
    case 'session_reminder':
      switch (notice.kind) {
        case 'deadline_3h':
          return 'Not enough participants yet.';
        case 'start_72h':
        case 'start_24h':
        case 'start_1h': {
          const { startTime } = notice.session;
          return `Starts ${JAKARTA_DATE.format(startTime)} at ${JAKARTA_TIME.format(startTime)}.`;
        }
        case 'attendance':
          return 'Mark who came.';
      }
    case 'session_recommended':
      return 'New session near you.';
    case 'invitation':
      return `${actorName} invited you.`;
    case 'join_request':
      return `${actorName} asked to join.`;
    case 'participant_joined':
      return `${actorName} joined.`;
    case 'participant_left':
      if (notice.reason === null) return `${actorName} left.`;
      return `${actorName} left. Reason: ${notice.reason}`;
    case 'friend_request':
      return `${actorName} sent you a friend request.`;
    case 'friend_accepted':
      return `${actorName} accepted your friend request.`;
    case 'password_changed':
      return "You're signed out on your other devices.";
    case 'report_reviewed':
      return "We've reviewed your report.";
    case 'account_warning':
      return `You got a warning for ${notice.reason}.`;
    case 'terms_updated':
      return 'Tap to read what changed.';
  }
}

/**
 * Builds `notifications` rows from a notice (docs/backend/architecture.md §
 * Side effects). `actorName` is the actor's display name; `null` unless the
 * type is in `AFTER_ACTOR`.
 */
export class NotificationFactory {
  build(notice: Notice, actorName: string | null): NewNotification {
    return {
      session_id: 'session' in notice ? notice.session.id : null,
      actor_id: notice.actorId,
      type: notice.type,
      content: render(notice, actorName),
    };
  }
}
