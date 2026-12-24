-- A request to join a session (docs/backend/database.md § join_requests).
-- Until now it was a `pending`, `rejected` or `expired` row of
-- participations, which now holds memberships only: `joined` and `left`. A
-- request that becomes a membership, or is withdrawn, is deleted.
create table public.join_requests (
  session_id uuid not null references public.sessions (id) on delete restrict,
  user_id uuid not null references public.profiles (id) on delete restrict,
  status text not null check (status in ('pending', 'rejected', 'expired')),
  requested_at timestamptz not null,
  primary key (session_id, user_id)
);

alter table public.join_requests enable row level security;

create index join_requests_user_id_status_idx on public.join_requests (user_id, status);

-- The API already running keeps its requests in participations. Its rows
-- stay there for it, and each change to one is copied here, until a later
-- migration drops the trigger and then deletes those rows: in the other
-- order the trigger would delete the requests here too. The new API writes
-- only `joined` and `left` to participations, and both end the request.
create function private.copy_join_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op <> 'DELETE' and new.status in ('pending', 'rejected', 'expired') then
    insert into public.join_requests (session_id, user_id, status, requested_at)
    values (new.session_id, new.user_id, new.status, coalesce(new.requested_at, now()))
    on conflict (session_id, user_id) do update
      set status = excluded.status, requested_at = excluded.requested_at;
  else
    delete from public.join_requests
    where session_id = coalesce(new.session_id, old.session_id)
      and user_id = coalesce(new.user_id, old.user_id);
  end if;
  return null;
end;
$$;

revoke execute on function private.copy_join_request() from public, anon;

create trigger copy_join_request
  after insert or update or delete on public.participations
  for each row execute function private.copy_join_request();

insert into public.join_requests (session_id, user_id, status, requested_at)
select session_id, user_id, status, coalesce(requested_at, now())
from public.participations
where status in ('pending', 'rejected', 'expired');
