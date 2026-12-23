-- Accounts deleted from now on leave no name in the notifications they caused:
-- DELETE /me replaces it with "Deleted user" (docs/backend/api/me.md). This
-- does the same for the accounts already deleted. The text may hold an
-- earlier name, so everything before the words of the template goes.
update public.notifications n
set content = regexp_replace(n.content, '^.*? (?=' || t.words || ' )', 'Deleted user ')
from public.profiles p,
  (values
    ('friend_request', 'sent you'),
    ('friend_accepted', 'accepted your'),
    ('join_request', 'asked to join'),
    ('participant_joined', 'joined'),
    ('participant_left', 'left'),
    ('invitation', '(?:invited you to|rescheduled|replaced)')
  ) as t (type, words)
where p.id = n.actor_id
  and p.deleted_at is not null
  and n.type = t.type;
