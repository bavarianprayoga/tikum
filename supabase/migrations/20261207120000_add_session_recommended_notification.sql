-- session_recommended: a new session in the user's interests near their home
-- district, pushed under the `recommendations` setting
-- (docs/backend/notifications.md § Types).
alter table public.notifications drop constraint notifications_type_check;

alter table public.notifications add constraint notifications_type_check check (
  type in (
    'join_request', 'participant_joined', 'participant_left', 'request_approved',
    'request_rejected', 'request_expired', 'session_updated', 'price_changed',
    'session_cancelled', 'under_minimum', 'invitation', 'session_reminder',
    'session_recommended', 'friend_request', 'friend_accepted', 'report_reviewed',
    'password_changed', 'message_request_removed', 'terms_updated'
  )
);
