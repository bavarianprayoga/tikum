-- Who may open a user's friends list (social.md § GET /users/{id}/friends).
-- Everyone always sees friends_count. The default keeps today's behaviour, so
-- the API already running keeps working while this applies.
alter table public.profiles
  add column friends_visibility text not null default 'everyone'
    check (friends_visibility in ('everyone', 'friends', 'nobody'));
