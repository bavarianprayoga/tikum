-- The attachment's index in the array the sender posted, from 0, so a message
-- returns its attachments in the order they were sent (docs/backend/api/objects.md
-- § Message).
alter table public.message_attachments add column position smallint;

update public.message_attachments a
set position = n.position
from (
  select id, row_number() over (partition by message_id order by id) - 1 as position
  from public.message_attachments
) n
where n.id = a.id;

alter table public.message_attachments
  alter column position set not null,
  add constraint message_attachments_position_check check (position >= 0),
  add constraint message_attachments_message_id_position_key unique (message_id, position);
