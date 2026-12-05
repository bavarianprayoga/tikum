import { z } from 'zod';
import {
  cursorPageSchema,
  cursorSchema,
  limitSchema,
} from '../../common/pagination.js';
import { userSearchItemSchema } from './user.presenter.js';

// docs/backend/api/social.md. Request schemas are strict
// (conventions.md § Requests).

/** A name or username to match: trimmed, one leading `@` ignored, then at least 2 characters. */
export const userQueryTextSchema = z
  .string()
  .trim()
  .transform((q) => q.replace(/^@/, ''))
  .pipe(z.string().min(2));

export const userIdParamSchema = z.uuid();

/** `GET /users`. */
export const searchUsersQuerySchema = z.strictObject({
  q: userQueryTextSchema,
  cursor: cursorSchema(
    z.tuple([z.union([z.literal(0), z.literal(1)]), z.string(), z.uuid()]),
  ).optional(),
  limit: limitSchema,
});

/** `GET /users`: ProfileSummary & `mutual_friends_count`. */
export const searchUsersResponseSchema = cursorPageSchema(userSearchItemSchema);

export type SearchUsersQuery = z.infer<typeof searchUsersQuerySchema>;
