-- Who may open a user's friends list (social.md § GET /users/{id}/friends).
-- Everyone always sees friends_count. Friends only by default, existing
-- users included; the API already running doesn't read the column, so it
-- keeps working while this applies.
alter table public.profiles
  add column friends_visibility text not null default 'friends'
    check (friends_visibility in ('everyone', 'friends', 'nobody'));
