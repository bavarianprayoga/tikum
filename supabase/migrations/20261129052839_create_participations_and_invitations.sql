create table public.participations (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.sessions (id) on delete restrict,
  user_id uuid not null references public.profiles (id) on delete restrict,
  status text not null check (status in ('pending', 'joined', 'left', 'rejected', 'expired')),
  joined_at timestamptz,
  attended boolean,
  unique (session_id, user_id),
  check ((status = 'joined') <= (joined_at is not null))
);

alter table public.participations enable row level security;

create index participations_session_id_status_idx on public.participations (session_id, status);
create index participations_user_id_status_idx on public.participations (user_id, status);

create table public.invitations (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.sessions (id) on delete restrict,
  user_id uuid not null references public.profiles (id) on delete restrict,
  source text not null check (source in ('reschedule', 'friend')),
  status text not null check (status in ('pending', 'accepted', 'declined', 'expired')),
  sent_at timestamptz not null default now()
);

alter table public.invitations enable row level security;

-- One open invitation per person and session.
create unique index invitations_session_id_user_id_pending_key on public.invitations (session_id, user_id)
  where status = 'pending';
create index invitations_user_id_status_idx on public.invitations (user_id, status);
