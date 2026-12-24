import { z } from 'zod';
import { uuidSchema, userQueryTextSchema } from '../../common/validation.js';
import {
  cursorPageSchema,
  cursorSchema,
  cursorTimeSchema,
  limitSchema,
} from '../../common/pagination.js';
import {
  friendsListItemSchema,
  suggestionSchema,
} from './friendship.presenter.js';

// docs/backend/api/social.md. Request schemas are strict
// (conventions.md § Requests).

export const friendshipIdParamSchema = uuidSchema;

/** `GET /friends`. A cursor only continues the list it came from. */
export const listFriendsQuerySchema = z
  .strictObject({
    status: z.enum(['accepted', 'incoming', 'outgoing']).default('accepted'),
    q: userQueryTextSchema.optional(),
    cursor: cursorSchema(
      z.union([
        z.tuple([z.literal('accepted'), z.string(), uuidSchema]),
        z.tuple([
          z.enum(['incoming', 'outgoing']),
          cursorTimeSchema,
          uuidSchema,
        ]),
      ]),
    ).optional(),
    limit: limitSchema,
  })
  .superRefine((query, ctx) => {
    if (query.cursor && query.cursor[0] !== query.status)
      ctx.addIssue({
        code: 'custom',
        path: ['cursor'],
        message: 'cursor is not a valid cursor',
      });
  });

/** `GET /users/suggestions`: `limit` only, no cursor. */
export const suggestionsQuerySchema = z.strictObject({ limit: limitSchema });

/** `POST /friends`. */
export const sendFriendRequestSchema = z.strictObject({ user_id: uuidSchema });

/** `PATCH /friends/{id}`: accepting is the only change. */
export const acceptFriendRequestSchema = z.strictObject({
  status: z.literal('accepted'),
});

/** `DELETE /friends/{id}`: `status=pending` ends a request only. */
export const removeFriendQuerySchema = z.strictObject({
  status: z.literal('pending').optional(),
});

/** `GET /friends`. */
export const listFriendsResponseSchema = cursorPageSchema(
  friendsListItemSchema,
);

/** `GET /users/suggestions`. */
export const suggestionsResponseSchema = z.strictObject({
  items: z.array(suggestionSchema),
});

export type ListFriendsQuery = z.infer<typeof listFriendsQuerySchema>;
export type RemoveFriendQuery = z.infer<typeof removeFriendQuerySchema>;
export type SuggestionsQuery = z.infer<typeof suggestionsQuerySchema>;
export type SendFriendRequestBody = z.infer<typeof sendFriendRequestSchema>;
