import { presentSessionSummary } from '../../sessions/http/session.presenter.js';
import type { UploadsService } from '../../uploads/uploads.service.js';
import {
  presentProfileSummary,
  type ProfileSummaryRow,
} from '../../users/http/profile-summary.presenter.js';
import type {
  FriendsListItem,
  FriendshipView,
  SuggestionView,
} from '../data/friendship.query.js';
import { direction } from '../domain/friendship.js';

export interface FriendshipRow {
  id: string;
  status: string;
  requester_id: string;
  /** A `Date` from a column, a string from a JSON subquery. */
  created_at: Date | string;
}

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
) {
  return {
    id: friendship.id,
    status: friendship.status,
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
  is_friend: view.is_friend,
});

/** The Friendship of `POST` and `PATCH /friends`. */
export function presentFriendshipView(
  view: FriendshipView,
  viewerId: string,
  uploads: UploadsService,
) {
  return presentFriendship(view, viewerId, otherUser(view), uploads);
}

/** An item of `GET /friends`: `next_session` only on the accepted list. */
export function presentFriendsListItem(
  item: FriendsListItem,
  viewerId: string,
  withNextSession: boolean,
  uploads: UploadsService,
) {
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
) {
  return {
    user: presentProfileSummary(suggestion, uploads),
    shared_session_count: suggestion.shared_session_count,
    last_shared_session: presentSessionSummary(
      suggestion.last_shared_session,
      uploads,
    ),
  };
}
