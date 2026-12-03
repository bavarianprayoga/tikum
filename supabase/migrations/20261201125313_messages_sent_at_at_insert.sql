-- A message's sent_at is the time of its insert, not of its transaction's start.
-- Every insert holds the room's row lock, so within a room sent_at follows commit
-- order and `?after=` catch-up misses nothing (docs/backend/api/chats.md § GET
-- /chats/{id}/messages).
alter table public.messages alter column sent_at set default clock_timestamp();
