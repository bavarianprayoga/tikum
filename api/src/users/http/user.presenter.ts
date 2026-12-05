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
} from '../../sessions/http/session.presenter.js';
import type { UploadsService } from '../../uploads/uploads.service.js';
import type { ProfileView, UserSearchView } from '../data/user.query.js';
import {
  presentProfileSummary,
  profileSummarySchema,
} from './profile-summary.presenter.js';

/** An item of `GET /users`: a ProfileSummary and `mutual_friends_count`. */
export const userSearchItemSchema = profileSummarySchema.extend({
  mutual_friends_count: z.int(),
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
    friendship: friendshipSchema.nullable(),
    is_blocked: z.boolean(),
    hosting_soon: z.array(sessionSummarySchema),
    created_at: timestampSchema,
  })
  .meta({ id: 'Profile' });

/** An item of `GET /users`: a ProfileSummary and `mutual_friends_count`. */
export function presentUserSearchItem(
  user: UserSearchView,
  uploads: UploadsService,
): z.infer<typeof userSearchItemSchema> {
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
): z.infer<typeof profileSchema> {
  const summary = presentProfileSummary(profile, uploads);
  return {
    ...summary,
    interests: profile.interests.map(presentCategory),
    hosted_count: profile.hosted_count,
    attended_count: profile.attended_count,
    attendance_recorded_count: profile.attendance_recorded_count,
    // An aggregate subquery: one row, never null.
    friends_count: profile.friends_count!,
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
