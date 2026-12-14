-- under_minimum: the confirmation deadline left the session open under the
-- minimum and alerted the host. That changes no state, so the deadline job
-- records it like a reminder, in the same transaction: a run after the commit
-- sends nothing, and session-start knows the deadline was decided
-- (docs/backend/jobs.md § Idempotency).
alter table public.session_reminders drop constraint session_reminders_kind_check;

alter table public.session_reminders add constraint session_reminders_kind_check check (
  kind in ('deadline_3h', 'start_72h', 'start_24h', 'start_1h', 'attendance', 'under_minimum')
);
