create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete restrict,
  session_id uuid references public.sessions (id) on delete restrict,
  actor_id uuid references public.profiles (id) on delete restrict,
  -- Catalogue: docs/backend/notifications.md § Types.
  type text not null check (
    type in (
      'join_request', 'participant_joined', 'participant_left', 'request_approved',
      'request_rejected', 'request_expired', 'session_updated', 'price_changed',
      'session_cancelled', 'under_minimum', 'invitation', 'session_reminder',
      'friend_request', 'friend_accepted', 'report_reviewed', 'password_changed',
      'message_request_removed', 'terms_updated'
    )
  ),
  content text not null,
  is_read boolean not null default false,
  sent_at timestamptz not null default now()
);

alter table public.notifications enable row level security;

create index notifications_user_id_sent_at_idx on public.notifications (user_id, sent_at desc);
create index notifications_user_id_unread_idx on public.notifications (user_id) where not is_read;
