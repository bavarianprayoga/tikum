-- Reports and blocks.

create table public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references public.profiles (id) on delete restrict,
  message_id uuid references public.messages (id) on delete restrict,
  session_id uuid references public.sessions (id) on delete restrict,
  user_id uuid references public.profiles (id) on delete restrict,
  reason text not null,
  details text check (char_length(details) <= 500),
  hide_session boolean not null default false,
  status text not null default 'pending' check (status in ('pending', 'reviewed')),
  created_at timestamptz not null default now(),
  -- Exactly one reported object (Tabel 3.30 note).
  check (num_nonnulls(message_id, session_id, user_id) = 1),
  check (session_id is not null or not hide_session)
);

alter table public.reports enable row level security;

create index reports_reporter_id_session_id_hidden_idx on public.reports (reporter_id, session_id)
  where hide_session;

create table public.blocks (
  id uuid primary key default gen_random_uuid(),
  blocker_id uuid not null references public.profiles (id) on delete restrict,
  blocked_id uuid not null references public.profiles (id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);

alter table public.blocks enable row level security;

create index blocks_blocked_id_idx on public.blocks (blocked_id);
