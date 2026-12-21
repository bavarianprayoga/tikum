# API performance harness

Measures the read-only API endpoints under load on an isolated copy of the stack, and locks their responses so a performance change cannot quietly change behaviour. A fix is kept only when its p99 improves by more than the noise floor (see [Noise floor](#noise-floor)) and `contract.sh check` still passes.

Nothing here talks to production. The scripts refuse API ports 8080 and 3000 and Postgres ports 5432x. They use only the `tikum-perf` Supabase project (ports 5532x), the `tikum-perf-toxiproxy` and `tikum-perf-api` containers, and state under `~/.cache/tikum-perf`. The shared local stack (project `tikum`, 5432x) and `api/.env*` are never read. Every load run and contract check holds `~/.cache/tikum-perf.lock`, so runs never overlap.

## Commands

| Step | Command (from the repo root) | Time |
| --- | --- | --- |
| Tools (once) | `api/perf/tools.sh` | 10 s |
| Stack up | `api/perf/stack.sh up` | ~30 s, 2 min from cold images |
| Seed | `api/perf/seed.sh` (`--check` to enforce foreign keys and triggers) | ~32 s (~50 s with `--check`) |
| Build and run a commit | `api/perf/api.sh up <ref>` (default `HEAD`) | ~60 s build, 10 s start |
| Isolated suite | `api/perf/run.sh isolated --rate 15` | ~35 min |
| Mixed suite | `api/perf/run.sh mixed --rate <N>` | ~5 min |
| Mixed with the contract under load | `api/perf/run.sh mixed --rate <N> --contract` | ~5 min |
| Knee search | `api/perf/run.sh steps --steps 40,80,120,160` | 1 min per step |
| Contract check | `api/perf/contract.sh check` | ~40 s |
| Compare runs | `node api/perf/report.mjs compare <run-dir> <run-dir>` | |
| Teardown | `api/perf/stack.sh down` | 15 s |

`run.sh` re-seeds, restarts the API container and re-applies the proxy before every run, unless `--no-seed` or `--keep-api` is given. Each run writes a directory under `~/.cache/tikum-perf/runs/<UTC time>-<mode>[-label]/`:

- `summary.json`: k6's summary.
- `report.md`: per-endpoint tables.
- `meta.json`: API revision, seed T0, rates, k6 version, harness commit and whether `api/perf` was dirty.
- `host-before.txt`, `host-after.txt`: load average, memory and `docker stats --no-stream`.
- `vmstat.log`, `docker-stats.log`: samples taken during the run.
- `tables-before.tsv`, `tables-after.tsv`: `pg_stat_user_tables` write and autovacuum counters.
- `api-5xx.log`: API 5xx lines.
- `contract-under-load.txt`: with `--contract` only.

## Stack

`stack.sh up` copies `supabase/migrations` and `supabase/config.jsonc` into `~/.cache/tikum-perf/supabase`. It rewrites the copy with exact, match-once replacements: project id `tikum-perf`, the 5532x ports, seed off, and `auth.jwt_issuer` set to the address the API reaches Auth through. A throwaway ES256 signing key comes from `supabase gen signing-key`. It then starts the project with the same exclusions CI uses (`-x realtime,imgproxy,mailpit,postgrest,postgres-meta,studio,edge-runtime,logflare,vector,supavisor`), so only Postgres, Kong, GoTrue and Storage run. All migrations apply, the wilayah import included (7,776 areas).

Toxiproxy v2.13.0 sits between the API and the project:

- `tikum-perf-toxiproxy:15432` forwards to Postgres.
- `tikum-perf-toxiproxy:15433` forwards to Kong, which serves JWKS and Storage.

Each proxy adds 2 ms upstream and 2 ms downstream (jitter 0), so every query and HTTP call pays about 4 ms of round trip. This stands in for the network between the production API and its hosted database, which a same-host stack would otherwise hide. The admin API is on `127.0.0.1:55325`. `run.sh` saves the live proxy and toxic config into each run directory, so a run without the latency is visible.

`api.sh up <ref>` builds `tikum-api:perf-<sha12>` with `docker build -f api/Dockerfile` from `git archive <ref>`, so the image is that commit whatever the worktree holds. It runs the container on `127.0.0.1:18080` with `~/.cache/tikum-perf/api.env`, which sets DATABASE_URL and SUPABASE_URL through the proxy and placeholder Google Maps and Firebase values. It then waits for the image's own health check.

k6 v2.4.0 and toxiproxy v2.13.0 are pinned in `lib.sh` with their SHA-256 values, taken from each release's checksums file. `tools.sh` refuses a download that doesn't match.

## Seed

`seed.sql` is deterministic. Ids are `md5('tikum-perf/' || key)` shaped as UUIDv4, since the API's `z.uuid()` checks the version and variant. Every random choice is a hash of a key, and every timestamp is an offset from T0.

T0 is the start of the current Asia/Jakarta day. `GET /me/sessions` and the search date and time filters are computed in Jakarta time, so a same-day seed gives the same answers at any hour. Nothing is scheduled between T0−2 h and T0+26 h, so deadline, start and end comparisons with `now()` come out the same all day. The exception is the 12 sessions in progress, which span that window on purpose: T0−3 h to T0+27 h.

The load runs under `session_replication_role = replica`, with no FK or trigger work. `seed.sh --check` loads it again with both on and must pass after any change to `seed.sql`. `seed.sh` then runs `VACUUM (ANALYZE)` over the seeded schemas, so every run starts with fresh statistics and autovacuum has no bulk load to catch up on. No pg-boss jobs are seeded.

| Data | Rows |
| --- | ---: |
| profiles / auth.users | 5,000 (4,955 active, 5 suspended, 40 deleted) |
| user_interests | 10,932 |
| notification_settings | 25,000 (all 5 types per user) |
| friendships | 146,588 (heavy tail: most users have 10–50 friends, hubs have 500–900; about 6% pending) |
| blocks | 1,346 |
| sessions | 3,083 (every status and privacy, drafts, about 3% rescheduled with replacements) |
| participations | 22,402 |
| invitations | 2,754 |
| reports | 411 |
| chat_rooms | 14,354 (session, direct, request in every state, group) |
| chat_members | 47,477 (read positions, pins, archives, mutes) |
| messages | 472,510 (6 groups at 5,700–9,200, 2 direct at 6,000, 2 session rooms at 5,500) |
| message_attachments / storage.objects | 18,409 / 21,200 |
| message_reactions / mentions / hides | 63,598 / 3,602 / 919 |
| notifications | 219,275 (tens to hundreds per user) |

## Tokens

`tokens.mjs` signs ES256 access tokens with the stack's signing key. The header and claims match an access token from a real GoTrue password sign-in on this stack (checked claim by claim): `iss`, `sub`, `aud`, `exp`, `iat`, `email`, `phone`, `app_metadata`, `user_metadata`, `role`, `aal`, `amr`, `session_id`, `is_anonymous`. Only `exp` is longer (6 h), so no token expires mid-run. The API verifies them through `JwtAuthGuard` → `createRemoteJWKSet` against the stack's JWKS, through the proxy, then `ProfileGuard`. That is the same path a real request takes.

## Load test

`load.js` (k6) uses `constant-arrival-rate` scenarios. Requests are tagged by endpoint, and the statistics come from submetrics of the measured scenarios only (`scenario:m_*`). Warm-up scenarios run first and are left out. `summaryTrendStats` is `p(50), p(95), p(99), max` (plus avg, min and med), and response bodies are discarded.

Every iteration draws a random (user, path) entry from the endpoint's pool in the fixtures file. `fixtures.mjs` builds those pools from the seeded rows: users who can see what the path names, rotating ids and query parameters, and search filters. It also adds deep pages, from cursors harvested by following `next_cursor` through the API from the heaviest users' first pages. No response is served from a cache because it repeats. The pools are cached per seed, fixtures script, T0 and API revision. `node fixtures.mjs --verify <file>` requests every entry and fails unless every response is 200.

- **isolated**: one endpoint at a time at `--rate` req/s, with a 30 s warm-up and 60 s measured each, 5 s apart.
- **mixed**: every endpoint at once, drawn by production volume, at `--rate` req/s in all, with a 45 s warm-up and 180 s measured.
- **steps**: mixed at rising rates, `--duration` per step, to find the knee.

The endpoints and mixed weights (`WEIGHTS` in `fixtures.mjs`) come from production request counts for 16–20 Dec 2026. Endpoints the logs don't show get weight 3.

| Endpoint | Route | Weight |
| --- | --- | ---: |
| chats_list | `GET /v1/chats` | 135 |
| me | `GET /v1/me` | 109 |
| chat_get | `GET /v1/chats/:id` | 78 |
| chat_messages | `GET /v1/chats/:id/messages` | 76 |
| me_sessions | `GET /v1/me/sessions` | 74 |
| session_get | `GET /v1/sessions/:id` | 56 |
| home | `GET /v1/home` | 47 |
| friends_list | `GET /v1/friends` | 42 |
| sessions_search | `GET /v1/sessions` | 19 |
| notifications | `GET /v1/notifications` | 16 |
| categories | `GET /v1/categories` | 11 |
| user_get | `GET /v1/users/:id` | 10 |
| participants | `GET /v1/sessions/:id/participants` | 8 |
| blocks | `GET /v1/blocks` | 7 |
| districts | `GET /v1/areas/districts` | 7 |
| notification_settings | `GET /v1/me/notification-settings` | 6 |
| users_search, suggestions, user_friends, user_sessions, chat_media, areas_nearby | `GET /v1/users`, `/v1/users/suggestions`, `/v1/users/:id/friends`, `/v1/users/:id/sessions`, `/v1/chats/:id/media`, `/v1/areas/nearby` | 3 each |

Left out:

- `/v1/places/*`: calls Google Places.
- `/s/:id` and `/s/category/:file`: the invite web page, not an app screen.
- `/v1/health`: Docker's probe.
- Every write.

All of the GET handlers above were read and none writes. The exception is the guard: `ProfileGuard` updates `profiles.last_seen_at` at most once a minute per user on every authenticated request. Each run records the table write counters before and after, so any other write would show up in `report.md`.

## Contract lock

`contract/paths.json` holds 200 requests across the 22 endpoints, between 3 and 20 each. They cover first, middle and deep pages, owners and users who see differently (friends, strangers, blocked either way, invitees, hosts, suspended and deleted accounts), no token (401), and bad input (400/403/404). `contract/snapshots.json` holds their responses, recorded once on main at 32226e3 and never re-recorded. `record` refuses to overwrite the file.

Each response is stored as its status, the headers `content-type` and `cache-control`, the ETag (absent, weak or strong), whether `x-request-id` is present, and the parsed JSON body. Only these are normalised:

- ISO timestamps become offsets from T0, including the timestamps inside decoded `next_cursor` values and inside the cursors of the recorded paths.
- Signed Storage URLs lose their `token` parameter, and `url_expires_at` its value.
- `request_id` fields are dropped.
- `*last_seen_at` keeps only null or not null, because `ProfileGuard` sets it to `now()` on these very requests.

Bodies are compared as parsed JSON: key order is ignored, array order is significant. `contract.sh check` re-seeds, requests all 200 cases, prints each difference as `path: recorded -> now`, and exits 1 on any difference. `run.sh mixed --contract` runs the same check, without re-seeding, 15 s into the measured window of a mixed run.

The harness itself was checked three ways:

1. A recording passes against itself after a re-seed.
2. Renaming one session and editing one message fails exactly the two cases that show that session, with a readable diff.
3. `contract.mjs dry` showed every case answering with the status its name gives.

## Noise floor

A change is only real when its |Δp99| exceeds what two runs of the same commit disagree by. The baseline for 32226e3 was two full suites back to back, then a third. Use `report.mjs compare` against those runs, and repeat the baseline after anything that changes the host.

## Caveats

- Postgres, Kong and the API share the VM (4 arm64 cores) with the production API and unrelated containers. `host-before.txt` and `docker-stats.log` show when a neighbour was busy. Avoid 03:00 WIB (20:00 UTC), when the production storage-orphans job runs.
- In production the database is remote, behind the Supavisor session pooler. Here Postgres is local behind a 2 ms each-way proxy, with no pooler.
- The Supabase CLI binds the perf Kong and Postgres ports (55321, 55322) on all interfaces, as it does for the shared stack.
