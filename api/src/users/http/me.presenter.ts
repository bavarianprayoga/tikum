import { z } from 'zod';
import type { AuthUser } from '../../auth/auth.decorators.js';
import { timestampSchema } from '../../common/time.js';
import { districtSchema } from '../../reference/http/area.presenter.js';
import {
  categorySchema,
  presentCategory,
} from '../../reference/http/category.presenter.js';
import type { UploadsService } from '../../uploads/uploads.service.js';
import type { MeView } from '../data/me.query.js';
import type { NotificationSetting } from '../../notifications/domain/notification-setting.js';
import type {
  FriendsVisibility,
  LastSeenVisibility,
  MessagePermission,
} from '../domain/profile.js';

/** [Me](docs/backend/api/objects.md#me). */
export const meSchema = z
  .strictObject({
    id: z.uuid(),
    username: z.string(),
    name: z.string(),
    email: z.string(),
    photo_path: z.string().nullable(),
    photo_url: z.string().nullable(),
    home_district: districtSchema.nullable(),
    message_permission: z.enum(['everyone', 'friends', 'nobody']),
    friends_visibility: z.enum(['everyone', 'friends', 'nobody']),
    last_seen_visibility: z.enum(['everyone', 'friends', 'nobody']),
    interests: z.array(categorySchema),
    created_at: timestampSchema,
    hosted_count: z.int(),
    attended_count: z.int(),
    attendance_recorded_count: z.int(),
    friends_count: z.int(),
    unread_notification_count: z.int(),
    unread_chat_count: z.int(),
    message_request_count: z.int(),
  })
  .meta({ id: 'Me' });

/** `GET` / `PUT /me/notification-settings` (me.md § Notification settings). */
export const notificationSettingsResponseSchema = z.strictObject({
  items: z.array(
    z.strictObject({
      type: z.enum([
        'session_updates',
        'reminders',
        'invitations',
        'messages',
        'recommendations',
      ]),
      is_enabled: z.boolean(),
    }),
  ),
});

/** [Me](docs/backend/api/objects.md#me). `email` comes from the token. */
export function presentMe(
  me: MeView,
  user: AuthUser,
  uploads: UploadsService,
): z.infer<typeof meSchema> {
  return {
    id: me.id,
    username: me.username,
    name: me.name,
    email: user.email,
    photo_path: me.photo_path,
    photo_url: me.photo_path ? uploads.avatarUrl(me.photo_path) : null,
    home_district: me.home_district && {
      code: me.home_district.code,
      name: me.home_district.name,
      city: me.home_district.city,
      city_label: me.home_district.city_label,
    },
    message_permission: me.message_permission as MessagePermission,
    friends_visibility: me.friends_visibility as FriendsVisibility,
    last_seen_visibility: me.last_seen_visibility as LastSeenVisibility,
    interests: me.interests.map(presentCategory),
    created_at: me.created_at.toISOString(),
    hosted_count: me.hosted_count,
    attended_count: me.attended_count,
    attendance_recorded_count: me.attendance_recorded_count,
    // Aggregate subqueries: one row, never null.
    friends_count: me.friends_count!,
    unread_notification_count: me.unread_notification_count!,
    unread_chat_count: me.unread_chat_count!,
    message_request_count: me.message_request_count!,
  };
}

/** `GET` / `PUT /me/notification-settings`. */
export function presentNotificationSettings(
  settings: readonly NotificationSetting[],
): z.infer<typeof notificationSettingsResponseSchema> {
  return {
    items: settings.map((s) => ({
      type: s.type,
      is_enabled: s.isEnabled,
    })),
  };
}
