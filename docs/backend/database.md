# Database

PostgreSQL 17 with PostGIS, provided by Supabase. The schema is derived from the class diagram (thesis Gambar 3.21) using Tegarden et al.'s class-to-table mapping, and documented in thesis §3.3.4a (Tabel 3.17–3.36, ERD Gambar 3.44). This page adds the physical details the thesis leaves out: constraints, indexes, RLS, and the workflow.

## Ownership

- **Schema:** SQL migrations in `supabase/migrations/` only. The Supabase CLI applies them locally (`supabase db reset`) and to the hosted project (`supabase db push`). No ORM, no dashboard edits, no API-generated migrations ([CONTRIBUTING.md](../../CONTRIBUTING.md#database-changes)).
- **Data:** the API is the only writer, and the only reader except for Realtime on `messages` and `chat_room_changes`. The app never queries tables through PostgREST. The typing Broadcast passes app to app through Realtime and stores nothing ([realtime.md § Typing](realtime.md#typing)).
- **Types:** the API's TypeScript table types are generated from the migrated database ([Type generation](#type-generation)), so the code follows the schema, never the other way round.

## Conventions

| Topic | Rule |
| --- | --- |
| Names | English, lowercase `snake_case` (thesis §3.3.4a). Tables plural. Foreign keys `<entity>_id`. |
| Keys | `uuid` primary keys with `default gen_random_uuid()`, except `categories` and `areas` (`integer generated always as identity`) and `districts` (its Kemendagri code). |
| Time | `timestamptz` everywhere, written as UTC instants. `created_at default now()`. |
| Enumerations | `text` with a `check (col in (…))` constraint, not Postgres enum types: adding a value is a one-line migration and needs no `ALTER TYPE` outside a transaction. |
| Booleans | `not null` with a default. |
| Location | `geography(Point, 4326)`. Lat/lng are converted at the repository boundary. |
| Foreign keys | Explicit `on delete`. `cascade` only for pure children (`message_attachments` → `messages`, `chat_members` → `chat_rooms`, `user_interests` and `device_tokens` → `profiles`, `session_reminders` → `sessions`). Everything else is `restrict` or `set null`. |
| RLS | Enabled on every table in the migration that creates it ([Row level security](#row-level-security)). |

Extensions: `postgis`, created `with schema extensions` as Supabase recommends, so migrations write `extensions.geography`. `pg_trgm` was dropped with the trigram indexes it served (§ Indexes). `gen_random_uuid()` is built in from Postgres 13 and needs no extension ([Supabase: Postgres extensions](https://supabase.com/docs/guides/database/extensions)).

## Tables

Columns are as in the thesis. Below are the constraints and indexes each table adds.

### `profiles`

| Column | Type | Constraints |
| --- | --- | --- |
| `id` | uuid | PK, FK → `auth.users(id) on delete cascade` |
| `username` | text | not null, `check (deleted_at is not null or username ~ '^[a-z0-9][a-z0-9._]{2,29}$')`, unique index on `lower(username)` |
| `name` | text | not null, `check (char_length(name) between 1 and 50)` |
| `photo_path` | text | null |
| `home_district_code` | text | FK → `districts(code) on delete set null` |
| `message_permission` | text | not null default `'everyone'`, check in (`everyone`, `friends`, `nobody`) |
| `friends_visibility` | text | not null default `'friends'`, check in (`everyone`, `friends`, `nobody`). Who may open the friends list ([social.md](api/social.md#get-usersidfriends)). |
| `last_seen_at` | timestamptz | null. The user's last request, written by `ProfileGuard` at most once a minute; `null` before the first and after account deletion ([me.md § Last seen](api/me.md#last-seen)). |
| `last_seen_visibility` | text | not null default `'everyone'`, check in (`everyone`, `friends`, `nobody`). Who may see the online status and last seen. |
| `created_at` | timestamptz | not null default now() |
| `deleted_at` | timestamptz | null. Set when the account is deleted, or banned by a report decision. |
| `suspended_until` | timestamptz | null. Set by a `suspend` report decision; `ProfileGuard` refuses the user's requests while it's in the future. `null` means not suspended, and a past value means the suspension is over: no job clears it ([social.md § Reviewing reports](api/social.md#reviewing-reports)). |
| `strike_count` | integer | not null default 0, `check (strike_count >= 0)`. Not used since 24 December 2026: strikes are counted in [`moderation_decisions`](#moderation_decisions). The next migration on this table drops it. |

Email and password live in `auth.users`, managed by Supabase Auth (thesis note before Tabel 3.18). The cascade only fires on a hard delete of the Auth user. Account deletion soft-deletes it instead, so the anonymised profile stays referenced by messages and past sessions ([me.md](api/me.md#delete-me)). The anonymised username `deleted-<short id>` contains `-`, which the pattern excludes, so it's only valid with `deleted_at` set and no live user can register it.

### `categories`

`id` identity PK, `name` text not null, `slug` text not null unique. Seeded ([Seed data](#seed-data)).

### `user_interests`

PK (`user_id`, `category_id`). `user_id` FK → `profiles on delete cascade`, `category_id` FK → `categories`. Index (`category_id`, `user_id`) for the recipients of a recommendation, who are found by the session's category.

### `districts`

One row per kecamatan. The Home area and the Area filter work at this level.

| Column | Type | Constraints |
| --- | --- | --- |
| `code` | text | PK, Kemendagri kode wilayah `NN.NN.NN`, `check (code ~ '^\d{2}\.\d{2}\.\d{2}$')` |
| `name` | text | not null (kecamatan) |
| `city` | text | not null (kota or kabupaten, Indonesian name) |
| `city_type` | text | not null, check in (`kota`, `kabupaten`) |
| `city_label` | text | not null, English display label (`South Jakarta`, `Tangerang Regency`) |
| `center` | geography(Point, 4326) | not null |

`city_type` and `city_label` are properties of the city, so they live here and not on every kelurahan. The province follows from the first segment of `code` and has no column.

### `areas`

| Column | Type | Constraints |
| --- | --- | --- |
| `id` | integer | identity PK |
| `code` | text | not null unique, Kemendagri kode wilayah `NN.NN.NN.NNNN`, `check (code ~ '^\d{2}\.\d{2}\.\d{2}\.\d{4}$')` |
| `district_code` | text | not null, FK → `districts(code) on delete restrict`, `check (left(code, 8) = district_code)` |
| `name` | text | not null (kelurahan) |
| `district` | text | not null (kecamatan) |
| `city` | text | not null |
| `boundary` | geometry(MultiPolygon, 4326) | not null, the area's boundary, rounded to 5 decimals (about 1 m) |

Indexes: GiST on `boundary` (the area of a point and the nearest areas), btree on `district_code` (district filter and the foreign key).

`district` and `city` are denormalised (they follow from `district_code`), as the thesis justifies after Tabel 3.36. The import writes them from the same Kemendagri rows as `districts`.

### `sessions`

| Column | Type | Constraints |
| --- | --- | --- |
| `id` | uuid | PK |
| `host_id` | uuid | not null, FK → `profiles` |
| `category_id` | integer | FK → `categories`; null only for drafts |
| `custom_category` | text | `check (char_length(custom_category) <= 30)` |
| `area_id` | integer | FK → `areas`; null only for drafts |
| `name` | text | `check (char_length(name) <= 80)` |
| `description` | text | `check (char_length(description) <= 2000)` |
| `cover_photo_path` | text | |
| `start_time`, `end_time` | timestamptz | `check (end_time > start_time)` |
| `place_name`, `address` | text | |
| `place_id` | text | Google place id |
| `location` | geography(Point, 4326) | |
| `location_note` | text | `check (char_length(location_note) <= 200)` |
| `fee_type` | text | check in (`free`, `per_person`, `split_total`) |
| `fee_amount` | integer | not null default 0, `check (fee_amount >= 0)`, `check (fee_type <> 'free' or fee_amount = 0)` |
| `min_participants`, `max_participants` | integer | `check (min_participants >= 2 and min_participants <= max_participants and max_participants <= 100)` |
| `reserved_slots` | integer | not null default 0, `check (reserved_slots >= 0 and reserved_slots < max_participants)` |
| `privacy` | text | check in (`open`, `request`, `friend_only`) |
| `auto_cancel` | boolean | not null default false |
| `confirmation_deadline` | timestamptz | `check (confirmation_deadline <= start_time - interval '1 hour')` |
| `deadline_outcome` | text | check in (`met`, `under_minimum`): whether the session had its minimum at `confirmation_deadline`. Null until that is decided, and when an edit confirmed the session first ([jobs.md § session-confirmation-deadline](jobs.md#session-confirmation-deadline)) |
| `status` | text | not null, check in (`draft`, `open`, `confirmed`, `cancelled`, `rescheduled`, `finished`) |
| `cancel_reason` | text | `check ((status = 'cancelled') = (cancel_reason is not null))`. The host's text, or a reserved value: `under_minimum` for a system cancellation ([jobs.md § session-confirmation-deadline](jobs.md#session-confirmation-deadline)), `account_deleted` for the sessions a host's account deletion cancels ([me.md § DELETE /me](api/me.md#delete-me)), `removed` for a session a report decision removes, also as a suspended or banned host's session ([social.md § Reviewing reports](api/social.md#reviewing-reports)). No constraint lists the reserved values; the API refuses them as a host's text ([sessions.md § POST /sessions/{id}/cancel](api/sessions.md#post-sessionsidcancel)). |
| `rescheduled_from_id` | uuid | unique, FK → `sessions(id)` |
| `created_at` | timestamptz | not null default now() |
| `updated_at` | timestamptz | not null default now(), set by the API on every update |

A check constraint makes every non-draft row complete: `status = 'draft' or (name, category_id, area_id, start_time, end_time, confirmation_deadline, place_name, address, location, fee_type, min_participants, max_participants, privacy) are all not null`.

Rules that depend on the clock (`start_time ≥ now + 1 h`) or on other rows (capacity, the 6 nearest areas) are checked in the API, not in constraints.

Indexes: (`status`, `start_time`) for feeds and search, GiST on `location`, (`host_id`, `start_time`), (`host_id`, `updated_at`) where `status = 'draft'`. The keyword search has no trigram index ([sessions.md § GET /sessions](api/sessions.md#get-sessions)).

### `participations`

A user's membership of a session. `id` uuid PK. `session_id` FK → `sessions`, `user_id` FK → `profiles`, both not null, **unique (`session_id`, `user_id`)**. `status`: `joined` or `left`. `joined_at` timestamptz, when they last joined, `check ((status = 'joined') <= (joined_at is not null))`. `left_at` timestamptz null, when the participant left with [`POST /sessions/{id}/leave`](api/participation.md#post-sessionsidleave): from the confirmation deadline on, an absence. It's null for one whose account was deleted or suspended, and for leaves before the deadline until 24 Dec 2026. `attended` boolean null, the host's mark. Leaves after the deadline until 24 Dec 2026 have `false` there as well as a `left_at`.

Requests to join were rows of this table until 24 December 2026, with the status `pending`, `rejected` or `expired` and `requested_at`. The API ignores those rows. The next migration on this table first drops the trigger `copy_join_request`, which copies the requests an older API writes here to [`join_requests`](#join_requests) and would delete them there with these rows. Then it deletes the rows, limits `status` to `joined` and `left`, makes `joined_at` required and drops `requested_at`.

Publishing a session inserts its host's `joined` row, which stays `joined`. Queries for "who takes part" and "which sessions am I in" read this table only; `sessions.host_id` says which of them is the host.

Indexes: (`session_id`, `status`) for counts, (`user_id`, `status`) for the Sessions tab and attendance records.

### `join_requests`

A request to join a session with the privacy `request`. PK (`session_id`, `user_id`), FKs → `sessions` and `profiles`. `status` check in (`pending`, `rejected`, `expired`). `requested_at` timestamptz not null, the order of the host's list; asking again renews it.

A request ends when the user joins, by approval, invitation or otherwise, and when they withdraw it: the row is deleted, so nobody has both a `joined` participation and a request. A `left` participation stays beside a new request.

Index: (`user_id`, `status`) for the Sessions tab.

### `invitations`

`id` uuid PK. `session_id`, `user_id` not null FKs. `source` check in (`reschedule`, `friend`). `status` check in (`pending`, `accepted`, `declined`, `expired`). `sent_at` not null default now().

Indexes: **unique (`session_id`, `user_id`) where `status = 'pending'`** (one open invitation per person and session), (`user_id`, `status`).

### `session_reminders`

One row per `session-reminder` job that sent its notifications, inserted in the same transaction, so a retry sends nothing ([jobs.md § Idempotency](jobs.md#idempotency)). PK (`session_id`, `kind`, `expected_at`). `session_id` FK on delete cascade. `kind` check in (`deadline_3h`, `start_72h`, `start_24h`, `start_1h`, `attendance`). `expected_at` timestamptz not null: the instant the job was scheduled for, so a reminder moved by a deadline edit is a new row.

### `chat_rooms`

`id` uuid PK. `type` check in (`session`, `direct`, `group`). `session_id` unique FK → `sessions`, with `check ((type = 'session') = (session_id is not null))`. `name` text, `check ((type = 'group') = (name is not null))` and `check (char_length(name) between 1 and 50)`: every group has a name, no other room has one. `request_status` check in (`pending`, `accepted`, `declined`), `check (type = 'direct' or request_status is null)`. `created_by` uuid not null, FK → `profiles`: the user who started the room (the host for a session chat). `recipient_id` uuid null, FK → `profiles`: in a direct room, the one `created_by` started it with; `check (recipient_id is null or (type = 'direct' and recipient_id <> created_by))`. `created_at`.

Whether a room is archived (read-only) isn't stored: it's the chat of a `cancelled` or `rescheduled` session. `is_archived` boolean not null default false is the copy the API used until 24 December 2026. Nothing reads or writes it, and the next migration on this table drops it.

The pinned message ([chats.md § Pinned message](api/chats.md#pinned-message)): `pinned_message_id` uuid null, FK → `messages(id) on delete set null`. Messages are deleted only with their room, so the `set null` doesn't happen in practice. Index: partial (`pinned_message_id`) where not null, for the foreign key.

**Unique index on (`least(created_by, recipient_id)`, `greatest(created_by, recipient_id)`) where `recipient_id` is not null**: one direct room per pair, whoever started it, as on [`friendships`](#friendships). The API also serialises creation with `pg_advisory_xact_lock(hashtextextended(least(a,b)::text || greatest(a,b)::text, 0))` and looks up an existing room inside the lock, so two people who start the chat at once get the same room. This is the API's pair lock (`lockPair`, [architecture.md § Persistence](architecture.md#persistence)), which friend requests and blocks take too, so every pair-level operation on two users is serialised on one lock.

### `chat_members`

PK (`chat_room_id`, `user_id`). `chat_room_id` FK on delete cascade. `is_muted` boolean not null default false. `joined_at` not null default now(). `last_read_at` timestamptz null.

The member's own pin and archive ([chats.md § Pin and archive chats](api/chats.md#pin-and-archive-chats)): `pinned_at` timestamptz null and `archived_at` timestamptz null, with `check (pinned_at is null or archived_at is null)`: pinning unarchives and archiving unpins. No index: the pin limit counts the member's rooms through (`user_id`).

Index: (`user_id`) for the chat list. The PK serves the RLS policy's lookup.

### `messages`

`id` uuid PK, **client-generated** for text messages (no default is relied upon). `chat_room_id`, `sender_id` not null FKs. `content` text, `check (char_length(content) <= 4000)`. `sent_at` not null default clock_timestamp(): the time of the insert, which the API makes under the room's row lock, so within a room `sent_at` follows commit order ([chats.md § GET /chats/{id}/messages](api/chats.md#get-chatsidmessages)). `unsent_at` null, `check (unsent_at is null or content is null)`. `is_removed` boolean not null default false, `check (not is_removed or unsent_at is not null)`: Tikum removed the message after a report, where otherwise its sender unsent it ([social.md § Reviewing reports](api/social.md#reviewing-reports)).

System messages are the centred event lines in a chat ("Bima joined the session", [chats.md § System messages](api/chats.md#system-messages)):

| Column | Type | Constraints |
| --- | --- | --- |
| `kind` | text | not null default `'text'`, check in (`text`, `system`) |
| `event` | text | check in (`group_created`, `member_added`, `left_group`, `joined_session`, `left_session`, `rescheduled`, `cancelled`, `message_pinned`); `check ((kind = 'system') = (event is not null))` |
| `subject_id` | uuid | FK → `profiles`, null. The second person (who was added). `check ((event is not distinct from 'member_added') = (subject_id is not null))` |

`check (kind = 'text' or content is null)`: a system message carries no text, the app renders the line from `event`, `sender_id` and `subject_id`. `sender_id` is the actor.

`reply_to_id` uuid null, FK → `messages(id) on delete set null`, `check (kind = 'text' or reply_to_id is null)`: the quoted message of a reply ([chats.md § Replies](api/chats.md#replies)). The API checks it's a text message of the same room that isn't unsent.

A shared location ([chats.md § Share a location](api/chats.md#share-a-location)), all null without one:

| Column | Type | Constraints |
| --- | --- | --- |
| `location_lat` | double precision | `check (location_lat between -90 and 90)` |
| `location_lng` | double precision | `check (location_lng between -180 and 180)` |
| `location_name` | text | `check (char_length(location_name) <= 100)` |
| `location_address` | text | `check (char_length(location_address) <= 200)` |

`check ((location_lat is null) = (location_lng is null))`: a point has both. `check (location_lat is not null or (location_name is null and location_address is null))`: a name or an address only with a point. `check (kind = 'text' or location_lat is null)`: text messages only. `check (unsent_at is null or location_lat is null)`: unsending clears it, as it clears `content`.

`edited_at` timestamptz null, the last edit ([chats.md § Edits](api/chats.md#edits)), and `is_forwarded` boolean not null default false, the "Forwarded" label ([§ Forwarding](api/chats.md#forwarding)), with `check (kind = 'text' or (edited_at is null and not is_forwarded))`.

`mention_ranges` jsonb not null default `'[]'`, `check (jsonb_typeof(mention_ranges) = 'array')`: where `content` names the members in `message_mentions`, an array of `{ "user_id", "start", "length" }` by `start` ([chats.md § Mentions](api/chats.md#mentions)). It sits next to `content` because an edit replaces both. The API checks each range against the text and the mentions.

Indexes: (`chat_room_id`, `sent_at` desc, `id` desc) for history pages and last-message lookups; partial (`reply_to_id`) where not null, for the foreign key.

### `message_reactions`

(`message_id`, `user_id`) PK: one reaction per member per message. `message_id` FK on delete cascade, `user_id` FK → `profiles`. `emoji` text not null, check in (👍, ❤️, 😂, 😮, 😢, 🙏). `reacted_at` timestamptz not null default now(). Index: (`user_id`). [chats.md § Reactions](api/chats.md#reactions).

### `message_mentions`

(`message_id`, `user_id`) PK: the members a message mentions ([chats.md § Mentions](api/chats.md#mentions)). `message_id` FK on delete cascade, `user_id` FK → `profiles`. Index: (`user_id`). The API checks that each is a member of the room other than the sender, in group and session chats only.

### `message_hides`

Delete for me: (`message_id`, `user_id`) PK, `message_id` FK on delete cascade, `user_id` FK → `profiles`, `hidden_at` timestamptz not null default now(). Index: (`user_id`). The message is left out for that user only ([chats.md](api/chats.md#post-chatsidmessagesmessage_idhide)). The API also writes a row for the blocker when a blocked user sends in their direct room ([chats.md § Blocks](api/chats.md#blocks)).

### `chat_room_changes`

`chat_room_id` PK, FK → `chat_rooms` on delete cascade. `changed_at` timestamptz not null default now(). One row per room, upserted by the API when a reaction or the pin changes or a member reads new messages: a Realtime signal for changes that don't touch `messages` ([realtime.md](realtime.md)).

### `message_attachments`

`id` uuid PK. `message_id` FK on delete cascade. `file_path` text not null unique. `media_type` check in (`photo`, `video`). `thumbnail_path` text, `check ((media_type = 'video') = (thumbnail_path is not null))`. `duration_seconds` integer `check (media_type = 'photo' or duration_seconds between 1 and 60)`. `width`, `height` integer, positive. `position` smallint not null, `check (position >= 0)`, **unique (`message_id`, `position`)**: the attachment's index in the array the sender posted.

Index: (`message_id`) for the cascade and the attachment lookup.

At most 10 per message (Tabel 3.30 note), checked in the API inside the sending transaction.

### `notifications`

`id` uuid PK. `user_id` not null FK. `session_id` FK → `sessions` null. `actor_id` FK → `profiles` null. `type` text not null (catalogue in [notifications.md](notifications.md#types), enforced by a check). `content` text not null. `is_read` boolean not null default false. `sent_at` not null default now().

Indexes: (`user_id`, `sent_at` desc), partial (`user_id`) where `not is_read` for unread counts.

### `reports`

`id` uuid PK. `reporter_id` not null FK. `message_id`, `session_id`, `user_id` null FKs with **`check (num_nonnulls(message_id, session_id, user_id) = 1)`** (Tabel 3.32 note). `reason` text not null. `details` text `check (char_length(details) <= 500)`. `hide_session` boolean not null default false, `check (session_id is not null or not hide_session)`. `offender_id` FK → `profiles`: the user the report holds against, set when it's filed (the reported user, the message's sender or the session's host). `status` check in (`pending`, `reviewed`), default `pending`. `decision_id` uuid null, FK → [`moderation_decisions`](#moderation_decisions): the review that closed it ([social.md § Reviewing reports](api/social.md#reviewing-reports)). `created_at`. `message_content` text null, `check (message_id is not null or message_content is null)`: a reported message's text when it was reported, so a later edit or unsend doesn't change what the team reviews ([social.md § POST /reports](api/social.md#post-reports)).

Indexes: (`reporter_id`, `session_id`) where `hide_session` (feed exclusion), (`offender_id`) for the earlier reports against someone, partial (`decision_id`) where not null, for the foreign key.

`decision` and `reviewed_at` are what the API wrote until 24 December 2026, and the trigger `set_report_offender` fills in `offender_id` for that version of the API. The next migration on this table drops all three, makes `offender_id` not null and ties `status` to `decision_id`.

### `moderation_decisions`

One row per `review-report`, for all the reports it closed. `id` uuid PK. `offender_id` not null FK → `profiles`. `decision` check in (`none`, `warn`, `suspend`, `ban`). `is_strike` boolean not null: it counts against the offender. `false` for `none`, `check (decision <> 'none' or not is_strike)`, and when their account was already deleted, so nothing reached them. `suspended_until` timestamptz null, `check (suspended_until is null or (decision = 'suspend' and is_strike))`: the end `suspend` set. The suspension in force is `profiles.suspended_until`. `decided_at` not null default now(). Index: (`offender_id`) for the strikes.

### `blocks`

`id` uuid PK. `blocker_id`, `blocked_id` not null FKs, `check (blocker_id <> blocked_id)`, unique (`blocker_id`, `blocked_id`). `created_at`. Index on (`blocked_id`) for the reverse lookup.

### `friendships`

`id` uuid PK. `requester_id`, `addressee_id` not null FKs, `check (requester_id <> addressee_id)`. `status` check in (`pending`, `accepted`). `created_at`. **Unique index on (`least(requester_id, addressee_id)`, `greatest(requester_id, addressee_id)`)**: one row per pair regardless of direction. Declining, cancelling and unfriending delete the row ([social.md § DELETE /friends/{id}](api/social.md#delete-friendsid)). Indexes on (`addressee_id`, `status`), (`requester_id`, `status`).

### `device_tokens`

`id` uuid PK. `user_id` not null FK on delete cascade. `token` text not null unique. `updated_at` not null default now(). Index on (`user_id`) for delivery and the cascade.

### `notification_settings`

PK (`user_id`, `type`). `type` check in (`session_updates`, `reminders`, `messages`, `invitations`, `recommendations`). `is_enabled` boolean not null: the push toggle for that type ([notifications.md](notifications.md#channels)).

## Row level security

RLS is enabled on every table with no policies, so the `anon` and `authenticated` roles (PostgREST and the app's keys) can't read or write anything. The exceptions are `messages` and `chat_room_changes`, which members read through Realtime (thesis §3.3.4a, after Tabel 3.36), and Realtime's own `realtime.messages`, whose policies decide who may join a chat's private channel and send typing on it ([realtime.md § Typing](realtime.md#typing)). The migration that creates the chat tables also adds `messages` to the `supabase_realtime` publication ([realtime.md § Database setup](realtime.md#database-setup)):

```sql
create schema private;

create function private.is_chat_member(room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.chat_members m
    where m.chat_room_id = room_id
      and m.user_id = (select auth.uid())
  );
$$;

revoke execute on function private.is_chat_member(uuid) from public, anon;
grant usage on schema private to authenticated;
grant execute on function private.is_chat_member(uuid) to authenticated;

grant select on public.messages to authenticated;

create policy "members read messages"
  on public.messages
  for select
  to authenticated
  using (private.is_chat_member(chat_room_id));
```

| Element | Why |
| --- | --- |
| `security definer` function | A subquery in a policy runs with the rights of the role executing the query (`authenticated`), and RLS applies to it. `chat_members` has RLS with no policy, so a plain `exists (select … from chat_members …)` in the policy sees no rows and every member reads 0 messages. The function runs as its owner (`postgres`), which bypasses RLS on `chat_members` ([Supabase: RLS § Use security definer functions](https://supabase.com/docs/guides/database/postgres/row-level-security#use-security-definer-functions), [PostgreSQL: CREATE POLICY](https://www.postgresql.org/docs/current/sql-createpolicy.html)). |
| Schema `private` | Not in `api.schemas` (`supabase/config.jsonc` exposes `public` and `graphql_public`), so the Data API can't call the function as an RPC. |
| `set search_path = ''` | Fully qualified names only; a caller's `search_path` can't substitute another `chat_members` ([PostgreSQL: writing security definer functions safely](https://www.postgresql.org/docs/current/sql-createfunction.html#SQL-CREATEFUNCTION-SECURITY)). |
| `stable` | The result doesn't change within a statement. |
| `(select auth.uid())` | Evaluated once per statement instead of once per row ([Supabase: RLS performance](https://supabase.com/docs/guides/database/postgres/row-level-security#rls-performance-recommendations)). |
| Explicit `grant select` | Doesn't depend on the project's default privileges (`api.auto_expose_new_tables`). Other tables keep whatever the defaults grant, and RLS without a policy returns no rows from them. |

The migration `add_chat_live_status` narrows the policy to `using (private.is_chat_member(chat_room_id) and not private.is_message_hidden(id))`, so Realtime doesn't pass a member the messages hidden from them: a blocked sender's ([chats.md § Blocks](api/chats.md#blocks)) or one they deleted for themselves. `private.is_message_hidden(msg_id)` is `security definer` like `is_chat_member`, because `message_hides` has RLS with no policy, and it looks up `message_hides` by its primary key `(message_id, user_id)`. The same migration adds `private.can_read_chat_topic(topic)` and `private.can_type_in_chat_topic(topic)` and the two policies on `realtime.messages` ([realtime.md § Authorization](realtime.md#authorization)). All three functions are executable by `authenticated` only.

The migration `refuse_suspended_accounts_in_chat_rls` makes `is_chat_member` and `can_type_in_chat_topic` also need a live profile that isn't suspended (`deleted_at` null, `suspended_until` null or past), as `ProfileGuard` does on the API. A suspended or deleted account's access token works until it expires (`jwt_expiry` 3600 s), and through Realtime it would otherwise still receive messages and type ([social.md § Reviewing reports](api/social.md#reviewing-reports)). The profile is looked up by its primary key, joined to the member's row.

The migration `derive_archived_chats_in_rls` makes `can_type_in_chat_topic` read the session's status and the room's two people instead of `is_archived` and `chat_members` ([§ chat_rooms](#chat_rooms)).

`chat_room_changes` (migration `add_message_replies_reactions_hides`) has the same `grant select`, a policy "members read their rooms' changes" with the same `using (private.is_chat_member(chat_room_id))`, and its own line in the publication. `message_reactions`, `message_hides` and `message_mentions` have no policy: the app reads them through the API.

`chat_members` itself keeps RLS on with no policy. The integration tests check this path as `authenticated` with `request.jwt.claims` set, the way PostgREST and Realtime evaluate policies (`api/test/integration/messages-rls.integration-spec.ts`).

The API connects as `postgres`, the owner of the tables created by migrations. Table owners aren't subject to RLS unless `force row level security` is set, which Tikum doesn't use ([PostgreSQL: row security policies](https://www.postgresql.org/docs/current/ddl-rowsecurity.html)).

## Indexes

Summarised from the tables above. Every foreign key used in a join or a cascade has an index. Postgres doesn't create them automatically.

| Purpose | Index |
| --- | --- |
| Feed and search | `sessions (status, start_time)`, GiST `sessions (location)` |
| Recommendations | `user_interests (category_id, user_id)` |
| Area of a point, nearest areas, district filter | GiST `areas (boundary)`, `areas (district_code)` |
| Capacity and membership | unique `participations (session_id, user_id)`, `participations (session_id, status)`, `participations (user_id, status)`, unique `join_requests (session_id, user_id)`, `join_requests (user_id, status)` |
| Chat list and history | `chat_members (user_id)`, `messages (chat_room_id, sent_at desc, id desc)` |
| Notifications | `notifications (user_id, sent_at desc)`, partial unread |
| Friend pairs | unique `(least, greatest)` on `friendships` |
| The direct room of a pair | unique `(least, greatest)` on `chat_rooms`, partial |

## Migrations workflow

```bash
pnpm exec supabase migration new create_sessions   # supabase/migrations/<timestamp>_create_sessions.sql
# write the SQL: table, constraints, indexes, enable row level security
pnpm exec supabase db reset                        # rebuild local DB from all migrations + seed.sql
# regenerate the API types (below), adjust repositories, run tests
```

- One concern per migration. Applied migrations are never edited; fixes are new migrations.
- Every migration has to work with the API already running. The deploy applies migrations before it replaces the container, and a failed health check brings the previous image back without reverting them.
- Destructive changes (drop or rename a column or table) therefore take two pull requests: the first stops the API using the old column (for a rename, it adds and backfills the new one), the second drops it.
- A new `NOT NULL` column needs a default, or the running API's inserts fail until the new image starts.
- Hosted project: the server's deploy applies merged migrations with `supabase db push --remote=<DATABASE_URL>` once CI passes on `main`, right before it starts the new API image ([README § API image (deployment)](../../README.md#api-image-deployment); [Supabase: database migrations](https://supabase.com/docs/guides/deployment/database-migrations), [CLI reference](https://supabase.com/docs/reference/cli/introduction)). The "Deploy to production" option of Supabase's GitHub integration stays off: it applies migrations on every push to `main` without waiting for CI.

## Type generation

The API's Kysely table types are generated from the migrated local database with [kysely-codegen](https://github.com/RobinBlomberg/kysely-codegen), and committed with the migration that changed them:

```bash
pnpm exec supabase db reset
pnpm --filter api db:types
```

| Part | Value |
| --- | --- |
| Script | `db:types` in `api/package.json`: `kysely-codegen --url postgresql://postgres:postgres@127.0.0.1:54322/postgres --include-pattern 'public.*' --out-file src/database/database.types.ts`, then Prettier on the output |
| Output | `api/src/database/database.types.ts`, interface `DB`. Not edited by hand. |
| Alias | `api/src/database/executor.ts` exports `type Database = DB` next to `Executor`. Code imports `Database` from there, so the generated file stays untouched. |
| CI | The `db` job regenerates the file after applying the migrations and fails on `git diff --exit-code` ([CONTRIBUTING.md](../../CONTRIBUTING.md#database-changes)). |
 PostGIS `geography` columns have no TypeScript equivalent. Repositories read them as `ST_Y(location::geometry) as lat, ST_X(location::geometry) as lng` and write them with `` sql`ST_SetSRID(ST_MakePoint(${lng}, ${lat}), 4326)::geography` `` ([Kysely: raw SQL](https://kysely.dev/docs/recipes/raw-sql)).

## Connections

| Use | Connection |
| --- | --- |
| Local | `postgresql://postgres:postgres@127.0.0.1:54322/postgres` |
| Hosted API | Supavisor **session mode** (port 5432) or the direct connection. Not transaction mode (6543): pg-boss and long transactions with `FOR UPDATE` need a stable session. The direct connection is IPv6-only on Supabase, and the session pooler works over IPv4 ([Supabase: connecting to Postgres](https://supabase.com/docs/guides/database/connecting-to-postgres)). |

The API holds two pools of up to 10 connections each: Kysely's `pg.Pool` and pg-boss's own, both on `DATABASE_URL`. It also holds one more connection for pg-boss's LISTEN ([jobs.md § Setup](jobs.md#setup)), so it uses up to 21. pg-boss keeps its own because its schema migration runs multi-statement queries that Kysely returns no rows for; jobs are still created on Kysely's transaction through `fromKysely` ([jobs.md § Scheduling inside a transaction](jobs.md#scheduling-inside-a-transaction)).

Kysely's pool waits at most 5 s for a free connection or a new one (`connectionTimeoutMillis`). Each of its connections runs `SET statement_timeout = '10s'` and `SET idle_in_transaction_session_timeout = '15s'` in the pool's `onConnect` before first use, so a request can't keep a statement or an open transaction running long after the app's 20 s receive timeout has given up on it. They are set with SQL because the session pooler drops startup parameters: the `statement_timeout` client option and `options=-c …` arrive as the server defaults (2 min and none, checked on hosted 17 Dec 2026). A failed `SET` ends that connection and fails its checkout. A checkout that times out and a cancelled statement (`57014`) answer `500 INTERNAL_ERROR`. pg-boss's pool keeps the server defaults.

Kysely's pool keeps its connections open between requests, because opening one through the session pooler is slow: TCP, TLS, SCRAM authentication and the `SET`s take 25–40 ms, with a tail past 1 s. With pg-pool's default 10 s idle timeout, each request after a quiet spell and each 30 s health check opened new connections; in production (16–20 Dec 2026) requests after more than 60 s idle had a median of 393 ms against 15–30 ms otherwise, and Supavisor logged about 2,500 connects from the API in 24 h. The pool now opens 4 connections at startup, before the API listens, so the deploy's health check passes only once they exist. `min: 4` keeps those from idling out, since pg-pool's `min` stops eviction but opens nothing itself ([node-postgres: Pool](https://node-postgres.com/apis/pool)). Connections above 4 close after 5 min idle (`idleTimeoutMillis`). There is no maximum lifetime (`maxLifetimeSeconds`): the 4 open together, so they would expire together, and pg-pool opens nothing until a checkout needs it. TCP keepalive starts after 30 s idle (`keepAlive`, `keepAliveInitialDelayMillis`), so a connection that sits unused stays open across NAT and firewall idle timeouts, and an idle connection that dies is dropped from the pool (its `error` event) rather than handed to a request. pg-boss's pool gets the same idle timeout and keepalive, without `min` or the startup warm-up: pg-boss spreads its whole configuration into `pg.Pool` (`DbDefault` in pg-boss 12.38.2), though its constructor documents only `max` and `connectionTimeoutMillis` of the pool options ([pg-boss: constructor](https://pgboss.io/api/constructor)). Its polling and maintenance then reuse open connections, where they reconnected after every 10 s quiet spell (about 2,300 connects in 24 h in production).

## Seed data

`supabase/seed.sql` runs after migrations on `supabase db reset`. Data the hosted project also needs comes from migrations, because seed files don't run there.

| Data | Source |
| --- | --- |
| `categories` | The 7 categories of [reference-data.md § Category rules](api/reference-data.md#category-rules), ids 1–7 in this order: `sports`, `games`, `automotive`, `food_drinks`, `entertainment`, `creative_learning`, `others`. Inserted by the migration `insert_categories`, not by `seed.sql`. |
| `districts`, `areas` | The whole provinces of DKI Jakarta, Jawa Barat and Banten: 826 kecamatan and their 7,776 kelurahan/desa, inserted by the migration `import_districts_and_areas`. The whole provinces, not only South Jakarta and South Tangerang, because venues near the edge lie outside them (BSD Green Office Park is in Cisauk, Kabupaten Tangerang); where Tikum is promoted isn't a database limit. Codes and names: [cahyadsn/wilayah](https://github.com/cahyadsn/wilayah) `db/wilayah.sql` (Kepmendagri No 300.2.2-2430 Tahun 2025, MIT). Centre points: `lat`/`lng` of [cahyadsn/wilayah_boundaries](https://github.com/cahyadsn/wilayah_boundaries) `db/kec/` and `db/kel/` (MIT). Boundaries: the `path` of the same `db/kel/` files, added by the migration `add_area_boundaries` (about 13 MB in the database). The commit SHAs and the licence notice are in the migrations' headers. Generated once from those files, never by executing their SQL. The 73 kelurahan/desa of the former development subset in `seed.sql` (10 kecamatan around South Jakarta and South Tangerang) come first, so they keep their ids, and the hosted project, which had them from the seed, skips them. |
| Sample users and sessions | Local only. Users are created through the Auth admin API by a script, because `auth.users` rows need hashed passwords. |
