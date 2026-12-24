import { z } from 'zod';
import { uuidSchema, userQueryTextSchema } from '../../common/validation.js';
import {
  cursorPageSchema,
  cursorSchema,
  cursorTimeSchema,
  limitSchema,
} from '../../common/pagination.js';
import { sessionSchema } from '../../sessions/http/session.presenter.js';
import { userFriendSchema, userSearchItemSchema } from './user.presenter.js';

// docs/backend/api/social.md. Request schemas are strict
// (conventions.md § Requests).

export const userIdParamSchema = uuidSchema;

/** `GET /users`. */
export const searchUsersQuerySchema = z.strictObject({
  q: userQueryTextSchema,
  cursor: cursorSchema(
    z.tuple([z.union([z.literal(0), z.literal(1)]), z.string(), uuidSchema]),
  ).optional(),
  limit: limitSchema,
});

/** `GET /users`: ProfileSummary & `mutual_friends_count`, `friendship_id`. */
export const searchUsersResponseSchema = cursorPageSchema(userSearchItemSchema);

/** `GET /users/{id}/friends`. */
export const userFriendsQuerySchema = z.strictObject({
  q: userQueryTextSchema.optional(),
  cursor: cursorSchema(
    z.tuple([
      z.union([z.literal(0), z.literal(1), z.literal(2)]),
      z.string(),
      uuidSchema,
    ]),
  ).optional(),
  limit: limitSchema,
});

/** `GET /users/{id}/friends`: ProfileSummary & `mutual_friends_count`. */
export const userFriendsResponseSchema = cursorPageSchema(userFriendSchema);

/** `GET /users/{id}/sessions`. */
export const userSessionsQuerySchema = z.strictObject({
  role: z.enum(['attended', 'hosted']),
  cursor: cursorSchema(z.tuple([cursorTimeSchema, uuidSchema])).optional(),
  limit: limitSchema,
});

/** `GET /users/{id}/sessions`: Session[], as `GET /me/sessions`. */
export const userSessionsResponseSchema = cursorPageSchema(sessionSchema);

export type SearchUsersQuery = z.infer<typeof searchUsersQuerySchema>;
export type UserFriendsQuery = z.infer<typeof userFriendsQuerySchema>;
export type UserSessionsQuery = z.infer<typeof userSessionsQuerySchema>;
