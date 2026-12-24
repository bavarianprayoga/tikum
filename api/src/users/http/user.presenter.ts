import { z } from 'zod';
import { timestampSchema } from '../../common/time.js';
import {
  friendshipSchema,
  presentFriendship,
} from '../../friends/http/friendship.presenter.js';
import {
  categorySchema,
  presentCategory,
} from '../../reference/http/category.presenter.js';
import {
  presentSessionSummary,
  sessionSummarySchema,
} from '../../read-models/session-summary.js';
import type { UploadsService } from '../../uploads/uploads.service.js';
import type { ProfileView, UserSearchView } from '../data/user.query.js';
import { canSeeFriends, type FriendsVisibility } from '../domain/profile.js';
import {
  presentProfileSummary,
  profileSummarySchema,
  type ProfileSummaryRow,
} from '../../read-models/profile-summary.js';

/** An item of `GET /users/{id}/friends`: a ProfileSummary and `mutual_friends_count`. */
export const userFriendSchema = profileSummarySchema.extend({
  mutual_friends_count: z.int(),
});

/** An item of `GET /users`: also the friendship or request to answer or end from the list. */
export const userSearchItemSchema = userFriendSchema.extend({
  friendship_id: z.uuid().nullable(),
});

/** [Profile](docs/backend/api/objects.md#profile). */
export const profileSchema = profileSummarySchema
  .extend({
    interests: z.array(categorySchema),
    hosted_count: z.int(),
    attended_count: z.int(),
    attendance_recorded_count: z.int(),
    friends_count: z.int(),
    mutual_friends_count: z.int(),
    mutual_friends: z.array(profileSummarySchema),
    friendship: friendshipSchema.nullable(),
    is_blocked: z.boolean(),
    can_see_friends: z.boolean(),
    hosting_soon: z.array(sessionSummarySchema),
    created_at: timestampSchema,
  })
  .meta({ id: 'Profile' });

/** An item of `GET /users/{id}/friends`. */
export function presentUserFriend(
  user: ProfileSummaryRow & { mutual_friends_count: number },
  uploads: UploadsService,
): z.infer<typeof userFriendSchema> {
  return {
    ...presentProfileSummary(user, uploads),
    mutual_friends_count: user.mutual_friends_count,
  };
}

/** An item of `GET /users`. */
export function presentUserSearchItem(
  user: UserSearchView,
  uploads: UploadsService,
): z.infer<typeof userSearchItemSchema> {
  return {
    ...presentUserFriend(user, uploads),
    friendship_id: user.friendship_id,
  };
}

/** [Profile](docs/backend/api/objects.md#profile) as `viewerId` sees it. */
export function presentProfile(
  profile: ProfileView,
  viewerId: string,
  uploads: UploadsService,
): z.infer<typeof profileSchema> {
  const summary = presentProfileSummary(profile, uploads);
  const blocked = profile.relationship === 'blocked';
  return {
    ...summary,
    interests: profile.interests.map(presentCategory),
    hosted_count: profile.hosted_count,
    attended_count: profile.attended_count,
    attendance_recorded_count: profile.attendance_recorded_count,
    // An aggregate subquery: one row, never null.
    friends_count: profile.friends_count!,
    mutual_friends_count: profile.mutual_friends_count,
    mutual_friends: profile.mutual_friends.map((m) =>
      presentProfileSummary(m, uploads),
    ),
    // The other person of the friendship is this profile.
    friendship:
      profile.friendship &&
      presentFriendship(profile.friendship, viewerId, profile, uploads),
    is_blocked: blocked,
    can_see_friends: canSeeFriends(
      profile.friends_visibility as FriendsVisibility,
      {
        isSelf: profile.id === viewerId,
        isFriend: summary.is_friend,
        blocked,
      },
    ),
    hosting_soon: profile.hosting_soon.map((s) =>
      presentSessionSummary(s, uploads),
    ),
    created_at: profile.created_at.toISOString(),
  };
}
