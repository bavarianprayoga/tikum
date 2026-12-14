import { z } from 'zod';
import { uuidSchema } from '../../common/validation.js';
import { invitationSchema } from '../../sessions/http/session.presenter.js';
import { profileSummarySchema } from '../../users/http/profile-summary.presenter.js';
import { participantSchema } from './participant.presenter.js';

// docs/backend/api/participation.md. Request schemas are strict
// (conventions.md § Requests).

export const userIdParamSchema = uuidSchema;

/**
 * `POST /sessions/{id}/leave`: `reason` is required to leave a joined
 * session and not needed to withdraw a request, so the body is optional.
 */
export const leaveSessionSchema = z
  .strictObject({
    reason: z.string().trim().min(1).max(300).optional(),
  })
  .optional();
export type LeaveSessionBody = z.infer<typeof leaveSessionSchema>;

/** `PATCH /sessions/{id}/participants/{user_id}`: approve or reject. */
export const decideRequestSchema = z.strictObject({
  status: z.enum(['joined', 'rejected']),
});

/** `PUT /sessions/{id}/attendance`: at least one entry; `null` clears a mark. */
export const recordAttendanceSchema = z.strictObject({
  attendance: z
    .array(
      z.strictObject({
        user_id: uuidSchema,
        attended: z.boolean().nullable(),
      }),
    )
    .min(1),
});

/** `POST /sessions/{id}/invitations`: 1–20 distinct users. */
export const inviteSchema = z.strictObject({
  user_ids: z
    .array(uuidSchema)
    .min(1)
    .max(20)
    .refine((ids) => new Set(ids).size === ids.length, {
      message: 'user_ids must be distinct',
    }),
});

/** `PATCH /invitations/{id}`. Statuses the table doesn't allow answer `409 INVALID_TRANSITION`. */
export const respondToInvitationSchema = z.strictObject({
  status: z.enum(['pending', 'accepted', 'declined', 'expired']),
});

/** `GET /sessions/{id}/participants`. */
export const participantsResponseSchema = z.strictObject({
  joined: z.array(participantSchema),
  requests: z.array(participantSchema),
  invited: z.array(
    z.strictObject({
      invitation: invitationSchema,
      user: profileSummarySchema,
    }),
  ),
  reserved_slots: z.int(),
  max_participants: z.int().nullable(),
  joined_count: z.int(),
});

/** `PUT /sessions/{id}/attendance`: the updated entries. */
export const attendanceResponseSchema = z.strictObject({
  items: z.array(participantSchema),
});

/** `POST /sessions/{id}/invitations`: the invitations created. */
export const invitationsResponseSchema = z.strictObject({
  items: z.array(invitationSchema),
});

export type DecideRequestBody = z.infer<typeof decideRequestSchema>;
export type RecordAttendanceBody = z.infer<typeof recordAttendanceSchema>;
export type InviteBody = z.infer<typeof inviteSchema>;
export type RespondToInvitationBody = z.infer<typeof respondToInvitationSchema>;
