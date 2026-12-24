-- Nothing the sender wrote stays in an unsent or removed message. Until
-- add_message_is_removed the API left some of it, also while that migration
-- applied, so it's cleared once more before the check.
delete from public.message_mentions mm
  using public.messages m
  where m.id = mm.message_id and m.unsent_at is not null;

update public.messages
  set edited_at = null, is_forwarded = false, reply_to_id = null, mention_ranges = '[]'
  where unsent_at is not null
    and (edited_at is not null or is_forwarded or reply_to_id is not null or mention_ranges <> '[]');

alter table public.messages
  add constraint messages_unsent_empty_check check (
    unsent_at is null
    or (edited_at is null and not is_forwarded and reply_to_id is null and mention_ranges = '[]')
  );
