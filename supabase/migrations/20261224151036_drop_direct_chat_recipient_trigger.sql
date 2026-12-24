-- The API names the recipient of every direct room itself since
-- add_direct_chat_recipient. Apart from drop_archived_chat_copy: in one
-- transaction the two would lock chat_members and chat_rooms against a
-- request that adds a member, and one of them would be ended as a deadlock.
drop trigger set_direct_chat_recipient on public.chat_members;
drop function private.set_direct_chat_recipient();
