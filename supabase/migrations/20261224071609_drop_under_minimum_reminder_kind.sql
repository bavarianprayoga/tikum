-- What the confirmation deadline decided is sessions.deadline_outcome since
-- 20261224044248_add_deadline_outcome_and_left_at.sql, which copied it from
-- these rows. The API already running neither writes nor reads the kind.
delete from public.session_reminders where kind = 'under_minimum';

alter table public.session_reminders drop constraint session_reminders_kind_check;

alter table public.session_reminders add constraint session_reminders_kind_check check (
  kind in ('deadline_3h', 'start_72h', 'start_24h', 'start_1h', 'attendance')
);
