-- What a session's confirmation deadline decided, and when a participant left
-- (docs/backend/jobs.md § session-confirmation-deadline). Until now the first
-- was a session_reminders row of kind 'under_minimum', and a leave after the
-- deadline was attended = false on a 'left' participation, which is the
-- host's mark. The API already running doesn't read these columns, so it
-- keeps working while this applies; what it wrote before stays.
alter table public.sessions
  add column deadline_outcome text
    check (deadline_outcome in ('met', 'under_minimum'));

alter table public.participations
  add column left_at timestamptz;

update public.sessions s
set deadline_outcome = 'under_minimum'
from public.session_reminders r
where r.session_id = s.id
  and r.kind = 'under_minimum'
  and r.expected_at = s.confirmation_deadline;

-- The time of a late leave is its left_session message's. The API's clock
-- decided it was late, so it is never before the deadline.
update public.participations p
set left_at = greatest(
  s.confirmation_deadline,
  (
    select max(m.sent_at)
    from public.messages m
    join public.chat_rooms c on c.id = m.chat_room_id
    where c.session_id = p.session_id
      and m.sender_id = p.user_id
      and m.event = 'left_session'
  )
)
from public.sessions s
where s.id = p.session_id
  and p.status = 'left'
  and p.attended = false;
