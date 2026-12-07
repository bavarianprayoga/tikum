-- start_72h: three days before the start, for the host and joined participants.
-- attendance: at the end, for the host while a participant has no mark
-- (docs/backend/jobs.md § session-reminder).
alter table public.session_reminders drop constraint session_reminders_kind_check;

alter table public.session_reminders add constraint session_reminders_kind_check check (
  kind in ('deadline_3h', 'start_72h', 'start_24h', 'start_1h', 'attendance')
);
