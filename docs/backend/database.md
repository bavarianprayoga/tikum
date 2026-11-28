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
| Keys | `uuid` primary keys with `default gen_random_uuid()`, except `categories` and `areas` (`integer generated always as identity`). |
| Time | `timestamptz` everywhere, written as UTC instants. `created_at default now()`. |
| Enumerations | `text` with a `check (col in (…))` constraint, not Postgres enum types: adding a value is a one-line migration and needs no `ALTER TYPE` outside a transaction. |
| Booleans | `not null` with a default. |
| Location | `geography(Point, 4326)`. Lat/lng are converted at the repository boundary. |
| Foreign keys | Explicit `on delete`. `cascade` only for pure children (`message_attachments` → `messages`, `chat_members` → `chat_rooms`, `user_interests` → `profiles`). Everything else is `restrict` or `set null`. |
| RLS | Enabled on every table in the migration that creates it ([Row level security](#row-level-security)). |

Extensions: `postgis` (in the `extensions` schema on Supabase), `pg_trgm` (keyword search), `pgcrypto` (available by default, `gen_random_uuid()` is built in from Postgres 13).

## Tables

Columns are as in the thesis. Below are the constraints and indexes each table adds, plus columns proposed in [Proposed additions](#proposed-additions) (marked ⊕).

### `profiles`

| Column | Type | Constraints |
| --- | --- | --- |
| `id` | uuid | PK, FK → `auth.users(id) on delete cascade` |
| `username` | text | not null, `check (username ~ '^[a-z0-9][a-z0-9._]{2,29}$')`, unique index on `lower(username)` |
| `name` | text | not null, `check (char_length(name) between 1 and 50)` |
| `photo_path` | text | null |
| `home_area_id` | integer | FK → `areas(id) on delete set null` |
| `language` | text | not null default `'en'`, check in (`en`, `id`) |
| `text_size` | text | not null default `'default'`, check in (`small`, `default`, `large`, `extra_large`) |
| `theme` | text | not null default `'dark'`, check in (`dark`, `light`, `system`) |
| `message_permission` | text | not null default `'everyone'`, check in (`everyone`, `friends`, `nobody`) |
| `created_at` | timestamptz | not null default now() |

Email and password live in `auth.users`, managed by Supabase Auth (thesis note before Tabel 3.18). The cascade only fires on a hard delete of the Auth user. Account deletion soft-deletes it instead, so the anonymised profile stays referenced by messages and past sessions ([me.md](api/me.md#delete-me)).

### `categories`

`id` identity PK, `name` text not null, `slug` text not null unique. Seeded ([Seed data](#seed-data)).

### `user_interests`

PK (`user_id`, `category_id`). `user_id` FK → `profiles on delete cascade`, `category_id` FK → `categories`.

### `areas`

| Column | Type | Constraints |
| --- | --- | --- |
| `id` | integer | identity PK |
| ⊕ `code` | text | not null unique, Kemendagri kode wilayah `NN.NN.NN.NNNN` |
| `name` | text | not null (kelurahan) |
| `district` | text | not null (kecamatan) |
| `city` | text | not null |
| ⊕ `city_type` | text | not null, check in (`kota`, `kabupaten`) |
| `center` | geography(Point, 4326) | not null |

Indexes: GiST on `center` (nearest-area KNN), btree on `left(code, 8)` (district filter), btree on (`city`, `name`) (matching).

`city` is denormalised (it follows from `district`), as the thesis justifies after Tabel 3.34.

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

`id` uuid PK. `session_id` FK → `sessions`, `user_id` FK → `profiles`, both not null, **unique (`session_id`, `user_id`)**. `status` check in (`pending`, `joined`, `left`, `rejected`, `expired`). `joined_at` timestamptz, `check ((status = 'joined') <= (joined_at is not null))`. `attended` boolean null.

Indexes: (`session_id`, `status`) for counts, (`user_id`, `status`) for the Sessions tab and attendance records.

### `invitations`

`id` uuid PK. `session_id`, `user_id` not null FKs. `source` check in (`reschedule`, `friend`). `status` check in (`pending`, `accepted`, `declined`, `expired`). `sent_at` not null default now().

Indexes: **unique (`session_id`, `user_id`) where `status = 'pending'`** (one open invitation per person and session), (`user_id`, `status`).

### `chat_rooms`

`id` uuid PK. `type` check in (`session`, `direct`, `group`). `session_id` unique FK → `sessions`, with `check ((type = 'session') = (session_id is not null))`. `name` text, `check (type = 'group' or name is null)`. `request_status` check in (`pending`, `accepted`, `declined`), `check (type = 'direct' or request_status is null)`. `is_archived` boolean not null default false. `created_at`.

A direct room per pair of users is unique, but no column carries the pair. The API serialises creation with `pg_advisory_xact_lock(hashtextextended(least(a,b)::text || greatest(a,b)::text, 0))` and looks up an existing room inside the lock.

### `chat_members`

PK (`chat_room_id`, `user_id`). `chat_room_id` FK on delete cascade. `is_muted` boolean not null default false. `joined_at` not null default now(). `last_read_at` timestamptz null.

Index: (`user_id`) for the Inbox. The PK serves the RLS policy's lookup.

### `messages`

`id` uuid PK, **client-generated** (no default is relied upon). `chat_room_id`, `sender_id` not null FKs. `content` text, `check (char_length(content) <= 4000)`. `sent_at` not null default now(). `unsent_at` null, `check (unsent_at is null or content is null)`.

Index: (`chat_room_id`, `sent_at` desc, `id` desc) for history pages and last-message lookups.

### `message_attachments`

`id` uuid PK. `message_id` FK on delete cascade. `file_path` text not null unique. `media_type` check in (`photo`, `video`). ⊕ `thumbnail_path` text, `check ((media_type = 'video') = (thumbnail_path is not null))`. ⊕ `duration_seconds` integer `check (media_type = 'photo' or duration_seconds between 1 and 60)`. ⊕ `width`, `height` integer, positive.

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

`id` uuid PK. `user_id` not null FK on delete cascade. `token` text not null unique. `updated_at` not null default now().

### `notification_settings`

PK (`user_id`, `channel`, `type`). `channel` check in (`push`, `email`). `type` check in (`session_updates`, `reminders`, `messages`, `invitations`, `recommendations`). `check (channel = 'push' or type in ('session_updates', 'reminders', 'invitations'))`: no email for messages or recommendations (design decision 2.3). `is_enabled` boolean not null.

## Proposed additions

Columns not in thesis §3.3.4. Each one is needed by a rule in the design decisions or the location resolver. Update Tabel 3.18–3.34 or drop the feature.

| Column | Needed for |
| --- | --- |
| `sessions.place_id` | The Google place, for the Maps link and re-fetching details. Google allows storing it indefinitely (location resolver §6, §9). |
| `sessions.updated_at` | Drafts listed newest-edited first with "last edited" (design decision 5.8). |
| `areas.code` | Idempotent imports from the Kemendagri dataset, and the kecamatan code that the area filter uses (names repeat across cities). |
| `areas.city_type` | Telling Kota Tangerang from Kabupaten Tangerang when matching Google addresses (location resolver §5.2). |
| `message_attachments.thumbnail_path`, `duration_seconds`, `width`, `height` | Poster frame and length in the video bubble, the 60-second limit, layout before media loads (design decisions 13 and 16). |
| `notifications.actor_id` | Avatar on friend and invitation notifications, and finding the friendship or request to act on. |
| `reports.details` | "Details (optional)" in the report sheet. |
| `reports.hide_session` | "Hide this session" in the session report sheet (design decision 10). |

Also the reserved value `cancel_reason = 'under_minimum'` for system cancellations (no column).

## Row level security

RLS is enabled on every table with no policies, so the `anon` and `authenticated` roles (PostgREST and the app's keys) can't read or write anything. The single exception is `messages`, which members read through Realtime (thesis §3.3.4a, after Tabel 3.34):

```sql
alter table public.messages enable row level security;

create policy "members read messages"
  on public.messages
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.chat_members m
      where m.chat_room_id = messages.chat_room_id
        and m.user_id = (select auth.uid())
    )
  );
```

`(select auth.uid())` is evaluated once per statement instead of once per row ([Supabase: RLS performance](https://supabase.com/docs/guides/database/postgres/row-level-security#rls-performance-recommendations)). `chat_members` itself keeps RLS on with no policy. The subquery in the policy runs with the policy owner's rights, so it doesn't need a policy of its own.

The API connects as `postgres`, the owner of the tables created by migrations. Table owners aren't subject to RLS unless `force row level security` is set, which Tikum doesn't use ([PostgreSQL: row security policies](https://www.postgresql.org/docs/current/ddl-rowsecurity.html)).

## Indexes

Summarised from the tables above. Every foreign key used in a join or a cascade has an index. Postgres doesn't create them automatically.

| Purpose | Index |
| --- | --- |
| Feed and search | `sessions (status, start_time)`, GiST `sessions (location)`, trigram GIN on `sessions (name)`, `(place_name)`, `(custom_category)` |
| Nearest area | GiST `areas (center)` |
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

The API's Kysely `Database` interface is generated from the migrated local database with [kysely-codegen](https://github.com/RobinBlomberg/kysely-codegen), and committed with the migration that changed it:

```bash
pnpm --filter api exec kysely-codegen \
  --url postgresql://postgres:postgres@127.0.0.1:54322/postgres \
  --include-pattern 'public.*' \
  --out-file src/database/database.types.ts
```

This becomes a package script when the data layer lands. PostGIS `geography` columns have no TypeScript equivalent. Repositories read them as `ST_Y(location::geometry) as lat, ST_X(location::geometry) as lng` and write them with `` sql`ST_SetSRID(ST_MakePoint(${lng}, ${lat}), 4326)::geography` `` ([Kysely: raw SQL](https://kysely.dev/docs/recipes/raw-sql)).

## Connections

| Use | Connection |
| --- | --- |
| Local | `postgresql://postgres:postgres@127.0.0.1:54322/postgres` |
| Hosted API | Supavisor **session mode** (port 5432) or the direct connection. Not transaction mode (6543): pg-boss and long transactions with `FOR UPDATE` need a stable session. The direct connection is IPv6-only on Supabase, and the session pooler works over IPv4 ([Supabase: connecting to Postgres](https://supabase.com/docs/guides/database/connecting-to-postgres)). |

The API holds one `pg.Pool` (max 10 connections) shared by Kysely and pg-boss.

## Seed data

`supabase/seed.sql` runs after migrations on `supabase db reset`.

| Data | Source |
| --- | --- |
| `categories` | The 7 categories of design decision 1.1: `sports`, `games`, `automotive`, `food_drinks`, `entertainment`, `creative_learning`, `others`. Also inserted by a migration for the hosted project, because seed files don't run there. |
| `areas` | Kemendagri wilayah dataset for DKI Jakarta, Banten and Jawa Barat (location resolver §4). The source of kelurahan centre points is an open item there. |
| Sample users and sessions | Local only. Users are created through the Auth admin API by a script, because `auth.users` rows need hashed passwords. |
