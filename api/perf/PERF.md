# API performance audit, 21–22 Dec 2026

The audit's goal was to make the hot API endpoints faster without changing any response, judged on p99 and then p95, never on averages. This page records what was measured, what changed, what didn't work, and what is waiting for a decision. The harness, the contract lock and the CI check are described in [README.md](README.md).

All latencies are in milliseconds, written p50/p95/p99.

## Method

- **Hot endpoints:** taken from the production request log (journald, `CONTAINER_NAME=tikum-api-1`, 16–20 Dec 2026): 780 requests other than `OPTIONS`, from 4 users.
- **Load test:** the production image (`api/Dockerfile`) runs against the isolated `tikum-perf` Supabase stack.
  - Toxiproxy adds 2 ms each way in front of Postgres and Kong, standing in for the round trip from the API to the hosted database.
  - Everything perf-related is capped at 2.5 CPU and 4 GiB ([README.md § Safety](README.md#safety)).
  - The seed is deterministic ([README.md § Seed](README.md#seed)): 5,000 users, 3,083 sessions and about 138,000 accepted friendships.
  - Isolated runs send 2,000 requests per endpoint, each endpoint at a rate below where its own database time queues.
  - Mixed runs send every endpoint at production weights, 12 req/s for 300 s.
- **Contract lock:** 200 cases recorded once, on 32226e3, and never re-recorded. They cover every path, the same path as a second user, without auth, and with bad input.
- **Noise floor:** two baseline runs of 32226e3. The floor of each endpoint is the p99 difference between them.
- **Keep rule:** a fix is kept only when all of these hold:
  - p99 improves by more than 5% and by more than the floor;
  - no other endpoint gets worse;
  - the contract lock passes, alone and under load.
- **Defaults:** hot endpoints from the production log; no p99 target; no structural change pre-approved. Approved during the audit: warm database pools for the app and pg-boss.

## Where the time went

### Production

The median was low, but the tail tracked how long the API had been idle before the request.

| Idle before the request | n | p50 | p95 | p99 |
| --- | ---: | ---: | ---: | ---: |
| under 10 s | 700 | 21 | 440 | 787 |
| 10–60 s | 56 | 81 | 473 | – |
| over 60 s | 23 | 393 | 789 | – |

p99 is shown only from 100 requests and p95 from 20.

There were three causes:

1. **Pool churn.** pg-pool's default `idleTimeoutMillis` of 10 s closed idle connections. Each burst of requests, and each 30 s health check, then reconnected through the Supavisor session pooler: TCP, TLS, SCRAM, `pgbouncer.get_auth` and the `onConnect` `SET`. That took 25–40 ms typically, and over 1 s in the tail. Before the fix, hosted `pg_stat_statements` counted the app's `onConnect` `SET` about 20 times per 10 min, and the pooler's `DISCARD ALL` about 100 times.
2. **Signing keys fetched inside the request.** jose 6.2.18 refetches the JWKS inside the request once its cache is older than 10 min (`createRemoteJWKSet`, `cacheMaxAge` default). That costs 70–130 ms: DNS, TCP and TLS to the Auth server.
3. **Hosted database stalls** of 0.2–0.9 s on trivial statements. `select 1` reached 179 ms and the profile guard's statement 242 ms. The settings suggest a small shared-CPU compute (`shared_buffers` 224 MB, `max_connections` 60). This is not confirmed; the CPU and steal graphs in the Supabase dashboard would settle it.

### Code, on the load test

- **Light endpoints** cost two sequential round trips plus about 5 ms in Node and the proxy. Node used about 4 ms of CPU per request; Kysely's query compilation was 23% of that.
- **The pool never waited:** at most 4 of its 10 connections were in use at once.
- **The slow endpoints were all database-bound:**
  - `discoverable()` (`api/src/sessions/data/session.query.ts`) checks friends-only sessions with `privacy <> 'friend_only' OR isFriend(s.host_id)`. Postgres planned that as a hashed subplan that read all 137,783 accepted friendships, once per statement. It ran in every session search statement and in each of Home's statements.
  - Home's friends section read all 16,935 joined participations and checked each one for friendship.
  - The `/users/:id/friends` sort used the same full friendship scan as `discoverable()`.
  - `/users` search scans `profiles` with `ILIKE '%…%'`; `pg_trgm` is not installed.
- **An estimate the measurements overturned:** `/me/sessions` takes only 1.9 ms of database time on the load test. Its hosted means of 22–42 ms come from the stalls above, so a UNION rewrite of it would not pay.

## Results

### Load test, isolated

The columns are:
- **32226e3:** the baseline, two runs;
- **c80ad6b:** after #156 and #157;
- **58cc885:** the head of #161.

| Endpoint | 32226e3, run 1 | 32226e3, run 2 | c80ad6b | 58cc885 |
| --- | --- | --- | --- | --- |
| home | 143/181/234 | 142/175/208 | 152/182/203 | 50/61/70 |
| sessions_search | 30/232/262 | 29/166/242 | 29/215/295 | 27/48/65 |
| user_friends | 30/91/124 | 30/89/109 | 30/91/130 | 24/26/27 |
| users_search | 29/125/138 | 29/96/106 | 29/105/115 | 26/92/98 |
| friends_list | 17/29/82 | 17/77/92 | 17/78/100 | 17/27/80 |
| chat_media | 29/35/99 | 28/33/65 | 29/34/73 | 28/33/56 |
| participants | 26/37/40 | 25/36/39 | 26/38/43 | 18/24/25 |
| chat_messages | 25/37/44 | 25/37/39 | 23/37/40 | 26/37/40 |
| me_sessions | 20/21/29 | 19/22/27 | 20/22/32 | 19/21/22 |
| user_sessions | 23/25/27 | 23/25/26 | 23/26/32 | 23/25/26 |
| chats_list | 17/20/22 | 18/21/25 | 17/20/28 | 17/19/22 |
| chat_get | 19/20/23 | 19/20/22 | 18/19/24 | 18/19/21 |
| user_get | 18/21/23 | 18/22/23 | 18/22/23 | 18/20/21 |
| session_get | 18/19/21 | 18/19/22 | 18/19/29 | 18/19/20 |
| me | 17/19/23 | 17/19/22 | 17/19/23 | 17/19/21 |
| notifications | 16/18/20 | 17/18/20 | 17/19/23 | 16/18/19 |
| suggestions | 16/18/19 | 16/18/19 | 16/17/19 | 15/17/18 |
| districts | 14/15/16 | 14/15/17 | 14/16/17 | 14/15/17 |
| blocks | 14/15/16 | 13/15/16 | 13/14/16 | 13/14/15 |
| areas_nearby | 13/14/15 | 13/14/15 | 13/14/16 | 13/14/15 |
| notification_settings | 13/14/15 | 13/14/15 | 13/14/15 | 13/13/14 |
| categories | 13/14/16 | 13/13/15 | 13/13/15 | 7.7/8.2/8.9 |

### Load test, mixed

| | 32226e3 | c80ad6b | 58cc885 |
| --- | --- | --- | --- |
| All endpoints | 19/152/224, 19/145/222, 19/141/214 | 19/151/212 | 19/48/61, 18/50/64 |

The noise floor of the overall p99 in the mixed run is 10 ms.

### CI check on #161

The `perf` check on #161 ran on a GitHub-hosted runner: base against head, A B B A, 150 requests per isolated run (run [50915647104](https://github.com/bavarianprayoga/tikum/actions/runs/50915647104)). The runner is faster than the VM, so these numbers compare with each other only. Each p99 is the best of two runs.

| Endpoint | Base p99 | Head p99 | Δ | CI floor |
| --- | ---: | ---: | ---: | ---: |
| home | 146 | 54 | −63% | 42 |
| sessions_search | 152 | 55 | −64% | 56 |
| user_friends | 75 | 23 | −69% | 18 |
| participants | 48 | 23 | −52% | 3 |
| users_search | 77 | 72 | −6% | 10 |
| chat_messages | 37 | 38 | +1% | 19 |
| friends_list | 62 | 62 | 0% | 8 |
| mixed (all) | 134 | 47 | −65% | 19 |

The contract lock passed 200/200, and no row regressed.

### Production

#156 and #157 have been live since 21 Dec 04:06 UTC. #161 is not merged yet.

| Requests | n | p50 | p95 | p99 | max |
| --- | ---: | ---: | ---: | ---: | ---: |
| 16–20 Dec | 780 | 24 | 482 | 865 | 3,073 |
| 21 Dec 04:06 UTC – 22 Dec | 87 | 23 | 309 | – | 863 |

Hosted `pg_stat_statements`, comparing 21 Dec 04:16 UTC with 21 Dec 22:36 UTC:

| Counter | Before the fixes | 04:16 → 22:36 UTC (18 h) |
| --- | --- | --- |
| App connections (`onConnect` `SET`) | about 20 per 10 min, so about 2,160 in 18 h | 13. Two deploys account for 8 of them (4 warm connections each). |
| `DISCARD ALL` (the pooler, on each client disconnect) | about 100 per 10 min | 157 |

- **Connection churn is gone.**
- **No slow requests after idle:** since the fixes, the API has gone idle only 3 times before a request, too few to judge, but none was slow.
- **The remaining slow requests:** all of those over 250 ms came within two minutes of two app launches, on 21 Dec at 06:46 and 09:59 UTC. `/home` took 863 ms and `/me/sessions` 700 ms. A launch sends more requests at once than the 4 warm connections; `/home` alone runs three chains in parallel. Five connections were opened outside deploys in those 18 hours.
- **Still open:** whether those slow requests came from new connections or from stalls in the hosted database. Nor is there enough traffic yet for a production p99.

## Kept changes

| Change | Where | Predicted | Measured |
| --- | --- | --- | --- |
| Warm pools. App: `min` 4 connections, opened at startup; `idleTimeoutMillis` 5 min; TCP keepalive after 30 s. pg-boss: the same idle timeout and keepalive. | #156 (`api/src/database/database.module.ts`, `api/src/jobs/jobs.module.ts`) | Production p99: `/home` 1,750 → 200–400; `/me`, `/friends`, `/blocks` 700–900 → 100–250. No change on the load test, whose pool stays warm under load. | Production: churn gone (table above); p95 482 → 309 on 87 requests; p99 not measurable yet. Load test: no change, as predicted. |
| The JWKS is refreshed in the background every 10 min; a request verifies from the cache. | #157 (`api/src/auth/auth.module.ts`) | −70–130 ms on the first request after more than 10 min idle | The fetch is off the request path by construction. Unit tests cover a request verifying from the cache while a refresh hangs, a failed refresh keeping the keys, and an unknown `kid` refetched after the 30 s cooldown. Not separable in 87 production requests. |
| `discoverable()` checks friends-only hosts against the viewer's own friends (`friendIdsOf`, which reads through the requester and addressee indexes). | #161, 7b95d55 | sessions_search p99 110–150, home p99 160–180 | sessions_search 29/215/295 → 28/48/60; home 152/182/203 → 61/112/119. The search count query went from 78 to 1.2 ms. |
| Home's friends section starts from the viewer's friends. | #161, 9813349 | home 50/90/100 | home 60.5/102.5/120.5 → 55/67.5/99.5 |
| Home checks the viewer's interests alongside `recommended`, which is empty without them. | #161, a31d112 | home 51/66/100 | home 55/69/104.5 → 50.5/62.5/83.5 |
| `/sessions/:id/participants` reads the session with the joined list, and the host's two lists together. | #161, f1534a5 | 21/31/35 | 26/37/40 → 18/25/26.5 |
| Categories are read once per API process; a failed read isn't kept. | #161, ed19999 | 9/10/11 | 13/14/15 → 7.8/8.4/9.2 |
| The `/users/:id/friends` sort and `mutualFriendsCount` use `friendIdsOf`. | #161, 58cc885 | user_friends 22/35/45 | user_friends 30/88/113 → 24/26/28. The other endpoints with a mutual-friends count stayed level or got 1–7 ms faster. |

The #161 measurements are means over runs that alternated the fix with its base. Every #161 change was checked for identical output beyond the contract lock:
- Home's changes on all 6,735 user and location cases;
- the user-friends change on all 14,551 distinct fixture requests of the endpoints it touches.

## Failed, reverted or skipped

| Attempt | Result | Why |
| --- | --- | --- |
| Home: all six reads at once, fetching 20 rows and dropping those already shown | Reverted | Same output and p50 55 → 40, but p99 107 → 108. Six concurrent statements plus the extra rows raised database time from 30 to 37 ms per request, under the load test's 0.7-CPU database cap. |
| Chat messages: membership, cursor and page read at once | Reverted | p50 25 → 17 and p95 37 → 28.5, but p99 41 → 39, under the 4.9 ms noise floor |
| Search count without repeating the candidate work | Skipped | After the `discoverable()` fix, the count is 2.8 ms of database time and runs alongside a 9 ms list query, so the predicted gain is under the floor. |
| Trigram index for `/users` search (`pg_trgm` plus GIN on `profiles.name` and `profiles.username`) | Measured on the perf database only, then dropped | p99 115 → 109 (−5%), inside that endpoint's 30% noise floor; database time 25.4 → 20.9 ms per request |
| `maxLifetimeSeconds` of 30 min on the warm pool | Removed before #156 merged | The 4 warm connections open together, so they would expire together, and nothing reopens them. |
| A UNION rewrite of `/me/sessions` | Not attempted | It's 1.9 ms of database time on the load test (see above). |
| Kysely compile cache, prepared statements, a bigger pool, compression, Nest's `NodeAdapter` | Not attempted | No measurable cost on the load test: Node spends about 4 ms of CPU per request, about 1 ms of it compiling queries. The pool never had more than 4 connections in use, and responses are small. `NodeAdapter` would also change responses: no ETag or 304, and no `req.host`. |

On 21 Dec at 10:26 WIB, the first knee search drove k6 to 12 GB RSS and the VM thrashed. Production failed to resolve the pooler's hostname (DNS `ENOTFOUND`) for about a minute: 9 job errors and one failed health check, with no user requests affected and no restart. Since then the harness has run under hard caps and a watchdog, which stops a run when the host runs short of memory, its load rises, or production turns unhealthy ([README.md § Safety](README.md#safety)).

## Home and search, 24 Dec 2026

Three causes, all in the database, fixed together. Each statement now picks the ids of the sessions it returns first, and reads only those in full:

- **Search built every row it skipped.** The computed columns of a session cost about 0.3 ms, and `OFFSET` computes them for the rows before the page too.
- **A keyword was matched against all 7,776 areas, twice per search.** Postgres turned the `exists` on `areas` into a full scan, for the list and again for the count. The match now reads the area of each session it checks, and the list and the count come from one statement.
- **Home checked the same candidates in five statements,** each with a second block check per row. One statement now picks every section from one set of candidates.

Database time per request in ms, on b2b9ebe and with the change, 40 requests per case one at a time:

| Case | Before | After |
| --- | ---: | ---: |
| Search past the last page | 323 | 3.8 |
| Search from offset 200 | 67 | 8.1 |
| Search by keyword | 98 | 14 |
| Search without filters | 17 | 7.7 |
| Search with every filter, by distance | 22 | 12 |
| Home, the user with the most friends | 95 | 22 |
| Home, a typical user | 74 | 19 |

The contract lock passed 200/200, and 1,984 more Home and search requests from about 500 users gave the same bytes before and after. The plans were also checked with the hosted database's planner settings (`random_page_cost` 1.1, `jit` off, `work_mem` 2184 kB), which differ from the load test's.

## Waiting for a decision

Ordered by expected effect on production p99.

| Change | What it takes | Expected gain | Evidence |
| --- | --- | --- | --- |
| Larger or dedicated-CPU database compute | Plan change (cost) | Removes the 0.2–0.9 s stalls, if they are CPU | Stalls on trivial statements; the small compute is inferred from the settings. Check CPU and steal in the dashboard first. |
| Warm pool `min` 4 → 8 | Config only; it's pool sizing | Removes the connection opens at app launch: 25–40 ms each, over 1 s in the tail | The two launches on 21 Dec were the slow requests left; 5 connections were opened outside deploys. Not measured. |
| API in Singapore, next to the database | Hosting move | Round trip about 4 → 1 ms: about −12 ms on Home's critical path, −35 ms on sending a chat message (10–13 sequential round trips) | Round trip measured from this VM to the pooler |
| Dedicated pooler, or a direct connection (needs the IPv4 add-on) | Plan add-on (cost) | Removes Supavisor's extra hop and `pgbouncer.get_auth` (max 646 ms) from new connections | Since #156, new connections are rare, so this matters mainly at launch. |
| Precomputed counters (`sessions.joined_count` and the profile counts) kept by triggers | Migration, backfill and triggers | −10–40 ms of database time on session lists at today's size, more as tables grow; lets the `popular_nearby` sort use an index | Not measured; #161 already removed the `/users/:id/friends` cost without one. |
| Trigram index for `/users` search | Migration that re-adds `pg_trgm`, dropped in #101 | −5% p99 on the load test | Measured, inside the noise. Not recommended now. |
| Home's six reads at once; chat messages' three reads at once | Code; commits 3f097b5 and a9c30f6 | `/home` p50 −15 ms; chat messages p50 and p95 −8 ms; p99 flat on the load test | Measured, reverted under the p99 rule. They may do better on the hosted database, whose CPU isn't capped at 0.7. |
| Hedged reads | A retry | Cuts single stalls | Not recommended: it adds a retry and doubles load during stalls. |
| CORS `maxAge`, response compression | New response headers | `maxAge` saves the web build's preflight; compression helps only with large payloads | The app is Android-only and sends no preflight; payloads are small. |

#161 also asks for one decision: categories are now cached for the life of the API process. Changes through migrations are safe, because a deploy applies them before it starts the API. A manual edit to `categories` on the hosted database would show only after the next restart.

## API design changes not made

Each of these would change a response or the client, so it is outside the audit's rule.

- **`GET /bootstrap` for app launch:** the data from `/me`, `/home`, `/chats` and the unread counts in one response. A launch sends 4–6 requests at once today, each paying the auth and profile guards and needing a connection.
- **Client deduplication of identical concurrent requests:** the 16–20 Dec log has `/friends` three times and `/chats` three times within the same second.
- **A lighter session summary for Home:** each summary costs several correlated subqueries, about 16 ms of database time per summary statement on the load test before #161.
- **Field selection or `expand`,** so list screens don't pay for fields they don't show.
- **Smaller default pages** for list endpoints.
- **Keyset cursors for `/sessions`,** in place of `OFFSET` plus a total count.
- **Cheap 304s from a version counter:** the weak ETag saves the transfer, but the server still builds the whole body to compute it.
- **`/chats` refreshed by Realtime events** instead of refetching on each screen visit.

## CI

The `perf` check is in [.github/workflows/perf.yml](../../.github/workflows/perf.yml), and [README.md § CI](README.md#ci) describes it.

- **Every pull request touching `api/` or `supabase/`** runs the contract lock on the head, in about 2 min.
- **With the `perf` label,** it also compares base and head under load, on two runners in opposite order, in about 16 min.
- **Pass or fail:** it fails when a recorded response differs, or when an endpoint's best-of-two p99 regresses by more than its CI floor in [ci-noise.json](ci-noise.json) and by more than 5%.
- **Weak spots:** the floors are wide for `home` (42 ms), `sessions_search` (56 ms) and `chat_messages` (19 ms). Regressions smaller than that there still need the VM's 2,000-request comparison.

## Open items

- Compare the production request log again once there is enough traffic for a p99 per endpoint, especially after #161.
- Confirm or rule out the hosted CPU stalls in the Supabase dashboard.
- Measure the CI noise floors again after a change to the suite, the caps or the runner type ([README.md § CI](README.md#ci)).
