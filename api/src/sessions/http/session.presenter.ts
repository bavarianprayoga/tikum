import type { AreaRow } from '../../reference/data/area.repository.js';
import type { CategoryRow } from '../../reference/data/category.repository.js';
import { presentArea } from '../../reference/http/area.presenter.js';
import { presentCategory } from '../../reference/http/category.presenter.js';
import type { UploadsService } from '../../uploads/uploads.service.js';
import { presentProfileSummary } from '../../users/http/profile-summary.presenter.js';
import type { SessionView } from '../data/session.query.js';
import {
  availableSlots,
  feePerPerson,
  type FeeType,
} from '../domain/session.js';

/** Timestamps arrive as `Date` from columns and as strings from JSON subqueries. */
function iso(value: Date | string | null): string | null {
  return value === null ? null : new Date(value).toISOString();
}

export interface SessionSummaryRow {
  id: string;
  name: string | null;
  status: string;
  category: CategoryRow | null;
  custom_category: string | null;
  start_time: Date | string | null;
  end_time: Date | string | null;
  place_name: string | null;
  area: AreaRow | null;
  cover_photo_path: string | null;
}

/** [SessionSummary](docs/backend/api/objects.md#sessionsummary): a session embedded in notifications, chats and profiles. */
export function presentSessionSummary(
  session: SessionSummaryRow,
  uploads: UploadsService,
) {
  return {
    id: session.id,
    name: session.name,
    status: session.status,
    category: session.category && presentCategory(session.category),
    custom_category: session.custom_category,
    start_time: iso(session.start_time),
    end_time: iso(session.end_time),
    place_name: session.place_name,
    area: session.area && presentArea(session.area),
    cover_photo_url: session.cover_photo_path
      ? uploads.coverUrl(session.cover_photo_path)
      : null,
  };
}

export interface InvitationRow {
  id: string;
  session_id: string;
  source: string;
  status: string;
  sent_at: Date | string;
}

/**
 * [Invitation](docs/backend/api/objects.md#invitation). `validUntil` is the
 * session's `confirmation_deadline`, and `host` the presented host, who sends
 * friend invitations; reschedule invitations have no sender.
 */
export function presentInvitation(
  invitation: InvitationRow,
  validUntil: Date | string | null,
  host: ReturnType<typeof presentProfileSummary>,
) {
  return {
    id: invitation.id,
    session_id: invitation.session_id,
    source: invitation.source,
    status: invitation.status,
    sent_at: iso(invitation.sent_at),
    valid_until: iso(validUntil),
    invited_by: invitation.source === 'friend' ? host : null,
  };
}

/** [Session](docs/backend/api/objects.md#session). */
export function presentSession(session: SessionView, uploads: UploadsService) {
  const host = presentProfileSummary(session.host!, uploads);
  const counts = {
    feeType: session.fee_type as FeeType | null,
    feeAmount: session.fee_amount,
    minParticipants: session.min_participants,
    maxParticipants: session.max_participants,
    joinedCount: session.joined_count!,
    reservedSlots: session.reserved_slots,
  };
  const invitation = session.my_invitation;
  return {
    ...presentSessionSummary(session, uploads),
    description: session.description,
    cover_photo_path: session.cover_photo_path,
    confirmation_deadline: iso(session.confirmation_deadline),
    place_id: session.place_id,
    address: session.address,
    location:
      session.lat === null || session.lng === null
        ? null
        : { lat: session.lat, lng: session.lng },
    location_note: session.location_note,
    fee_type: session.fee_type,
    fee_amount: session.fee_amount,
    min_participants: session.min_participants,
    max_participants: session.max_participants,
    reserved_slots: session.reserved_slots,
    privacy: session.privacy,
    auto_cancel: session.auto_cancel,
    cancel_reason: session.cancel_reason,
    rescheduled_from_id: session.rescheduled_from_id,
    created_at: iso(session.created_at),
    updated_at: iso(session.updated_at),
    host: {
      ...host,
      attendance: {
        attended_count: session.host!.attended_count,
        recorded_count: session.host!.recorded_count,
      },
      hosted_count: session.host!.hosted_count,
    },

    joined_count: counts.joinedCount,
    available_slots: availableSlots(counts),
    fee_per_person: feePerPerson(counts),
    distance_km: session.distance_km,
    is_host: session.is_host,
    my_participation_status: session.my_participation_status,
    my_invitation:
      invitation &&
      presentInvitation(invitation, session.confirmation_deadline, host),
    friends_going: session.friends_going.map((p) =>
      presentProfileSummary(p, uploads),
    ),
    friends_going_count: session.friends_going_count!,
    participants_preview: session.participants_preview.map((p) =>
      presentProfileSummary(p, uploads),
    ),
    chat_room_id: session.chat_room_id,
    rescheduled_to: session.rescheduled_to && {
      id: session.rescheduled_to.id,
      start_time: iso(session.rescheduled_to.start_time),
    },
    rescheduled_from: session.rescheduled_from && {
      id: session.rescheduled_from.id,
      start_time: iso(session.rescheduled_from.start_time),
    },
    replacement_changes: session.replacement_changes,
  };
}
