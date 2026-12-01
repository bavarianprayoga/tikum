# Database

PostgreSQL 17 with PostGIS, provided by Supabase. The schema is derived from the class diagram (thesis Gambar 3.21) using Tegarden et al.'s class-to-table mapping, and documented in thesis §3.3.4a (Tabel 3.17–3.34, ERD Gambar 3.44). This page adds the physical details the thesis leaves out: constraints, indexes, RLS, and the workflow.

## Ownership

- **Schema:** SQL migrations in `supabase/migrations/` only. The Supabase CLI applies them locally (`supabase db reset`) and to the hosted project (`supabase db push`). No ORM, no dashboard edits, no API-generated migrations ([CONTRIBUTING.md](../../CONTRIBUTING.md#database-changes)).
- **Data:** the API is the only writer, and the only reader except for Realtime on `messages`. The app never queries tables through PostgREST.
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

Extensions: `postgis` and `pg_trgm` (keyword search), both created `with schema extensions` as Supabase recommends, so migrations write `extensions.geography` and `extensions.gin_trgm_ops`. `gen_random_uuid()` is built in from Postgres 13 and needs no extension ([Supabase: Postgres extensions](https://supabase.com/docs/guides/database/extensions)).

## Tables

Columns are as in the thesis. Below are the constraints and indexes each table adds, plus columns proposed in [Proposed additions](#proposed-additions) (marked ⊕).

### `profiles`

| Column | Type | Constraints |
| --- | --- | --- |
| `id` | uuid | PK, FK → `auth.users(id) on delete cascade` |
| `username` | text | not null, `check (deleted_at is not null or username ~ '^[a-z0-9][a-z0-9._]{2,29}$')`, unique index on `lower(username)` |
| `name` | text | not null, `check (char_length(name) between 1 and 50)` |
| `photo_path` | text | null |
| ⊕ `home_district_code` | text | FK → `districts(code) on delete set null`. Replaces the thesis's `home_area_id`. |
| `language` | text | not null default `'en'`, check in (`en`, `id`) |
| `text_size` | text | not null default `'default'`, check in (`small`, `default`, `large`, `extra_large`) |
| `theme` | text | not null default `'dark'`, check in (`dark`, `light`, `system`) |
| `message_permission` | text | not null default `'everyone'`, check in (`everyone`, `friends`, `nobody`) |
| `created_at` | timestamptz | not null default now() |
| ⊕ `deleted_at` | timestamptz | null. Set when the account is deleted. |

Email and password live in `auth.users`, managed by Supabase Auth (thesis note before Tabel 3.18). The cascade only fires on a hard delete of the Auth user. Account deletion soft-deletes it instead, so the anonymised profile stays referenced by messages and past sessions ([me.md](api/me.md#delete-me)). The anonymised username `deleted-<short id>` contains `-`, which the pattern excludes, so it's only valid with `deleted_at` set and no live user can register it.

### `categories`

`id` identity PK, `name` text not null, `slug` text not null unique. Seeded ([Seed data](#seed-data)).

### `user_interests`

PK (`user_id`, `category_id`). `user_id` FK → `profiles on delete cascade`, `category_id` FK → `categories`.

### `districts`

⊕ Proposed table. One row per kecamatan. The Home area (design decision 11, location resolver §8) and the Area filter work at this level.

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
| ⊕ `code` | text | not null unique, Kemendagri kode wilayah `NN.NN.NN.NNNN`, `check (code ~ '^\d{2}\.\d{2}\.\d{2}\.\d{4}$')` |
| ⊕ `district_code` | text | not null, FK → `districts(code) on delete restrict`, `check (left(code, 8) = district_code)` |
| `name` | text | not null (kelurahan) |
| `district` | text | not null (kecamatan) |
| `city` | text | not null |
| `center` | geography(Point, 4326) | not null |

Indexes: GiST on `center` (nearest-area KNN), btree on `district_code` (district filter and the foreign key), btree on (`city`, `name`) (matching).

`district` and `city` are denormalised (they follow from `district_code`), as the thesis justifies for `city` after Tabel 3.34. The import writes them from the same Kemendagri rows as `districts`.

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
| ⊕ `place_id` | text | Google place id |
| `location` | geography(Point, 4326) | |
| `location_note` | text | `check (char_length(location_note) <= 200)` |
| `fee_type` | text | check in (`free`, `per_person`, `split_total`) |
| `fee_amount` | integer | not null default 0, `check (fee_amount >= 0)`, `check (fee_type <> 'free' or fee_amount = 0)` |
| `min_participants`, `max_participants` | integer | `check (min_participants >= 2 and min_participants <= max_participants and max_participants <= 100)` |
| `reserved_slots` | integer | not null default 0, `check (reserved_slots >= 0 and reserved_slots < max_participants)` |
| `privacy` | text | check in (`open`, `request`, `friend_only`) |
| `auto_cancel` | boolean | not null default false |
| `confirmation_deadline` | timestamptz | `check (confirmation_deadline <= start_time - interval '1 hour')` |
| `status` | text | not null, check in (`draft`, `open`, `confirmed`, `cancelled`, `rescheduled`, `finished`) |
| `cancel_reason` | text | `check ((status = 'cancelled') = (cancel_reason is not null))` |
| `rescheduled_from_id` | uuid | unique, FK → `sessions(id)` |
| `created_at` | timestamptz | not null default now() |
| ⊕ `updated_at` | timestamptz | not null default now(), set by the API on every update |

A check constraint makes every non-draft row complete: `status = 'draft' or (name, category_id, area_id, start_time, end_time, confirmation_deadline, place_name, address, location, fee_type, min_participants, max_participants, privacy) are all not null`.

Rules that depend on the clock (`start_time ≥ now + 1 h`) or on other rows (capacity, the 6 nearest areas) are checked in the API, not in constraints.

Indexes: (`status`, `start_time`) for feeds and search, GiST on `location`, (`host_id`, `start_time`), (`host_id`, `updated_at`) where `status = 'draft'`, GIN `gin_trgm_ops` on `name`, `place_name` and `custom_category`.

### `participations`

`id` uuid PK. `session_id` FK → `sessions`, `user_id` FK → `profiles`, both not null, **unique (`session_id`, `user_id`)**. `status` check in (`pending`, `joined`, `left`, `rejected`, `expired`). `joined_at` timestamptz, `check ((status = 'joined') <= (joined_at is not null))`. ⊕ `requested_at` timestamptz, when the status last became `pending`, ⊕ `check ((status = 'pending') <= (requested_at is not null))`. `attended` boolean null.

Indexes: (`session_id`, `status`) for counts, (`user_id`, `status`) for the Sessions tab and attendance records.

### `invitations`

`id` uuid PK. `session_id`, `user_id` not null FKs. `source` check in (`reschedule`, `friend`). `status` check in (`pending`, `accepted`, `declined`, `expired`). `sent_at` not null default now().

Indexes: **unique (`session_id`, `user_id`) where `status = 'pending'`** (one open invitation per person and session), (`user_id`, `status`).

### `session_reminders`

⊕ Proposed table. One row per `session-reminder` job that sent its notifications, inserted in the same transaction, so a retry sends nothing ([jobs.md § Idempotency](jobs.md#idempotency)). PK (`session_id`, `kind`, `expected_at`). `session_id` FK on delete cascade. `kind` check in (`deadline_3h`, `start_24h`, `start_1h`). `expected_at` timestamptz not null: the instant the job was scheduled for, so a reminder moved by a deadline edit is a new row.

### `chat_rooms`

`id` uuid PK. `type` check in (`session`, `direct`, `group`). `session_id` unique FK → `sessions`, with `check ((type = 'session') = (session_id is not null))`. `name` text, ⊕ `check ((type = 'group') = (name is not null))` and ⊕ `check (char_length(name) between 1 and 50)`: every group has a name, no other room has one. `request_status` check in (`pending`, `accepted`, `declined`), `check (type = 'direct' or request_status is null)`. `is_archived` boolean not null default false. ⊕ `created_by` uuid not null, FK → `profiles`: the user who started the room (the host for a session chat). `created_at`.

A direct room per pair of users is unique, but no column carries the pair. The API serialises creation with `pg_advisory_xact_lock(hashtextextended(least(a,b)::text || greatest(a,b)::text, 0))` and looks up an existing room inside the lock. The same key is the API's pair lock (`lockPair`, [architecture.md § Persistence](architecture.md#persistence)), which friend requests and blocks take too, so every pair-level operation on two users is serialised on one lock.

### `chat_members`

PK (`chat_room_id`, `user_id`). `chat_room_id` FK on delete cascade. `is_muted` boolean not null default false. `joined_at` not null default now(). `last_read_at` timestamptz null.

Index: (`user_id`) for the Inbox. The PK serves the RLS policy's lookup.

### `messages`

`id` uuid PK, **client-generated** for text messages (no default is relied upon). `chat_room_id`, `sender_id` not null FKs. `content` text, `check (char_length(content) <= 4000)`. `sent_at` not null default clock_timestamp(): the time of the insert, which the API makes under the room's row lock, so within a room `sent_at` follows commit order ([chats.md § GET /chats/{id}/messages](api/chats.md#get-chatsidmessages)). `unsent_at` null, `check (unsent_at is null or content is null)`.

System messages are the centred event lines in a chat ("Bima joined the session", [chats.md § System messages](api/chats.md#system-messages)):

| Column | Type | Constraints |
| --- | --- | --- |
| ⊕ `kind` | text | not null default `'text'`, check in (`text`, `system`) |
| ⊕ `event` | text | check in (`group_created`, `member_added`, `joined_session`, `left_session`, `rescheduled`, `cancelled`); `check ((kind = 'system') = (event is not null))` |
| ⊕ `subject_id` | uuid | FK → `profiles`, null. The second person (who was added). `check ((event is not distinct from 'member_added') = (subject_id is not null))` |

`check (kind = 'text' or content is null)`: a system message carries no text, the app renders the line in the reader's language. `sender_id` is the actor.

Index: (`chat_room_id`, `sent_at` desc, `id` desc) for history pages and last-message lookups.

### `message_attachments`

`id` uuid PK. `message_id` FK on delete cascade. `file_path` text not null unique. `media_type` check in (`photo`, `video`). ⊕ `thumbnail_path` text, `check ((media_type = 'video') = (thumbnail_path is not null))`. ⊕ `duration_seconds` integer `check (media_type = 'photo' or duration_seconds between 1 and 60)`. ⊕ `width`, `height` integer, positive. ⊕ `position` smallint not null, `check (position >= 0)`, **unique (`message_id`, `position`)**: the attachment's index in the array the sender posted.

Index: (`message_id`) for the cascade and the attachment lookup.

At most 10 per message (Tabel 3.28 note), checked in the API inside the sending transaction.

### `notifications`

`id` uuid PK. `user_id` not null FK. `session_id` FK → `sessions` null. ⊕ `actor_id` FK → `profiles` null. `type` text not null (catalogue in [notifications.md](notifications.md#types), enforced by a check). `content` text not null. `is_read` boolean not null default false. `sent_at` not null default now().

Indexes: (`user_id`, `sent_at` desc), partial (`user_id`) where `not is_read` for unread counts.

### `reports`

`id` uuid PK. `reporter_id` not null FK. `message_id`, `session_id`, `user_id` null FKs with **`check (num_nonnulls(message_id, session_id, user_id) = 1)`** (Tabel 3.30 note). `reason` text not null. ⊕ `details` text `check (char_length(details) <= 500)`. ⊕ `hide_session` boolean not null default false, `check (session_id is not null or not hide_session)`. `status` check in (`pending`, `reviewed`), default `pending`. `created_at`.

Index: (`reporter_id`, `session_id`) where `hide_session` (feed exclusion).

### `blocks`

`id` uuid PK. `blocker_id`, `blocked_id` not null FKs, `check (blocker_id <> blocked_id)`, unique (`blocker_id`, `blocked_id`). `created_at`. Index on (`blocked_id`) for the reverse lookup.

### `friendships`

`id` uuid PK. `requester_id`, `addressee_id` not null FKs, `check (requester_id <> addressee_id)`. `status` check in (`pending`, `accepted`). `created_at`. **Unique index on (`least(requester_id, addressee_id)`, `greatest(requester_id, addressee_id)`)**: one row per pair regardless of direction (design decision 13). Indexes on (`addressee_id`, `status`), (`requester_id`, `status`).

### `device_tokens`

`id` uuid PK. `user_id` not null FK on delete cascade. `token` text not null unique. `updated_at` not null default now(). Index on (`user_id`) for delivery and the cascade.

### `notification_settings`

PK (`user_id`, `channel`, `type`). `channel` check in (`push`, `email`). `type` check in (`session_updates`, `reminders`, `messages`, `invitations`, `recommendations`). `check (channel = 'push' or type in ('session_updates', 'reminders', 'invitations'))`: no email for messages or recommendations (design decision 2.3). `is_enabled` boolean not null.

## Proposed additions

Tables, columns and checks not in thesis §3.3.4. Each one is needed by a rule in the design decisions, the location resolver or the app's screens. Update Tabel 3.18–3.34 or drop the feature.

| Column | Needed for |
| --- | --- |
| `sessions.place_id` | The Google place, for the Maps link and re-fetching details. Google allows storing it indefinitely (location resolver §6, §9). |
| `sessions.updated_at` | Drafts listed newest-edited first with "last edited" (design decision 5.8). |
| `areas.code` | Idempotent imports from the Kemendagri dataset, and the kecamatan code that the area filter uses (names repeat across cities). |
| `districts` (table), `areas.district_code` | The Home area is a kecamatan (design decision 11, location resolver §8) and the Area filter matches per kecamatan. A table gives the kecamatan a key, a centre for distances from home, and one place for the city's type and label. Replaces the expression index on `left(areas.code, 8)`. |
| `districts.city_type` | Telling Kota Tangerang from Kabupaten Tangerang when matching Google addresses (location resolver §5.2). |
| `districts.city_label` | The English city label the app shows (`South Jakarta`, `Tangerang Regency`), stored once instead of mapped in the app. |
| `profiles.home_district_code` | Replaces `home_area_id`: the home area is a kecamatan, not a kelurahan. |
| `profiles.deleted_at` | Account deletion ([me.md § DELETE /me](api/me.md#delete-me)): keeps the anonymised profile apart from live ones, lets the username check accept `deleted-<short id>`, and lets `ProfileGuard` reject the deleted user's remaining tokens. |
| `session_reminders` (table) | Sending each reminder once when its job is retried after committing ([jobs.md § Idempotency](jobs.md#idempotency)). The feed can't tell reminder kinds apart, so two kinds due at the same instant would block each other. |
| `participations.requested_at` | The host's join requests, oldest first ([participation.md § GET /sessions/{id}/participants](api/participation.md#get-sessionsidparticipants)). |
| `chat_rooms.created_by` | Who started the room. `is_incoming_request` and the Requests filter compare it with the caller. |
| `chat_rooms` name checks | Every group needs a name (`POST /chats` requires 1–50 characters); the thesis's check only forbade names on other types. |
| `messages.kind`, `event`, `subject_id` | System messages in chat ("Bima joined the session", "Bima added Sari to the group"), shown by the app's chat screens. |
| `message_attachments.thumbnail_path`, `duration_seconds`, `width`, `height` | Poster frame and length in the video bubble, the 60-second limit, layout before media loads (design decisions 13 and 16). |
| `message_attachments.position` | Showing a message's photos and videos in the order the sender picked them. |
| `notifications.actor_id` | Avatar on friend and invitation notifications, and finding the friendship or request to act on. |
| `reports.details` | "Details (optional)" in the report sheet. |
| `reports.hide_session` | "Hide this session" in the session report sheet (design decision 10). |

Also the reserved value `cancel_reason = 'under_minimum'` for system cancellations (no column).

## Row level security

RLS is enabled on every table with no policies, so the `anon` and `authenticated` roles (PostgREST and the app's keys) can't read or write anything. The single exception is `messages`, which members read through Realtime (thesis §3.3.4a, after Tabel 3.34). The migration that creates the chat tables also adds `messages` to the `supabase_realtime` publication ([realtime.md § Database setup](realtime.md#database-setup)):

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
| ⊕ `security definer` function | A subquery in a policy runs with the rights of the role executing the query (`authenticated`), and RLS applies to it. `chat_members` has RLS with no policy, so a plain `exists (select … from chat_members …)` in the policy sees no rows and every member reads 0 messages. The function runs as its owner (`postgres`), which bypasses RLS on `chat_members` ([Supabase: RLS § Use security definer functions](https://supabase.com/docs/guides/database/postgres/row-level-security#use-security-definer-functions), [PostgreSQL: CREATE POLICY](https://www.postgresql.org/docs/current/sql-createpolicy.html)). |
| Schema `private` | Not in `api.schemas` (`supabase/config.jsonc` exposes `public` and `graphql_public`), so the Data API can't call the function as an RPC. |
| `set search_path = ''` | Fully qualified names only; a caller's `search_path` can't substitute another `chat_members` ([PostgreSQL: writing security definer functions safely](https://www.postgresql.org/docs/current/sql-createfunction.html#SQL-CREATEFUNCTION-SECURITY)). |
| `stable` | The result doesn't change within a statement. |
| `(select auth.uid())` | Evaluated once per statement instead of once per row ([Supabase: RLS performance](https://supabase.com/docs/guides/database/postgres/row-level-security#rls-performance-recommendations)). |
| Explicit `grant select` | Doesn't depend on the project's default privileges (`api.auto_expose_new_tables`). Other tables keep whatever the defaults grant, and RLS without a policy returns no rows from them. |

`chat_members` itself keeps RLS on with no policy. The integration tests check this path as `authenticated` with `request.jwt.claims` set, the way PostgREST and Realtime evaluate policies (`api/test/integration/messages-rls.integration-spec.ts`).

The API connects as `postgres`, the owner of the tables created by migrations. Table owners aren't subject to RLS unless `force row level security` is set, which Tikum doesn't use ([PostgreSQL: row security policies](https://www.postgresql.org/docs/current/ddl-rowsecurity.html)).

## Indexes

Summarised from the tables above. Every foreign key used in a join or a cascade has an index. Postgres doesn't create them automatically.

| Purpose | Index |
| --- | --- |
| Feed and search | `sessions (status, start_time)`, GiST `sessions (location)`, trigram GIN on `sessions (name)`, `(place_name)`, `(custom_category)` |
| Nearest area, district filter | GiST `areas (center)`, `areas (district_code)` |
| Capacity and membership | unique `participations (session_id, user_id)`, `participations (session_id, status)`, `participations (user_id, status)` |
| Inbox and history | `chat_members (user_id)`, `messages (chat_room_id, sent_at desc, id desc)` |
| Notifications | `notifications (user_id, sent_at desc)`, partial unread |
| Friend pairs | unique `(least, greatest)` on `friendships` |

## Migrations workflow

```bash
pnpm exec supabase migration new create_sessions   # supabase/migrations/<timestamp>_create_sessions.sql
# write the SQL: table, constraints, indexes, enable row level security
pnpm exec supabase db reset                        # rebuild local DB from all migrations + seed.sql
# regenerate the API types (below), adjust repositories, run tests
```

- One concern per migration. Applied migrations are never edited; fixes are new migrations.
- Destructive changes (drop or rename a column) go in two steps across releases: add and backfill, deploy code that stops using the old column, then drop.
- Hosted project: after merge, from an up-to-date `main`: `pnpm exec supabase link --project-ref <ref>` once, then `pnpm exec supabase db push` ([Supabase: database migrations](https://supabase.com/docs/guides/deployment/database-migrations), [CLI reference](https://supabase.com/docs/reference/cli/introduction)).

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

The API holds two pools of up to 10 connections each: Kysely's `pg.Pool` and pg-boss's own, both on `DATABASE_URL`. pg-boss keeps its own because its schema migration runs multi-statement queries that Kysely returns no rows for; jobs are still created on Kysely's transaction through `fromKysely` ([jobs.md § Scheduling inside a transaction](jobs.md#scheduling-inside-a-transaction)).

## Seed data

`supabase/seed.sql` runs after migrations on `supabase db reset`. Data the hosted project also needs comes from migrations, because seed files don't run there.

| Data | Source |
| --- | --- |
| `categories` | The 7 categories of design decision 1.1, ids 1–7 in this order: `sports`, `games`, `automotive`, `food_drinks`, `entertainment`, `creative_learning`, `others`. Inserted by the migration `insert_categories`, not by `seed.sql`. |
| `districts`, `areas` | Development subset in `seed.sql`: 10 kecamatan and their 73 kelurahan/desa. Jakarta Selatan: Mampang Prapatan, Kebayoran Lama, Cilandak, Kebayoran Baru. Kota Tangerang Selatan: Serpong, Serpong Utara, Pondok Aren. Kabupaten Tangerang: Cisauk, Kelapa Dua. Kota Tangerang: Ciledug. Codes and names: [cahyadsn/wilayah](https://github.com/cahyadsn/wilayah) `db/wilayah.sql` (Kepmendagri No 300.2.2-2430 Tahun 2025, MIT). Centre points: `lat`/`lng` of [cahyadsn/wilayah_boundaries](https://github.com/cahyadsn/wilayah_boundaries) `db/kec/` and `db/kel/` (MIT). The commit SHAs and the licence notice are in the file header. Generated once from those files, never by executing their SQL. The full import for DKI Jakarta, Banten and Jawa Barat (location resolver §4) is still to do, and has to reach the hosted project through a migration. |
| Sample users and sessions | Local only. Users are created through the Auth admin API by a script, because `auth.users` rows need hashed passwords. |
