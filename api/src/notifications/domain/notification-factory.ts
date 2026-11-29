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

/** What happened, which picks the type and the template. */
export type NoticeEvent =
  | { type: 'session_updated'; change: 'edited' | 'confirmed' }
  | { type: 'session_cancelled'; by: 'host' | 'under_minimum' }
  | { type: 'request_expired' }
  | { type: 'under_minimum' }
  | {
      type: 'session_reminder';
      kind: 'deadline_3h' | 'start_24h' | 'start_1h';
    };

export type Notice = NoticeEvent & {
  session: NoticeSession;
  /** The host for a host's action, `null` for a job's transition. */
  actorId: string | null;
};

export interface Recipient {
  id: string;
  language: Language;
}

/** A `notifications` row to insert. */
export interface NewNotification {
  user_id: string;
  session_id: string;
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
function render(notice: Notice, recipient: Recipient): string {
  const { session: s } = notice;
  const en = recipient.language === 'en';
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
  }
}

/** Builds `notifications` rows from a notice (docs/backend/architecture.md § Side effects). */
export class NotificationFactory {
  build(notice: Notice, recipients: readonly Recipient[]): NewNotification[] {
    return recipients.map((recipient) => ({
      user_id: recipient.id,
      session_id: notice.session.id,
      actor_id: notice.actorId,
      type: notice.type,
      content: render(notice, recipient),
    }));
  }
}
