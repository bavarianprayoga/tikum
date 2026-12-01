import type { Language } from '../../users/domain/profile.js';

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
  | { type: 'session_cancelled'; by: 'host' | 'under_minimum' }
  | { type: 'request_expired' }
  | { type: 'under_minimum' }
  | {
      type: 'session_reminder';
      kind: 'deadline_3h' | 'start_24h' | 'start_1h';
    }
  | { type: 'join_request' }
  | { type: 'participant_joined' }
  | { type: 'participant_left' }
  | { type: 'request_approved' }
  | { type: 'request_rejected' }
  | { type: 'price_changed'; fee: number }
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

export type NoticeEvent = SessionEvent | FriendEvent;

export type Notice =
  | (SessionEvent & {
      session: NoticeSession;
      /** The user whose action caused it (the host, a participant), `null` for a job's transition. */
      actorId: string | null;
    })
  | (FriendEvent & {
      /** The requester, or the user who accepted. */
      actorId: string;
    });

export interface Recipient {
  id: string;
  language: Language;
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
const DATE = {
  en: new Intl.DateTimeFormat('en-GB', {
    timeZone: TIME_ZONE,
    weekday: 'short',
    day: 'numeric',
    month: 'short',
  }),
  id: new Intl.DateTimeFormat('id-ID', {
    timeZone: TIME_ZONE,
    weekday: 'short',
    day: 'numeric',
    month: 'short',
  }),
};
const TIME = {
  en: new Intl.DateTimeFormat('en-GB', {
    timeZone: TIME_ZONE,
    hour: '2-digit',
    minute: '2-digit',
    hourCycle: 'h23',
  }),
  id: new Intl.DateTimeFormat('id-ID', {
    timeZone: TIME_ZONE,
    hour: '2-digit',
    minute: '2-digit',
    hourCycle: 'h23',
  }),
};

const NUMBER = {
  en: new Intl.NumberFormat('en-GB', { maximumFractionDigits: 1 }),
  id: new Intl.NumberFormat('id-ID', { maximumFractionDigits: 1 }),
};

/**
 * A rupiah amount the short way (notifications.md § Content templates):
 * "Rp500", "Rp62.5k" / "Rp62,5 rb", "Rp1.2M" / "Rp1,2 jt". Thousands and
 * millions keep one decimal, rounded up, so the text never shows less than
 * the share (conventions.md § Money).
 */
function rupiah(amount: number, language: Language): string {
  const format = NUMBER[language];
  if (amount < 1000) return `Rp${format.format(amount)}`;
  const hundreds = Math.ceil(amount / 100);
  if (hundreds < 10_000) {
    const thousands = format.format(hundreds / 10);
    return language === 'en' ? `Rp${thousands}k` : `Rp${thousands} rb`;
  }
  const millions = format.format(Math.ceil(amount / 100_000) / 10);
  return language === 'en' ? `Rp${millions}M` : `Rp${millions} jt`;
}

/** "Sun 15 Nov at 19:00" / "Min, 15 Nov pukul 19.00", in Asia/Jakarta (conventions.md § Time). */
function when(instant: Date, language: Language): string {
  const date = DATE[language].format(instant);
  const time = TIME[language].format(instant);
  return language === 'en' ? `${date} at ${time}` : `${date} pukul ${time}`;
}

/**
 * Renders `content` in the recipient's language (docs/backend/notifications.md
 * § Content templates). The text is written once and isn't re-rendered when
 * the recipient changes language.
 */
function render(
  notice: Notice,
  recipient: Recipient,
  actorName: string | null,
): string {
  const en = recipient.language === 'en';
  if (notice.type === 'friend_request')
    return en
      ? `${actorName} sent you a friend request.`
      : `${actorName} ingin berteman denganmu.`;
  if (notice.type === 'friend_accepted')
    return en
      ? `${actorName} accepted your friend request.`
      : `${actorName} menerima permintaan pertemananmu.`;
  const { session: s } = notice;
  const at = (instant: Date) => when(instant, recipient.language);
  switch (notice.type) {
    case 'session_updated':
      if (notice.change === 'edited')
        return en
          ? `The host updated ${s.name}.`
          : `Host memperbarui ${s.name}.`;
      return en
        ? `${s.name} is confirmed for ${at(s.startTime)}.`
        : `${s.name} sudah dikonfirmasi untuk ${at(s.startTime)}.`;
    case 'session_cancelled':
      if (notice.by === 'host')
        return en
          ? `The host cancelled ${s.name}.`
          : `Host membatalkan ${s.name}.`;
      return en
        ? `${s.name} was cancelled because it didn't reach ${s.minParticipants} participants.`
        : `${s.name} dibatalkan karena tidak mencapai minimal ${s.minParticipants} peserta.`;
    case 'request_expired':
      return en
        ? `Your request to join ${s.name} expired.`
        : `Permintaanmu untuk bergabung ke ${s.name} kedaluwarsa.`;
    case 'under_minimum':
      return en
        ? `${s.name} has ${s.filled} of ${s.minParticipants} minimum participants. Reschedule or cancel it.`
        : `${s.name} baru ${s.filled} dari minimal ${s.minParticipants} peserta. Jadwalkan ulang atau batalkan.`;
    case 'session_reminder':
      switch (notice.kind) {
        case 'deadline_3h':
          if (recipient.id === s.hostId)
            return en
              ? `${s.name} has ${s.filled} of ${s.minParticipants} minimum participants. The deadline is ${at(s.confirmationDeadline)}.`
              : `${s.name} sudah ${s.filled} dari minimal ${s.minParticipants} peserta. Batas konfirmasinya ${at(s.confirmationDeadline)}.`;
          return en
            ? `You can leave ${s.name} until ${at(s.confirmationDeadline)}.`
            : `Kamu masih bisa keluar dari ${s.name} sampai ${at(s.confirmationDeadline)}.`;
        case 'start_24h':
          return en
            ? `${s.name} starts ${at(s.startTime)}.`
            : `${s.name} dimulai ${at(s.startTime)}.`;
        case 'start_1h': {
          const time = TIME[recipient.language].format(s.startTime);
          return en
            ? `${s.name} starts at ${time} at ${s.placeName}.`
            : `${s.name} dimulai pukul ${time} di ${s.placeName}.`;
        }
      }
    case 'join_request':
      return en
        ? `${actorName} asked to join ${s.name}.`
        : `${actorName} ingin bergabung ke ${s.name}.`;
    case 'participant_joined':
      return en
        ? `${actorName} joined ${s.name}.`
        : `${actorName} bergabung ke ${s.name}.`;
    case 'participant_left':
      return en
        ? `${actorName} left ${s.name}.`
        : `${actorName} keluar dari ${s.name}.`;
    case 'request_approved':
      return en
        ? `Your request to join ${s.name} was approved.`
        : `Permintaanmu untuk bergabung ke ${s.name} disetujui.`;
    case 'request_rejected':
      return en
        ? `Your request to join ${s.name} was declined.`
        : `Permintaanmu untuk bergabung ke ${s.name} ditolak.`;
    case 'price_changed': {
      const fee = rupiah(notice.fee, recipient.language);
      return en
        ? `${s.name} now costs ${fee} per person.`
        : `${s.name} sekarang ${fee} per orang.`;
    }
    case 'invitation': {
      if (notice.source === 'friend')
        return en
          ? `${actorName} invited you to ${s.name}.`
          : `${actorName} mengundangmu ke ${s.name}.`;
      // "Rescheduled" only when the start moved (design decision 6.2).
      const { replaced } = notice;
      if (replaced.startTime.getTime() !== s.startTime.getTime())
        return en
          ? `${actorName} rescheduled ${replaced.name} to ${at(s.startTime)}.`
          : `${actorName} menjadwalkan ulang ${replaced.name} ke ${at(s.startTime)}.`;
      return en
        ? `${actorName} replaced ${replaced.name} with a new session.`
        : `${actorName} mengganti ${replaced.name} dengan sesi baru.`;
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
      content: render(notice, recipient, actorName),
    }));
  }
}
