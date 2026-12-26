# API performance harness

Measures the read-only API endpoints under load on an isolated copy of the stack, and locks their responses so a performance change cannot quietly change behaviour. A fix is kept only when its p99 improves by more than the noise floor (see [Noise floor](#noise-floor)) and `contract.sh check` still passes.

The audit of 21–22 Dec 2026, with its results, its reverted attempts and the changes waiting for a decision, is in [PERF.md](PERF.md).

Nothing here talks to production. The scripts refuse API ports 8080 and 3000 and Postgres ports 5432x. They use only the `tikum-perf` Supabase project (ports 5532x), the `tikum-perf-toxiproxy` and `tikum-perf-api` containers, and state under `~/.cache/tikum-perf`. The shared local stack (project `tikum`, 5432x) and `api/.env*` are never read. Every load run and contract check holds `~/.cache/tikum-perf.lock`, so runs never overlap.

## Commands

| Step | Command (from the repo root) | Time |
| --- | --- | --- |
| Tools (once) | `api/perf/tools.sh` | 10 s |
| Stack up | `api/perf/stack.sh up` | ~30 s, 2 min from cold images |
| Seed | `api/perf/seed.sh` (`--check` to enforce foreign keys and triggers) | ~32 s (~50 s with `--check`) |
| Build and run a commit | `api/perf/api.sh up <ref>` (default `HEAD`) | ~60 s build, 10 s start |
| Isolated suite | `api/perf/run.sh isolated --rate 25 --rates home:3,sessions_search:5,users_search:10,chat_media:10,user_friends:15,chat_messages:15,friends_list:20 --requests 2000 --warmup 15` | ~60 min |
| Mixed suite | `api/perf/run.sh mixed --rate 12 --duration 300` | ~7 min |
| Mixed with the contract under load | `api/perf/run.sh mixed --rate 12 --contract` | ~5 min |
| Step search (rate ceiling 120) | `api/perf/run.sh steps` (10, 20, 40, 60, 80 req/s; stops at the first saturated step) | ~7 min |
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
- `k6-scope.txt`, `k6-cgroup.log`: the k6 scope's limits as the kernel holds them, and its memory and CPU throttling every 2 s.
- `cgroups-before.txt`, `cgroups-after.txt`: each perf container's CPU usage, throttling and memory peak.
- `pg-activity.tsv`: the API's Postgres connections every second (app pool connections, active, idle in transaction, waiting on a lock; pg-boss's).
- `pgss/<scenario>.tsv`: `pg_stat_statements` over each measured window (reset 1 s after it starts, read 1 s before it ends).
- `prod-log-check.txt`: production's log lines over the run that name a problem (empty when clean).
- `INVALID`: only when the watchdog tripped or k6 was OOM-killed, with the reason.

## Safety

On 21 Dec 2026 at 10:26 WIB, a knee search at 40–240 req/s drove k6 to 12 GB RSS. `load.js` parsed the 4.4 MB fixtures and 4.1 MB tokens files at module scope, once per VU, and the scenarios allowed about 3,500 VUs. The VM (4 cores, 23 GB, no swap) thrashed at load average 200 and 95% IO wait, and the production API on it could not resolve the Supabase pooler for about a minute: 9 job errors and a failed health check. The harness now keeps every run inside fixed limits.

- **k6's memory.** The fixtures and tokens are parsed once, inside one `SharedArray` callback; each VU keeps a few hundred bytes of metadata. A scenario pre-allocates rate × 1 s of VUs, all it may use (k6 drops the iterations that arrive while it initialises an extra VU mid-run, which alone tripped the dropped-iteration guard at 20 req/s). Scenarios never overlap (3 s apart, 2 s graceful stop), and `load.js` refuses a plan that holds more than 150 VUs at once.
- **Rate ceiling.** No rate above 120 req/s in all: `run.sh` and `load.js` both refuse one. The step search is 10, 20, 40, 60, 80 req/s by default, not an open-ended climb.
- **Saturation aborts the run.** Every measured window has thresholds with `abortOnFail`: the first dropped iteration, p95 over 1 s or more than 1% errors (the latter two after 10 s) stop k6 (exit 99, outcome `saturated` in `meta.json`). Warm-ups abort on errors only, because they absorb the cold start: on a fresh API the first `/v1/home` requests took 0.9–1.8 s while 10 pool connections opened at once. In a step search, the knee is the highest step with no dropped iterations and a flat p50.
- **Caps.** Everything perf-related together gets at most 2.5 CPUs and 4 GiB, so production keeps at least 1.5 cores:

  | Process | CPUs | Memory (no swap) |
  | --- | ---: | ---: |
  | `tikum-perf-api` | 1.0 | 1 GiB |
  | `supabase_db_tikum-perf` | 0.7 | 1 GiB |
  | `supabase_kong_tikum-perf` | 0.3 | 384 MiB |
  | `supabase_storage_tikum-perf` | 0.15 | 384 MiB |
  | `supabase_auth_tikum-perf` | 0.05 | 128 MiB |
  | `tikum-perf-toxiproxy` | 0.1 | 128 MiB |
  | k6 (systemd scope, `nice 10`) | 0.15 | 768 MiB |
  | contract check under load (systemd scope, `nice 10`) | 0.05 | 256 MiB |

  The containers get them from `docker update` (`stack.sh caps`, and every `run.sh`), and from `docker run` flags in `api.sh` and `stack.sh`, so a re-created container keeps them. Only `tikum-perf*` and `*_tikum-perf` containers are ever touched. k6 runs as `systemd-run --user --scope -p MemoryMax=… -p MemorySwapMax=0 -p CPUQuota=… nice -n 10 k6 …`; `k6-scope.txt` records the scope's `memory.max`, `memory.swap.max` and `cpu.max` as read from its cgroup, and `meta.json` the caps of every container as Docker holds them. Over its memory cap, k6 is OOM-killed inside its scope and the run is INVALID.
- **Watchdog.** Every second during a run it reads `MemAvailable`, the 1-minute load average, `some avg10` of `/proc/pressure/memory`, and the production container's health (`docker inspect`, read only). When MemAvailable drops below 8 GiB, the load average passes 6, memory pressure passes 10, or `tikum-api-1` isn't `healthy`, it kills the k6 and contract scopes with SIGKILL and writes the reason to `INVALID` (`run.sh` exits 3).
- **Before a run.** `run.sh` refuses to start between 02:45 and 03:30 WIB (production's storage-orphans job), when any watchdog limit is already crossed, or when the load average is over 3 (another heavy job is running).
- **After a run.** `run.sh` searches production's journal since the run started (`journalctl CONTAINER_NAME=tikum-api-1`) for `ENOTFOUND`, `Health check failed` and `ERROR`. Any line is written to `prod-log-check.txt` and `run.sh` exits 4: stop the campaign and find out why before the next run.
- **On a CI runner** (`TIKUM_PERF_CI=1`, [CI](#ci)) only the guards that protect production are off. Everything else above applies there too.

## Stack

`stack.sh up` copies `supabase/migrations` and `supabase/config.jsonc` into `~/.cache/tikum-perf/supabase`. It rewrites the copy with exact, match-once replacements: project id `tikum-perf`, the 5532x ports, seed off, and `auth.jwt_issuer` set to the address the API reaches Auth through. A throwaway ES256 signing key comes from `supabase gen signing-key`. It then starts the project with the same exclusions CI uses (`-x realtime,imgproxy,mailpit,postgrest,postgres-meta,studio,edge-runtime,logflare,vector,supavisor`), so only Postgres, Kong, GoTrue and Storage run. All migrations apply, the wilayah import included (7,776 areas).

Toxiproxy v2.13.0 sits between the API and the project:

- `tikum-perf-toxiproxy:15432` forwards to Postgres.
- `tikum-perf-toxiproxy:15433` forwards to Kong, which serves JWKS and Storage.

Each proxy adds 2 ms upstream and 2 ms downstream (jitter 0), so every query and HTTP call pays about 4 ms of round trip. This stands in for the network between the production API and its hosted database, which a same-host stack would otherwise hide. The admin API is on `127.0.0.1:55325`. `run.sh` saves the live proxy and toxic config into each run directory, so a run without the latency is visible.

`api.sh up <ref>` (or `api.sh build <ref>`, which needs no stack) builds `tikum-api:perf-<sha12>` with `docker build -f api/Dockerfile` from `git archive <ref>`, so the image is that commit whatever the worktree holds. It runs the container on `127.0.0.1:18080` with `~/.cache/tikum-perf/api.env`, which sets DATABASE_URL and SUPABASE_URL through the proxy and placeholder Google Maps and Firebase values. It then waits for the image's own health check.

k6 v2.4.0 and toxiproxy v2.13.0 are pinned in `lib.sh` with their SHA-256 values for arm64 and amd64, taken from each release's checksums file. `tools.sh` refuses a download that doesn't match.

## Seed

`seed.sql` is deterministic. Ids are `md5('tikum-perf/' || key)` shaped as UUIDv4, since the API's `z.uuid()` checks the version and variant. Every random choice is a hash of a key, and every timestamp is an offset from T0. Sessions stand around the centre points of the wilayah import: `seed.sh` reads them from that migration into `perf_seed.area_centers`, since `areas` keeps only the boundary.

T0 is the start of the current Asia/Jakarta day. `GET /me/sessions` and the search date and time filters are computed in Jakarta time, so a same-day seed gives the same answers at any hour. Nothing is scheduled between T0−2 h and T0+26 h, so deadline, start and end comparisons with `now()` come out the same all day. The exception is the 12 sessions in progress, which span that window on purpose: T0−3 h to T0+27 h.

The load runs under `session_replication_role = replica`, with no FK or trigger work. `seed.sh --check` loads it again with both on and must pass after any change to `seed.sql`. `seed.sh` then runs `VACUUM (ANALYZE)` over the seeded schemas, so every run starts with fresh statistics and autovacuum has no bulk load to catch up on, and then a `CHECKPOINT` (as `supabase_admin`: the `postgres` role lacks `pg_checkpoint`), so no checkpoint writes the bulk load out during the next run. No pg-boss jobs are seeded.

| Data | Rows |
| --- | ---: |
| profiles / auth.users | 5,000 (4,955 active, 5 suspended, 40 deleted) |
| user_interests | 10,932 |
| notification_settings | 25,000 (all 5 types per user) |
| friendships | 146,588 (heavy tail: most users have 10–50 friends, hubs have 500–900; about 6% pending) |
| blocks | 1,346 |
| sessions | 3,083 (every status and privacy, drafts, about 3% rescheduled with replacements) |
| participations / join_requests | 21,356 / 1,046 |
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

Every iteration draws a (user, path) entry from the endpoint's pool in the fixtures file. The draw is a hash of a fixed seed, the scenario and the iteration's index in it (`exec.scenario.iterationInTest`), not `Math.random()`, so two runs over the same fixtures send the same requests in the same order and differ only in the API under test. The mixed suite draws its endpoints the same way. This draw replaced a random one after the 32226e3 baseline: the numbers in [Rates](#rates-32226e3-21-dec-2026) and [Noise floor](#noise-floor) belong to the random draw. `fixtures.mjs` builds those pools from the seeded rows: users who can see what the path names, rotating ids and query parameters, and search filters. It also adds deep pages, from cursors harvested by following `next_cursor` through the API from the heaviest users' first pages. No response is served from a cache because it repeats. The pools are cached per seed, fixtures script, T0 and API revision. `node fixtures.mjs --verify <file>` requests every entry and fails unless every response is 200.

- **isolated**: one endpoint at a time at `--rate` req/s (or its own rate from `--rates`), with a warm-up and then a measured window of `--duration` s, or long enough for `--requests` requests, 3 s apart.
- **mixed**: every endpoint at once, drawn by production volume, at `--rate` req/s in all, with a 45 s warm-up and 180 s measured (`--duration`).
- **steps**: mixed at rising rates, `--duration` per step, to find the knee; never above 120 req/s.

### Rates (32226e3, 21 Dec 2026)

The step search (run `20261221T040726Z-steps-knee4`) held p50 flat at 19–20 ms up to 20 req/s with no dropped iterations and saturated at 40 req/s (10 dropped, p95 615 ms). The Postgres container is the bottleneck: at its 0.7-CPU cap it was throttled for 57 s of the run while the API used 17 s of CPU in all. The knee is 20 req/s, and the mixed suite runs at 12 req/s (60%), 300 s measured, for 3,600 requests.

The isolated suite gives each endpoint its own rate, below where its own DB time queues, and measures it for 2,000 requests, so its p99 rests on 20 samples above it. DB execution per request, measured at 5 req/s (run `20261221T042342Z-isolated-calib5b`): `home` 216 ms, `sessions_search` 74, `users_search` 22, `user_friends` 13, `friends_list` 4.3, every other endpoint under 2.5. So `home` runs at 3 req/s (≈ 0.65 s of DB time a second against the 0.7 cap), `sessions_search` at 5, `users_search` and `chat_media` (Storage-bound) at 10, `user_friends` and `chat_messages` at 15, `friends_list` at 20 and the rest at 25. One rate for all would be either `home`'s (100 min per suite at 2,000 requests each) or saturate `home`.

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

An intended response change is the one exception, case by case: on the commit that makes it, `api.sh up <ref>`, then `contract.sh record --replace '<case name>' …`. It re-seeds, records only the named cases again, prints each one's differences from its old snapshot, and leaves every other snapshot byte for byte. A name that is no longer in `paths.json` is dropped. `snapshots.json` notes under `replaced` which revision replaced which case. Commit the result on its own, so the review sees exactly which responses changed.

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

A change is only real when its |Δp99| exceeds what two runs of the same commit disagree by. The baseline for 32226e3 (21 Dec 2026, runs in `~/.cache/tikum-perf/runs/`):

- isolated, with the rates and request target in [Commands](#commands): `20261221T043945Z-isolated-base1` and `20261221T053905Z-isolated-base2`, back to back;
- mixed at 12 req/s, 300 s: `20261221T064651Z-mixed-base-mixed1`, `20261221T065346Z-mixed-base-mixed2` and `20261221T071444Z-mixed-base-mixed3`.

Judge an endpoint on the isolated suite: `node report.mjs compare <base1> <base2>` gives its |Δp95| and |Δp99|. 20 of the 22 endpoints agreed within 15% on p99. `users_search` (30%) and `chat_media` (52%) did not: the draws are random, so each run asks a different mix of search terms and users, and `chat_media`'s tail is in Storage, behind Kong's and Storage's small CPU caps. Their DB time per request agreed within 10%. Judge the whole mix on the mixed suite's `(all)` row only: its p99 was 224, 222 and 214 ms. A mixed run gives most endpoints 4–80 requests, so their own p99 there is one of a handful of samples and moved by up to 160% between runs.

Repeat the baseline after anything that changes the host or the caps.

## CI

`.github/workflows/perf.yml` runs the job `perf` on every pull request that touches `api/`, `supabase/` or the workflow, and on `workflow_dispatch`. On a pull request it runs only the contract lock (about 1.5 min), unless the pull request carries the label `perf`: then two more jobs, `perf-load`, compare base and head under load beside it, and `perf-gate` gives the verdict (about 16 min in all), on every push for as long as the label stays. Adding the label starts a run. Any other label starts none: it adds a skipped check under another name (GitHub shows a skipped job's name as its unevaluated expression), so the pull request keeps its last `perf` result. A dispatched run always runs both. The load comparison runs on two GitHub-hosted `ubuntu-24.04-arm` runners (4 vCPUs, 16 GB): arm64 like the server, so it measures the production image as deployed. The contract lock runs on `ubuntu-latest` (x64) and without the containers' CPU and memory caps (`TIKUM_PERF_NO_CAPS=1`, refused outside CI mode): it compares answers, not times, and both make it faster. For the same reason only the contract lock keeps Docker's storage in memory (`.github/docker-in-memory.sh`): `ci-noise.json` was measured with it on disk.

### CI mode

`TIKUM_PERF_CI=1` turns off the three guards that exist because production shares the VM: the production container's health in the watchdog, the journal check after a run, and the 02:45–03:30 WIB window. It is never on by default, and `lib.sh` refuses it on a host where `tikum-api-1` exists. The rest stays as on the VM: the caps on every container and on k6, the 120 req/s ceiling, the saturation aborts, and the watchdog's memory, load and memory-pressure limits. The job lowers the MemAvailable floor to 4 GiB with `TIKUM_PERF_WATCH_MEM_MIN_KB`, because the runner has 16 GB, not 23. Before a run, `run.sh` waits up to 3 min for the load average to fall under 3 instead of refusing to start: on a runner, that load can only come from the job's own previous step. The job gives k6 its capped `systemd-run --user` scope by starting a user manager (`loginctl enable-linger`) with the CPU controller delegated, and it checks that the scope gets its `cpu.max` and `memory.max`. With the same caps on both sides, CI numbers are comparable between runs. They are not comparable with the VM's: the runner's cores are about 2.8 times faster for Postgres (`home`: 76 ms of DB time per request against 216).

### What runs

| Step | Time |
| --- | ---: |
| Checkout, `pnpm install`, user manager, `tools.sh` | 15 s |
| `stack.sh up` and, beside it, `api.sh build` for the head (and the base, for the load comparison) | 30–50 s, 50–80 s for the load |
| `api.sh up` and `contract.sh check` on the head: it must pass | 20–30 s |
| **`perf`: the contract lock** | **about 1.5 min** |
| Two passes on each load runner: base then head on one, head then base on the other | 13–14 min |
| `perf-gate` | 10 s |
| **With the `perf` label, or dispatched** | **15.5–16.5 min** |

On a pull request the head is the merge commit and the base is its first parent, so the two sides differ by exactly the pull request's change. A dispatched run takes `base` (default `origin/main`) and `head` (default the ref it runs on).

One pass is two runs against one side's image:

1. `run.sh mixed --rate 12 --warmup 30 --duration 90`: every endpoint at production weights, 1,080 requests measured, from a fresh seed and a fresh API.
2. `run.sh isolated --no-seed --keep-api --requests 150 --warmup 5` over `home`, `sessions_search`, `users_search`, `user_friends`, `friends_list`, `chat_messages` and `participants`, at `home:4,sessions_search:5,users_search:10,user_friends:15,chat_messages:15,friends_list:20` and 25 req/s for `participants`.

The mixed run covers every endpoint at once, the high-volume ones (`chats_list`, `me`, `chat_get`) included, and is judged on its `(all)` row. The isolated run gives a per-endpoint p99 to the endpoints with the most DB time per request, where a regression in a query shows first. `chat_messages` and `participants` are cheap but sit on the most-used screens. Its rates keep each endpoint well under Postgres's 0.7-CPU cap at the runner's speed (`home` 0.30 s and `sessions_search` 0.14 s of DB time a second), and 150 requests bound the pass. At 10 req/s, `sessions_search` queued: its p99 rose from about 130 to 200 ms and its spread doubled. The isolated run reuses the mixed run's seed and warm API, so its warm-up is short. Each load runner measures both sides once, so a slow runner weighs on base and head alike, and the opposite orders cancel what a runner's first or second pass adds.

Both sides send the same requests in the same order ([Load test](#load-test)). The fixtures are built per API revision, because their deep pages are harvested through the API. For an A/A run, or a change that doesn't touch pagination, they are the same.

### How it decides

`node report.mjs gate api/perf/ci-noise.json --base <run-dir>… --head <run-dir>…` takes each side's best (lowest) p99 of its two runs per row. A row is an endpoint of the isolated run, or `mixed (all)`. Runner noise only ever adds latency, and mostly to one run's tail: a pause pushes one of a run's two or three slowest requests up, and with 150 requests that is the p99. A real regression slows both runs. Over the A/A jobs the best-of-two difference was 2 ms at most for `participants`, where the mean of two reached 31 ms. The job fails when:

- the contract check fails (the check `perf`; the load comparison still finishes);
- head's best p99 exceeds base's by more than the row's floor in `ci-noise.json` and by more than 5% of base's;
- any run ended other than `ok` (`saturated`, `invalid`, `error`): it measured nothing comparable;
- a row has no floor, or the two sides have different numbers of runs.

p95 is shown, not judged. The table goes to the job's summary, and the run directories and the contract output to one artifact per job, `perf-runs <part>` (30 days).

### CI noise floor

Measured on 21 Dec 2026 with A/A jobs of pull request #159, whose base and head carry the same API code: 15 jobs, each on its own runner, in three batches of five at once. Every way of splitting a job's four runs into two pairs is a null comparison, three per job. Its statistic is the gate's: the difference between the two pairs' best p99s. The floor is 1.25 times the largest null difference, rounded up to a whole ms. `ci-noise.json` records the jobs and the largest differences.

| Row | Lowest p99 seen, ms | Largest null difference, ms | Floor, ms | Floor / lowest p99 |
| --- | ---: | ---: | ---: | ---: |
| chat_messages | 30 | 14.8 | 19 | 63% |
| friends_list | 44 | 5.7 | 8 | 18% |
| home | 77 | 32.9 | 42 | 55% |
| participants | 28 | 2.0 | 3 | 11% |
| sessions_search | 61 | 44.5 | 56 | 92% |
| user_friends | 54 | 13.7 | 18 | 33% |
| users_search | 52 | 7.8 | 10 | 19% |
| mixed (all) | 69 | 15.0 | 19 | 28% |

What went in, and what was left out:

- Job 6 ran on a runner whose disk stalled (IO wait up to 36%) and saturated three of its runs. The checkpoint that `seed.sh` now runs after the load came from it: before, the seed's write-back ran during the next mixed run (about 900 blocks/s written against 200), and after it, IO wait stayed at 0–1% in every run.
- `sessions_search` comes only from jobs 7–15, at 5 req/s. Jobs 1–5 ran it at 10.
- Jobs 1–5 ran before the checkpoint. They are kept: noisier data only raises a floor.

Those jobs ran all four passes on one runner. The floors were checked for two runners on 26 Dec 2026: pairing the passes of 14 of the jobs as if from two runners gave 1,346 null comparisons, none over its floor (the closest: `sessions_search`, 54.0 ms against 56), and three A/A runs of pull request #262 passed.

Runners differ. Job 13 was about 25% faster across the board (`mixed (all)` at 70 ms against 130). Each runner measures both base and head, so this cancels out, but the percentage column is against the fastest runner seen. `sessions_search`, `chat_messages` and `home` stay the weakest rows: a p99 rests on the two slowest of 150 requests, and on these endpoints the slowest requests vary by tens of ms between runs of the same commit. The gate catches a regression of 55–90% of p99 there, and of 10–35% on the other rows. A smaller regression shows in `report.mjs compare` on the VM, with 2,000 requests per endpoint.

### Rerunning

- Re-run the workflow from the pull request's checks: new runners, new passes. A re-run keeps the labels its run started with, so after adding `perf` to a pull request use the run the label started, not a re-run of an older one.
- Any two commits: `gh workflow run perf.yml -f base=<ref> -f head=<ref>`. The workflow must be on `main` for `workflow_dispatch`.
- Measure the floors again after a change to the suite, the caps or the runner type: dispatch five A/A runs at once (`for i in 1 2 3 4 5; do gh workflow run perf.yml -f aa=true; done`), download their artifacts, and compute the null differences and floors as above.

## Caveats

- Postgres, Kong and the API share the VM (4 arm64 cores) with the production API and unrelated containers. `host-before.txt` and `docker-stats.log` show when a neighbour was busy. Avoid 03:00 WIB (20:00 UTC), when the production storage-orphans job runs.
- In production the database is remote, behind the Supavisor session pooler. Here Postgres is local behind a 2 ms each-way proxy, with no pooler.
- The Supabase CLI binds the perf Kong and Postgres ports (55321, 55322) on all interfaces, as it does for the shared stack.
