import { z } from 'zod';
import { uuidSchema } from '../../common/validation.js';
import {
  cursorPageSchema,
  cursorSchema,
  cursorTimeSchema,
  limitSchema,
} from '../../common/pagination.js';
import { blockSchema } from './safety.presenter.js';

// docs/backend/api/social.md. Request schemas are strict
// (conventions.md § Requests).

export const blockedUserIdParamSchema = uuidSchema;

/** `GET /blocks`. */
export const listBlocksQuerySchema = z.strictObject({
  cursor: cursorSchema(z.tuple([cursorTimeSchema, uuidSchema])).optional(),
  limit: limitSchema,
});

/** `POST /blocks`. */
export const blockUserSchema = z.strictObject({ user_id: uuidSchema });

const TARGETS = ['message_id', 'session_id', 'user_id'] as const;

/**
 * `POST /reports`: exactly one target, `hide_session` only on a session
 * report and `block_user` only on a user report. The reason codes per
 * target are the domain's rule (`Report.file`).
 */
export const createReportSchema = z
  .strictObject({
    message_id: uuidSchema.optional(),
    session_id: uuidSchema.optional(),
    user_id: uuidSchema.optional(),
    reason: z.string(),
    details: z.string().trim().min(1).max(500).optional(),
    hide_session: z.boolean().default(false),
    block_user: z.boolean().default(false),
  })
  .superRefine((body, ctx) => {
    const given = TARGETS.filter((key) => body[key] !== undefined);
    if (given.length !== 1)
      ctx.addIssue({
        code: 'custom',
        path: given.length > 1 ? [given[1]] : [],
        message: 'Exactly one of message_id, session_id or user_id is required',
      });
    if (body.hide_session && body.session_id === undefined)
      ctx.addIssue({
        code: 'custom',
        path: ['hide_session'],
        message: 'hide_session is only allowed on session reports',
      });
    if (body.block_user && body.user_id === undefined)
      ctx.addIssue({
        code: 'custom',
        path: ['block_user'],
        message: 'block_user is only allowed on user reports',
      });
  });

/** `GET /blocks`. */
export const listBlocksResponseSchema = cursorPageSchema(blockSchema);

export type ListBlocksQuery = z.infer<typeof listBlocksQuerySchema>;
export type BlockUserBody = z.infer<typeof blockUserSchema>;
export type CreateReportBody = z.infer<typeof createReportSchema>;
