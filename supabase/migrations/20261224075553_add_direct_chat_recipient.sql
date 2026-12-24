-- The two people of a direct room, as `friendships` names its pair: the one
-- who started it (`created_by`) and the other (`recipient_id`), at most one
-- room per pair (docs/backend/database.md § chat_rooms). Until now only
-- `chat_members` said who the other was, and only the API's pair lock kept
-- the room unique.
alter table public.chat_rooms
  add column recipient_id uuid references public.profiles (id) on delete restrict,
  add constraint chat_rooms_recipient_check
    check (recipient_id is null or (type = 'direct' and recipient_id <> created_by));

update public.chat_rooms r
set recipient_id = m.user_id
from public.chat_members m
where r.type = 'direct'
  and m.chat_room_id = r.id
  and m.user_id <> r.created_by;

create unique index chat_rooms_direct_pair_key on public.chat_rooms
  (least(created_by, recipient_id), greatest(created_by, recipient_id))
  where recipient_id is not null;

-- The API already running inserts the room without a recipient, then both
-- members. This fills the recipient in for it, until a later migration drops
-- it and makes the column required for direct rooms.
create function private.set_direct_chat_recipient()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.chat_rooms
  set recipient_id = new.user_id
  where id = new.chat_room_id
    and type = 'direct'
    and recipient_id is null
    and created_by <> new.user_id;
  return null;
end;
$$;

revoke execute on function private.set_direct_chat_recipient() from public, anon;

create trigger set_direct_chat_recipient
  after insert on public.chat_members
  for each row execute function private.set_direct_chat_recipient();
