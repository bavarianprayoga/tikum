/** A published session's details, as the session templates render them. */
export interface NoticeSession {
  id: string;
  hostId: string;
  name: string;
  startTime: Date;
  confirmationDeadline: Date;
  placeName: string;
  minParticipants: number;
  /** `joined_count + reserved_slots`, the count against the minimum. */
  filled: number;
}

/** What happened to a session, which picks the type and the template. */
export type SessionEvent =
  | { type: 'session_updated'; change: 'edited' | 'confirmed' }
  | { type: 'session_cancelled'; by: 'host' | 'under_minimum' | 'removed' }
  | { type: 'request_expired' }
  | { type: 'under_minimum' }
  | {
      type: 'session_reminder';
      kind:
        'deadline_3h' | 'start_72h' | 'start_24h' | 'start_1h' | 'attendance';
    }
  | { type: 'join_request' }
  | { type: 'participant_joined' }
  /** `reason`: the participant's, `null` when their account was deleted. */
  | { type: 'participant_left'; reason: string | null }
  | { type: 'request_approved' }
  | { type: 'request_rejected' }
  | { type: 'price_changed'; fee: number }
  | { type: 'session_recommended' }
  | { type: 'invitation'; source: 'friend' }
  | {
      type: 'invitation';
      source: 'reschedule';
      /** The session the invitee had joined, which `session` replaces. */
      replaced: { name: string; startTime: Date };
    };

/** A friend request and its acceptance (social.md § POST /friends): no session. */
export type FriendEvent =
  { type: 'friend_request' } | { type: 'friend_accepted' };

/** An account notice of the System tab (notifications.md § Types): no session, no actor. */
export type SystemEvent =
  | { type: 'password_changed' }
  | { type: 'report_reviewed' }
  | {
      type: 'account_warning';
      /** What was reported: a message or a session (by name) was removed. */
      target:
        | { type: 'message' }
        | { type: 'session'; name: string }
        | {
            type: 'user';
          };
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

export interface Recipient {
  id: string;
}

/** A `notifications` row to insert. */
export interface NewNotification {
  user_id: string;
  session_id: string | null;
  actor_id: string | null;
  type: NoticeEvent['type'];
  content: string;
}

const TIME_ZONE = 'Asia/Jakarta';
const DATE = new Intl.DateTimeFormat('en-GB', {
  timeZone: TIME_ZONE,
  weekday: 'short',
  day: 'numeric',
  month: 'short',
});
const TIME = new Intl.DateTimeFormat('en-GB', {
  timeZone: TIME_ZONE,
  hour: '2-digit',
  minute: '2-digit',
  hourCycle: 'h23',
});

const NUMBER = new Intl.NumberFormat('en-GB', { maximumFractionDigits: 1 });

/**
 * A rupiah amount the short way (notifications.md § Content templates):
 * "Rp500", "Rp62.5k", "Rp1.2jt" (juta, as the app writes it: "M" reads as
 * miliar). Thousands and millions keep one decimal, rounded up, so the text
 * never shows less than the share (conventions.md § Money).
 */
function rupiah(amount: number): string {
  if (amount < 1000) return `Rp${NUMBER.format(amount)}`;
  const hundreds = Math.ceil(amount / 100);
  if (hundreds < 10_000) return `Rp${NUMBER.format(hundreds / 10)}k`;
  return `Rp${NUMBER.format(Math.ceil(amount / 100_000) / 10)}jt`;
}

/**
 * What follows the actor's name in the templates that start with it, as a
 * regular expression. A deleted account's name is replaced up to there
 * (me.md § DELETE /me).
 */
export const AFTER_ACTOR = {
  friend_request: 'sent you',
  friend_accepted: 'accepted your',
  join_request: 'asked to join',
  participant_joined: 'joined',
  participant_left: 'left',
  invitation: '(?:invited you to|rescheduled|replaced)',
} satisfies Partial<Record<NoticeEvent['type'], string>>;

/** "Sun 15 Nov at 19:00", in Asia/Jakarta (conventions.md § Time). */
function at(instant: Date): string {
  return `${DATE.format(instant)} at ${TIME.format(instant)}`;
}

/**
 * Renders `content` (docs/backend/notifications.md § Content templates). The
 * text is written once, when the row is created.
 */
function render(notice: Notice, actorName: string | null): string {
  if (notice.type === 'friend_request')
    return `${actorName} sent you a friend request.`;
  if (notice.type === 'friend_accepted')
    return `${actorName} accepted your friend request.`;
  if (notice.type === 'password_changed')
    return "You're signed out on your other devices.";
  if (notice.type === 'report_reviewed') return "We've reviewed your report.";
  if (notice.type === 'account_warning')
    switch (notice.target.type) {
      case 'message':
        return `We removed your message for ${notice.reason}.`;
      case 'session':
        return `We removed ${notice.target.name} for ${notice.reason}.`;
      case 'user':
        return `You were reported for ${notice.reason}.`;
    }
  if (notice.type === 'terms_updated') return 'Tap to read what changed.';
  const { session: s } = notice;
  switch (notice.type) {
    case 'session_updated':
      if (notice.change === 'edited') return `The host updated ${s.name}.`;
      return `${s.name} is confirmed for ${at(s.startTime)}.`;
    case 'session_cancelled':
      if (notice.by === 'host') return `The host cancelled ${s.name}.`;
      if (notice.by === 'removed') return `Tikum removed ${s.name}.`;
      return `${s.name} was cancelled because it didn't reach ${s.minParticipants} participants.`;
    case 'request_expired':
      return `Your request to join ${s.name} expired.`;
    case 'under_minimum':
      return `${s.name} has ${s.filled} of ${s.minParticipants} minimum participants. Reschedule or cancel it.`;
    case 'session_reminder':
      switch (notice.kind) {
        case 'deadline_3h':
          return `${s.name} has ${s.filled} of ${s.minParticipants} minimum participants. The deadline is ${at(s.confirmationDeadline)}.`;
        case 'start_72h':
        case 'start_24h':
          return `${s.name} starts ${at(s.startTime)}.`;
        case 'start_1h': {
          const time = TIME.format(s.startTime);
          return `${s.name} starts at ${time} at ${s.placeName}.`;
        }
        case 'attendance':
          return `Mark who came to ${s.name}.`;
      }
    case 'join_request':
      return `${actorName} asked to join ${s.name}.`;
    case 'participant_joined':
      return `${actorName} joined ${s.name}.`;
    case 'participant_left':
      if (notice.reason === null) return `${actorName} left ${s.name}.`;
      return `${actorName} left ${s.name}. Reason: ${notice.reason}`;
    case 'request_approved':
      return `Your request to join ${s.name} was approved.`;
    case 'request_rejected':
      return `Your request to join ${s.name} was declined.`;
    case 'price_changed': {
      const fee = rupiah(notice.fee);
      return `${s.name} now costs ${fee} per person.`;
    }
    case 'session_recommended':
      return `New near you: ${s.name}, ${at(s.startTime)} at ${s.placeName}.`;
    case 'invitation': {
      if (notice.source === 'friend')
        return `${actorName} invited you to ${s.name}.`;
      // "Rescheduled" only when the start moved (app-structure.md § Rescheduled or replaced).
      const { replaced } = notice;
      if (replaced.startTime.getTime() !== s.startTime.getTime())
        return `${actorName} rescheduled ${replaced.name} to ${at(s.startTime)}.`;
      return `${actorName} replaced ${replaced.name} with a new session.`;
    }
  }
}

/**
 * Builds `notifications` rows from a notice (docs/backend/architecture.md §
 * Side effects). `actorName` is the actor's display name, which the
 * participation templates name; `null` without an actor.
 */
export class NotificationFactory {
  build(
    notice: Notice,
    recipients: readonly Recipient[],
    actorName: string | null,
  ): NewNotification[] {
    return recipients.map((recipient) => ({
      user_id: recipient.id,
      session_id: 'session' in notice ? notice.session.id : null,
      actor_id: notice.actorId,
      type: notice.type,
      content: render(notice, actorName),
    }));
  }
}
