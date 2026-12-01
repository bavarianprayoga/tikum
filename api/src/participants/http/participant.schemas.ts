import { z } from 'zod';

// docs/backend/api/participation.md. Request schemas are strict
// (conventions.md § Requests).

export const userIdParamSchema = z.uuid();

/** `PATCH /sessions/{id}/participants/{user_id}`: approve or reject. */
export const decideRequestSchema = z.strictObject({
  status: z.enum(['joined', 'rejected']),
});

/** `PUT /sessions/{id}/attendance`: `null` clears a mark. */
export const recordAttendanceSchema = z.strictObject({
  attendance: z.array(
    z.strictObject({
      user_id: z.uuid(),
      attended: z.boolean().nullable(),
    }),
  ),
});

/** `POST /sessions/{id}/invitations`: 1–20 distinct users. */
export const inviteSchema = z.strictObject({
  user_ids: z
    .array(z.uuid())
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

export type DecideRequestBody = z.infer<typeof decideRequestSchema>;
export type RecordAttendanceBody = z.infer<typeof recordAttendanceSchema>;
export type InviteBody = z.infer<typeof inviteSchema>;
export type RespondToInvitationBody = z.infer<typeof respondToInvitationSchema>;
