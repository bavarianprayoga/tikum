-- One row per moderation decision (docs/backend/api/social.md § Reviewing
-- reports). Until now a decision was copied onto every report it closed, the
-- offender was worked out again from the report's target on each read, the
-- strikes were a counter on the profile, and a suspension overwrote the one
-- before it.
create table public.moderation_decisions (
  id uuid primary key default gen_random_uuid(),
  offender_id uuid not null references public.profiles (id) on delete restrict,
  decision text not null check (decision in ('none', 'warn', 'suspend', 'ban')),
  -- Whether it counts against the offender: not `none`, and their account
  -- wasn't deleted already.
  is_strike boolean not null,
  -- What `suspend` set on the profile then. `profiles.suspended_until` is
  -- the suspension now, which `unsuspend-user` ends early.
  suspended_until timestamptz,
  decided_at timestamptz not null default now(),
  constraint moderation_decisions_is_strike_check check (decision <> 'none' or not is_strike),
  constraint moderation_decisions_suspended_until_check
    check (suspended_until is null or (decision = 'suspend' and is_strike))
);

alter table public.moderation_decisions enable row level security;

create index moderation_decisions_offender_id_idx on public.moderation_decisions (offender_id);

-- `offender_id` is the user the report holds against, set when it's filed.
-- The new API records a review in `decision_id`, no longer in `decision` and
-- `reviewed_at`, so the check that ties `decision` to `status` goes. A later
-- migration drops both columns and `profiles.strike_count`.
alter table public.reports
  add column offender_id uuid references public.profiles (id) on delete restrict,
  add column decision_id uuid references public.moderation_decisions (id) on delete restrict,
  drop constraint reports_check2;

update public.reports r
set offender_id = coalesce(
  r.user_id,
  (select m.sender_id from public.messages m where m.id = r.message_id),
  (select s.host_id from public.sessions s where s.id = r.session_id)
);

-- The reports one review closed have the same target, decision and time.
-- Reviews from before `reviewed_at` existed get the report's own time.
with reviewed as (
  select gen_random_uuid() as id, offender_id, decision, reviewed_at,
    message_id, session_id, user_id, min(created_at) as created_at
  from public.reports
  where status = 'reviewed'
  group by offender_id, decision, reviewed_at, message_id, session_id, user_id
), decided as (
  insert into public.moderation_decisions (id, offender_id, decision, is_strike, decided_at)
  select id, offender_id, decision, decision <> 'none', coalesce(reviewed_at, created_at)
  from reviewed
)
update public.reports r
set decision_id = v.id
from reviewed v
where r.status = 'reviewed'
  and r.decision = v.decision
  and r.reviewed_at is not distinct from v.reviewed_at
  and r.message_id is not distinct from v.message_id
  and r.session_id is not distinct from v.session_id
  and r.user_id is not distinct from v.user_id;

create index reports_offender_id_idx on public.reports (offender_id);
create index reports_decision_id_idx on public.reports (decision_id) where decision_id is not null;

-- The API already running files a report without its offender. This fills it
-- in, until the later migration drops it and makes the column required.
create function private.set_report_offender()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.offender_id = coalesce(
    new.user_id,
    (select m.sender_id from public.messages m where m.id = new.message_id),
    (select s.host_id from public.sessions s where s.id = new.session_id)
  );
  return new;
end;
$$;

revoke execute on function private.set_report_offender() from public, anon;

create trigger set_report_offender
  before insert on public.reports
  for each row
  when (new.offender_id is null)
  execute function private.set_report_offender();
