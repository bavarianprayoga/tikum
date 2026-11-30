import { presentFriendship } from '../../friends/http/friendship.presenter.js';
import { presentCategory } from '../../reference/http/category.presenter.js';
import { presentSessionSummary } from '../../sessions/http/session.presenter.js';
import type { UploadsService } from '../../uploads/uploads.service.js';
import type { ProfileView, UserSearchView } from '../data/user.query.js';
import { presentProfileSummary } from './profile-summary.presenter.js';

/** An item of `GET /users`: a ProfileSummary and `mutual_friends_count`. */
export function presentUserSearchItem(
  user: UserSearchView,
  uploads: UploadsService,
) {
  return {
    ...presentProfileSummary(user, uploads),
    mutual_friends_count: user.mutual_friends_count,
  };
}

/** [Profile](docs/backend/api/objects.md#profile) as `viewerId` sees it. */
export function presentProfile(
  profile: ProfileView,
  viewerId: string,
  uploads: UploadsService,
) {
  const summary = presentProfileSummary(profile, uploads);
  return {
    ...summary,
    interests: profile.interests.map(presentCategory),
    hosted_count: profile.hosted_count,
    attended_count: profile.attended_count,
    attendance_recorded_count: profile.attendance_recorded_count,
    friends_count: profile.friends_count,
    mutual_friends_count: profile.mutual_friends_count,
    // The other person of the friendship is this profile.
    friendship:
      profile.friendship &&
      presentFriendship(profile.friendship, viewerId, profile, uploads),
    is_blocked: profile.is_blocked,
    hosting_soon: profile.hosting_soon.map((s) =>
      presentSessionSummary(s, uploads),
    ),
    created_at: profile.created_at.toISOString(),
  };
}
