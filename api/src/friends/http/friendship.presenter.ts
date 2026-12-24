import { z } from 'zod';
import { timestampSchema } from '../../common/time.js';
import {
  presentSessionSummary,
  sessionSummarySchema,
} from '../../read-models/session-summary.js';
import type { UploadsService } from '../../uploads/uploads.service.js';
import {
  presentProfileSummary,
  profileSummarySchema,
  type ProfileSummaryRow,
} from '../../read-models/profile-summary.js';
import type {
  FriendsListItem,
  FriendshipView,
  SuggestionView,
} from '../data/friendship.query.js';
import { direction, type FriendshipStatus } from '../domain/friendship.js';

export interface FriendshipRow {
  id: string;
  status: string;
  requester_id: string;
  /** A `Date` from a column, a string from a JSON subquery. */
  created_at: Date | string;
}

/** [Friendship](docs/backend/api/objects.md#friendship) without `next_session`. */
export const friendshipSchema = z
  .strictObject({
    id: z.uuid(),
    status: z.enum(['pending', 'accepted']),
    direction: z.enum(['incoming', 'outgoing']),
    user: profileSummarySchema,
    created_at: timestampSchema,
  })
  .meta({ id: 'Friendship' });

/** An item of `GET /friends`: `next_session` only on the accepted list. */
export const friendsListItemSchema = z.union([
  friendshipSchema.extend({
    next_session: sessionSummarySchema.nullable(),
  }),
  friendshipSchema,
]);

/** An item of `GET /users/suggestions` (social.md § GET /users/suggestions). */
export const suggestionSchema = z.strictObject({
  user: profileSummarySchema,
  shared_session_count: z.int(),
  last_shared_session: sessionSummarySchema,
});

/**
 * [Friendship](docs/backend/api/objects.md#friendship) without
 * `next_session`: the row as `viewerId` sees it, with `user` the other
 * person.
 */
export function presentFriendship(
  friendship: FriendshipRow,
  viewerId: string,
  user: ProfileSummaryRow,
  uploads: UploadsService,
): z.infer<typeof friendshipSchema> {
  return {
    id: friendship.id,
    status: friendship.status as FriendshipStatus,
    direction: direction(friendship.requester_id, viewerId),
    user: presentProfileSummary(user, uploads),
    created_at: new Date(friendship.created_at).toISOString(),
  };
}

const otherUser = (view: FriendshipView): ProfileSummaryRow => ({
  id: view.user_id,
  username: view.username,
  name: view.name,
  photo_path: view.photo_path,
  relationship: view.relationship,
});

/** The Friendship of `POST` and `PATCH /friends`. */
export function presentFriendshipView(
  view: FriendshipView,
  viewerId: string,
  uploads: UploadsService,
): z.infer<typeof friendshipSchema> {
  return presentFriendship(view, viewerId, otherUser(view), uploads);
}

/** An item of `GET /friends`: `next_session` only on the accepted list. */
export function presentFriendsListItem(
  item: FriendsListItem,
  viewerId: string,
  withNextSession: boolean,
  uploads: UploadsService,
): z.infer<typeof friendsListItemSchema> {
  const friendship = presentFriendship(
    item,
    viewerId,
    otherUser(item),
    uploads,
  );
  if (!withNextSession) return friendship;
  return {
    ...friendship,
    next_session:
      item.next_session && presentSessionSummary(item.next_session, uploads),
  };
}

/** An item of `GET /users/suggestions`. */
export function presentSuggestion(
  suggestion: SuggestionView,
  uploads: UploadsService,
): z.infer<typeof suggestionSchema> {
  return {
    // Suggestions leave out anyone with a friendship, request or block.
    user: presentProfileSummary(
      { ...suggestion, relationship: 'none' },
      uploads,
    ),
    shared_session_count: suggestion.shared_session_count,
    last_shared_session: presentSessionSummary(
      suggestion.last_shared_session,
      uploads,
    ),
  };
}
