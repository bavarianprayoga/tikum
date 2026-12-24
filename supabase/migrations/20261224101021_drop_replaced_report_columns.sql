-- The leftovers of add_moderation_decisions: the API running since then sets
-- the offender of every report and records a review in `decision_id` only.
drop trigger set_report_offender on public.reports;
drop function private.set_report_offender();

alter table public.reports
  drop column decision,
  drop column reviewed_at,
  alter column offender_id set not null,
  add constraint reports_decision_id_check
    check ((status = 'reviewed') = (decision_id is not null));
