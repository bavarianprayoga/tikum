-- The leftovers of add_join_requests, which copied the requests to their own
-- table. The API running since then reads and writes them only there. The
-- trigger goes first, because it would delete a request with its old row.
drop trigger copy_join_request on public.participations;
drop function private.copy_join_request();

-- A `left` row that never joined is the request of an account deleted or
-- suspended while it was pending.
delete from public.participations
where status in ('pending', 'rejected', 'expired') or joined_at is null;

alter table public.participations
  drop column requested_at,
  drop constraint participations_check,
  alter column joined_at set not null,
  drop constraint participations_status_check,
  add constraint participations_status_check check (status in ('joined', 'left'));
