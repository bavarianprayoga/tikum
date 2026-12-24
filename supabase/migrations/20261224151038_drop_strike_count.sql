-- Strikes are counted from the decisions since add_moderation_decisions.
-- Apart from drop_replaced_report_columns: in one transaction the two would
-- lock reports and profiles against someone reporting a user, and one of
-- them would be ended as a deadlock.
alter table public.profiles drop column strike_count;
