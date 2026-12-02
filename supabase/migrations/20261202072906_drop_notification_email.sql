-- Tikum sends no email: notifications are the in-app feed and push only
-- (docs/backend/notifications.md). One setting per type remains.
delete from public.notification_settings where channel = 'email';

alter table public.notification_settings drop constraint notification_settings_pkey;
alter table public.notification_settings drop column channel;
alter table public.notification_settings add primary key (user_id, type);
