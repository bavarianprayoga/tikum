-- Indexes nothing reads (docs/backend/database.md § Indexes). No query looks
-- these tables up by the column, and the rows the foreign keys point at
-- (messages, profiles, decisions) are never deleted, so each index only costs a
-- write per reply, reaction, mention, pin or reviewed report.
-- message_hides_user_id_idx stays: the chat lists read the viewer's hides by it.
drop index public.messages_reply_to_id_idx;
drop index public.chat_rooms_pinned_message_id_idx;
drop index public.message_reactions_user_id_idx;
drop index public.message_mentions_user_id_idx;
drop index public.reports_decision_id_idx;

-- The unique (message_id, position) already serves lookups by message.
drop index public.message_attachments_message_id_idx;
