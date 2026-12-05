import { z } from 'zod';
import { timestampSchema } from '../../common/time.js';
import type { InvitationStatus } from '../../participants/domain/invitation.js';
import type { ParticipationStatus } from '../../participants/domain/participation.js';
import type { AreaRow } from '../../reference/data/area.repository.js';
import type { CategoryRow } from '../../reference/data/category.repository.js';
import {
  areaSchema,
  presentArea,
} from '../../reference/http/area.presenter.js';
import {
  categorySchema,
  presentCategory,
} from '../../reference/http/category.presenter.js';
import type { UploadsService } from '../../uploads/uploads.service.js';
import {
  presentProfileSummary,
  profileSummarySchema,
} from '../../users/http/profile-summary.presenter.js';
import type { SessionView } from '../data/session.query.js';
import {
  availableSlots,
  feePerPerson,
  type FeeType,
  type Privacy,
  type SessionStatus,
} from '../domain/session.js';

/** Timestamps arrive as `Date` from columns and as strings from JSON subqueries. */
function iso(value: Date | string): string;
function iso(value: Date | string | null): string | null;
function iso(value: Date | string | null): string | null {
  return value === null ? null : new Date(value).toISOString();
}

/** [SessionSummary](docs/backend/api/objects.md#sessionsummary). */
export const sessionSummarySchema = z
  .strictObject({
    id: z.uuid(),
    name: z.string().nullable(),
    status: z.enum([
      'draft',
      'open',
      'confirmed',
      'cancelled',
      'rescheduled',
      'finished',
    ]),
    category: categorySchema.nullable(),
    custom_category: z.string().nullable(),
    start_time: timestampSchema.nullable(),
    end_time: timestampSchema.nullable(),
    place_name: z.string().nullable(),
    area: areaSchema.nullable(),
    cover_photo_url: z.string().nullable(),
  })
  .meta({ id: 'SessionSummary' });

/** [Invitation](docs/backend/api/objects.md#invitation). */
export const invitationSchema = z
  .strictObject({
    id: z.uuid(),
    session_id: z.uuid(),
    source: z.enum(['reschedule', 'friend']),
    status: z.enum(['pending', 'accepted', 'declined', 'expired']),
    sent_at: timestampSchema,
    valid_until: timestampSchema,
    invited_by: profileSummarySchema.nullable(),
  })
  .meta({ id: 'Invitation' });

/** `{id, start_time}` of `rescheduled_to` and `rescheduled_from`. */
const sessionLinkSchema = z.strictObject({
  id: z.uuid(),
  start_time: timestampSchema,
});

/** [Session](docs/backend/api/objects.md#session). */
export const sessionSchema = sessionSummarySchema
  .extend({
    description: z.string().nullable(),
    cover_photo_path: z.string().nullable(),
    confirmation_deadline: timestampSchema.nullable(),
    place_id: z.string().nullable(),
    address: z.string().nullable(),
    location: z.strictObject({ lat: z.number(), lng: z.number() }).nullable(),
    location_note: z.string().nullable(),
    fee_type: z.enum(['free', 'per_person', 'split_total']).nullable(),
    fee_amount: z.int(),
    min_participants: z.int().nullable(),
    max_participants: z.int().nullable(),
    reserved_slots: z.int(),
    privacy: z.enum(['open', 'request', 'friend_only']).nullable(),
    auto_cancel: z.boolean(),
    cancel_reason: z.string().nullable(),
    rescheduled_from_id: z.uuid().nullable(),
    created_at: timestampSchema,
    updated_at: timestampSchema,
    host: profileSummarySchema.extend({
      attendance: z.strictObject({
        attended_count: z.int(),
        recorded_count: z.int(),
      }),
      hosted_count: z.int(),
    }),
    joined_count: z.int(),
    available_slots: z.int().nullable(),
    fee_per_person: z
      .strictObject({ min: z.int(), max: z.int(), current: z.int() })
      .nullable(),
    distance_km: z.number().nullable(),
    is_host: z.boolean(),
    my_participation_status: z
      .enum(['pending', 'joined', 'left', 'rejected', 'expired'])
      .nullable(),
    my_invitation: invitationSchema.nullable(),
    friends_going: z.array(profileSummarySchema),
    friends_going_count: z.int(),
    participants_preview: z.array(profileSummarySchema),
    chat_room_id: z.uuid().nullable(),
    rescheduled_to: sessionLinkSchema.nullable(),
    rescheduled_from: sessionLinkSchema.nullable(),
    replacement_changes: z.array(z.string()).nullable(),
  })
  .meta({ id: 'Session' });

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
): z.infer<typeof sessionSummarySchema> {
  return {
    id: session.id,
    name: session.name,
    status: session.status as SessionStatus,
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
): z.infer<typeof invitationSchema> {
  return {
    id: invitation.id,
    session_id: invitation.session_id,
    source: invitation.source as 'reschedule' | 'friend',
    status: invitation.status as InvitationStatus,
    sent_at: iso(invitation.sent_at),
    // Invitations are only sent to published sessions, which have a deadline.
    valid_until: iso(validUntil)!,
    invited_by: invitation.source === 'friend' ? host : null,
  };
}

/** [Session](docs/backend/api/objects.md#session). */
export function presentSession(
  session: SessionView,
  uploads: UploadsService,
): z.infer<typeof sessionSchema> {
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
    fee_type: session.fee_type as FeeType | null,
    fee_amount: session.fee_amount,
    min_participants: session.min_participants,
    max_participants: session.max_participants,
    reserved_slots: session.reserved_slots,
    privacy: session.privacy as Privacy | null,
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
    my_participation_status:
      session.my_participation_status as ParticipationStatus | null,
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
    // Only published sessions are rescheduled, so both ends have a start_time.
    rescheduled_to: session.rescheduled_to && {
      id: session.rescheduled_to.id,
      start_time: iso(session.rescheduled_to.start_time!),
    },
    rescheduled_from: session.rescheduled_from && {
      id: session.rescheduled_from.id,
      start_time: iso(session.rescheduled_from.start_time!),
    },
    replacement_changes: session.replacement_changes,
  };
}
