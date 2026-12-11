-- Report moderation with the developer commands (docs/backend/api/social.md
-- § Reviewing reports): a report's decision and when it was reviewed, the
-- offender's strikes and suspension, and the `account_warning` notice. The
-- API already running doesn't read the new columns. Reports reviewed before
-- this migration get the decision `none` and keep `reviewed_at` null.
alter table public.profiles
  add column suspended_until timestamptz,
  add column strike_count integer not null default 0 check (strike_count >= 0);

alter table public.reports
  add column decision text check (decision in ('none', 'warn', 'suspend', 'ban')),
  add column reviewed_at timestamptz;

update public.reports set decision = 'none' where status = 'reviewed';

alter table public.reports
  add check ((status = 'pending') = (decision is null));

alter table public.notifications drop constraint notifications_type_check;

alter table public.notifications add constraint notifications_type_check check (
  type in (
    'join_request', 'participant_joined', 'participant_left', 'request_approved',
    'request_rejected', 'request_expired', 'session_updated', 'price_changed',
    'session_cancelled', 'under_minimum', 'invitation', 'session_reminder',
    'session_recommended', 'friend_request', 'friend_accepted', 'report_reviewed',
    'account_warning', 'password_changed', 'message_request_removed', 'terms_updated'
  )
);
