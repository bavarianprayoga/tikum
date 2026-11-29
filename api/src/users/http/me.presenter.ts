import type { AuthUser } from '../../auth/auth.decorators.js';
import { presentCategory } from '../../reference/http/category.presenter.js';
import type { UploadsService } from '../../uploads/uploads.service.js';
import type { MeView } from '../data/me.query.js';
import type { NotificationSetting } from '../domain/notification-setting.js';

/** [Me](docs/backend/api/objects.md#me). `email` comes from the token. */
export function presentMe(me: MeView, user: AuthUser, uploads: UploadsService) {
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
    language: me.language,
    text_size: me.text_size,
    theme: me.theme,
    message_permission: me.message_permission,
    interests: me.interests.map(presentCategory),
    created_at: me.created_at.toISOString(),
    hosted_count: me.hosted_count,
    attended_count: me.attended_count,
    attendance_recorded_count: me.attendance_recorded_count,
    friends_count: me.friends_count,
    unread_notification_count: me.unread_notification_count,
    unread_chat_count: me.unread_chat_count,
    message_request_count: me.message_request_count,
  };
}

/** `GET` / `PUT /me/notification-settings`. */
export function presentNotificationSettings(
  settings: readonly NotificationSetting[],
) {
  return {
    items: settings.map((s) => ({
      channel: s.channel,
      type: s.type,
      is_enabled: s.isEnabled,
    })),
  };
}
