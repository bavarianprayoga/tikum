-- One row per session-reminder job that sent its notifications, inserted in the
-- same transaction: a retry after the commit finds it and sends nothing, and each
-- kind has its own row (docs/backend/jobs.md § Idempotency).
create table public.session_reminders (
  session_id uuid not null references public.sessions (id) on delete cascade,
  kind text not null check (kind in ('deadline_3h', 'start_24h', 'start_1h')),
  expected_at timestamptz not null,
  primary key (session_id, kind, expected_at)
);

alter table public.session_reminders enable row level security;
