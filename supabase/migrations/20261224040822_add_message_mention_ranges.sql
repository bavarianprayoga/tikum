-- Where each mention stands in a message's text (docs/backend/api/chats.md
-- § Mentions), so it stays a mention after the member changes their name.
-- Next to `content`, because an edit replaces both. Messages sent before
-- this have none. The API already running doesn't read the column, so it
-- keeps working while this applies.
alter table public.messages
  add column mention_ranges jsonb not null default '[]'
    check (jsonb_typeof(mention_ranges) = 'array');
