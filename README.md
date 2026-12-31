# Tikum

Android app for finding participants and organising shared activities.

## Repository layout

```text
.
├── api/                 NestJS (TypeScript) HTTP API. Owns all business rules and is the only writer to the database.
│   ├── src/             Feature modules (src/<module>/), shared code (src/common/), pg-boss jobs (src/jobs/)
│   ├── test/            End-to-end tests (Vitest + Supertest); test/integration/: database integration tests
│   └── bruno/           Bruno collection (OpenCollection YAML) for calling the API by hand
├── app/                 Flutter app, Android only
│   ├── lib/core/        Cross-feature code: API client, sign-in state, models, theme, shared widgets
│   ├── lib/features/    One folder per feature (auth, home, discover, sessions, chats, …)
│   └── android/         Gradle project (application id com.tikum.tikum)
├── supabase/            Supabase CLI project
│   ├── config.jsonc     Local stack configuration
│   └── migrations/      SQL migrations: the single source of truth for the database schema
├── docs/                Engineering documentation: API contract, data model, architecture
├── .github/workflows/   CI (API lint/test/build; the Docker image, pushed to GHCR from main; database types, integration and e2e tests; Flutter analyze/test)
├── compose.yaml         The deployed API: api/Dockerfile, configured by api/.env.production
├── deploy/              Continuous deployment and the nightly backup on the server, each a script and its systemd timer
├── package.json         pnpm workspace root (pins pnpm and the Supabase CLI)
└── pnpm-workspace.yaml
```

The app talks to the API for everything except sign-in (Supabase Auth), live chat delivery (Supabase Realtime) and media uploads (Supabase Storage, through signed URLs issued by the API). See [docs/backend/architecture.md](docs/backend/architecture.md).

## Prerequisites

### Backend (`api/`, `supabase/`)

| Tool | Version | Notes |
| --- | --- | --- |
| Node.js | 24 LTS or newer | Enforced through `engines` in the root `package.json`. |
| pnpm | 12 | The exact version is pinned in `packageManager`, and pnpm switches to it automatically. [Installation](https://pnpm.io/installation). |
| Docker | Docker Engine or Docker Desktop | Required by `supabase start`, which runs Postgres, Auth, Storage and Realtime in containers. |
| Supabase CLI | 3.4 | Installed as a workspace dev dependency. Run it through `pnpm exec supabase`; no global install. |
| Bruno | 3.1 or newer | Optional. API client for the collection in `api/bruno`, which uses the OpenCollection YAML format ([download](https://www.usebruno.com/downloads)). |

### App (`app/`)

| Tool | Version | Notes |
| --- | --- | --- |
| Flutter SDK | stable channel, ≥ 3.50 (Dart ≥ 3.14) | Constraint from `app/pubspec.lock`. |
| JDK | 17 | The Gradle build targets Java 17 (`app/android/app/build.gradle.kts`). Android Studio's bundled JBR works. |
| Android SDK | Platform and build tools for `flutter.compileSdkVersion` | Install through Android Studio's SDK Manager. |
| Device | Android emulator (AVD) or a physical device with USB debugging | |

Run `flutter doctor` until the Flutter, Android toolchain and Android Studio checks pass.

## Local setup

```bash
git config core.hooksPath .githooks             # once; checks format on commit, CI's quick checks on push
pnpm install                                    # API dependencies and the Supabase CLI
echo '[]' > supabase/signing_keys.json         # once; gitignored, one key per developer
pnpm exec supabase gen signing-key --algorithm ES256 --append
# writes the key into supabase/signing_keys.json (docs/backend/architecture.md § Local signing keys)
pnpm supabase:start                             # first run pulls the Docker images; applies the migrations
pnpm exec supabase status -o env                # URLs and keys for the two files below

cp api/.env.example api/.env                    # fill in SUPABASE_SECRET_KEY
cp app/env.example.json app/env.json            # fill in SUPABASE_PUBLISHABLE_KEY

(cd app && flutter pub get)
```

Local endpoints:

| Service | Host URL | From the Android emulator |
| --- | --- | --- |
| API | `http://localhost:3000` | `http://10.0.2.2:3000` |
| Supabase API (Auth, Storage, Realtime) | `http://127.0.0.1:54321` | `http://10.0.2.2:54321` |
| Postgres | `postgresql://postgres:postgres@127.0.0.1:54322/postgres` | n/a |
| Supabase Studio, when started (below) | `http://127.0.0.1:54323` | n/a |
| Mail testing UI (auth emails) | `http://127.0.0.1:54324` | n/a |

`pnpm supabase:start` leaves out what neither the API nor the app uses: Studio, the `postgres-meta` service behind it, PostgREST and Edge Functions. They take about 600 MB of memory, and Studio and `postgres-meta` keep using CPU while idle. To browse the database in Studio, run `pnpm exec supabase stop`, then `pnpm exec supabase start`, which starts everything; the data stays.

The emulator reaches the host machine at `10.0.2.2`. A physical device needs the host's LAN IP in `app/env.json`, or `adb reverse tcp:3000 tcp:3000` and `adb reverse tcp:54321 tcp:54321` with `localhost` URLs.

Image URLs (avatars, covers, chat media) come from the API, which builds them from its own `SUPABASE_URL`, `http://127.0.0.1:54321`. That address is the device itself, so with `10.0.2.2` or a LAN IP everything works except images. To see them on the emulator or a device, use the two `adb reverse` commands above and `localhost` URLs in `app/env.json`.

## Configuration

`api/.env` is loaded by the `start`, `start:dev` and `start:debug` scripts through `nest start --env-file .env`, and by `cli` through `node --env-file .env`. `start:prod` reads the process environment only.

| Variable | Description |
| --- | --- |
| `PORT` | HTTP port (default `3000`). |
| `DATABASE_URL` | Postgres connection string. Local: `postgresql://postgres:postgres@127.0.0.1:54322/postgres`. |
| `SUPABASE_URL` | Supabase API URL. Used for JWKS (token verification) and Storage. |
| `SUPABASE_SECRET_KEY` | Secret API key. Server-side only, used to issue signed upload URLs. Never ship it in the app. |
| `GOOGLE_MAPS_API_KEY` | Google Maps Platform server key for Places API (New) and the Geocoding API ([reference-data.md](docs/backend/api/reference-data.md)). Server-side only. Any non-empty value starts the API; `/places/*` then answers `502 UPSTREAM_UNAVAILABLE`. |
| `FIREBASE_SERVICE_ACCOUNT` | The Firebase Admin SDK service account JSON, as the variable's value (not a file path), for push ([notifications.md § Push](docs/backend/notifications.md#push-fcm)). Server-side only. Any non-empty value starts the API; push delivery jobs then fail and retry. |
| `SENTRY_DSN` | Optional. The Sentry project errors are sent to ([architecture.md § Error tracking](docs/backend/architecture.md#error-tracking)). Set on the server only: without it, errors are just logged. |

`app/env.json` is compiled into the app with `--dart-define-from-file`, so it must only contain values that are safe to publish.

| Key | Description |
| --- | --- |
| `API_URL` | API base URL, without the `/v1` prefix. |
| `SUPABASE_URL` | Supabase API URL. |
| `SUPABASE_PUBLISHABLE_KEY` | Publishable (client) API key. |
| `GOOGLE_WEB_CLIENT_ID` | Optional. Google Cloud Web OAuth client id for "Sign in with Google" ([architecture.md § Authentication](docs/frontend/architecture.md#authentication)). |
| `CONTACT_EMAIL` | Optional. Address behind Help → Contact us. Without it the row is hidden. |

## Running

### API

```bash
pnpm --filter api start:dev       # watch mode on PORT (default 3000)
pnpm --filter api start:debug     # watch mode with the Node inspector attached
```

To call the API by hand, open `api/bruno` in Bruno and copy `api/bruno/.env.example` to `api/bruno/.env` (gitignored). It holds the local publishable key and the email and password of an existing local user for the `dev` environment, the development API. The `local` (`http://localhost:8080`) and `remote` (Tailscale Funnel) environments call the compose container ([API image](#api-image-deployment)) and read the hosted project's values from the same file. Run **Supabase Auth → Sign in** first. It stores the access token for the session, and the API requests send it as a Bearer token. The same collection runs headless with the [Bruno CLI](https://docs.usebruno.com/bru-cli/overview), which reads the same `.env`:

```bash
cd api/bruno && pnpm dlx @usebruno/cli run --env dev   # signs in, then runs every request
```

### Developer commands

`api/src/cli.ts` runs the tasks that have no endpoint, because Tikum has no admin panel ([notifications.md § Types](docs/backend/notifications.md#types)). It creates the Nest application without initialising it, so no lifecycle hook runs and no job worker registers. Only `review-report` starts pg-boss, without workers, because a removed session's `session_cancelled` is pushed and queues `notification-delivery` jobs for the running API; the other notices are feed-only and queue no job.

| Command | Effects |
| --- | --- |
| `list-reports` | Lists the pending reports, oldest first, with each target's pending count and the offender's username, strike count and suspension. |
| `show-report <report_id>` | Shows a report, its target and the offender with their earlier reports. Exits with 1 on `not_found`. |
| `review-report <report_id> <decision>` | Closes every pending report on the report's target with `decision` (`none`, `warn`, `suspend <days>` or `ban`), notifies the reporters, and applies the decision to the content and the offender ([social.md § Reviewing reports](docs/backend/api/social.md#reviewing-reports)). Prints `reviewed` with the number of reports closed, `already_reviewed` or `not_found`; exits with 1 on `not_found`, a failed Auth ban, or invalid arguments. |
| `unsuspend-user <user_id>` | Ends a suspension early. Prints `unsuspended` or `not_suspended`. |
| `notify-terms-updated` | Sends `terms_updated` to every user whose account isn't deleted, in one transaction. Prints the number of users notified. |

Locally, against the database in `api/.env` (the script builds first):

```bash
pnpm --filter api cli list-reports
pnpm --filter api cli show-report <report_id>
pnpm --filter api cli review-report <report_id> suspend 7
pnpm --filter api cli unsuspend-user <user_id>
pnpm --filter api cli notify-terms-updated
```

On the server, inside the running API container, whose environment already holds the hosted configuration ([API image](#api-image-deployment)):

```bash
docker compose exec api node dist/cli.js list-reports
docker compose exec api node dist/cli.js review-report <report_id> warn
docker compose exec api node dist/cli.js notify-terms-updated
```

### App

```bash
cd app
flutter devices                                  # list emulators and connected devices
flutter run --dart-define-from-file=env.json     # add -d <device-id> to pick one
```

### Database

```bash
pnpm exec supabase migration new <name>   # creates supabase/migrations/<timestamp>_<name>.sql
pnpm exec supabase db reset               # recreates the local database from all migrations
pnpm --filter api db:types                # regenerates api/src/database/database.types.ts after a schema change
pnpm exec supabase status                 # URLs and keys of the running stack
pnpm exec supabase stop                   # stops the stack and keeps its data volumes
```

### Checks

CI runs the same commands on every pull request and on pushes to `main`.

```bash
pnpm --filter api lint            # bun lint (type-aware)
pnpm --filter api typecheck       # bun check, the tests too
pnpm --filter api layers          # import direction between the API's modules (dependency-cruiser)
pnpm --filter api test            # unit tests (Vitest)
pnpm --filter api test:integration  # database integration tests (local Supabase running)
pnpm --filter api test:e2e        # end-to-end tests (local Supabase running)
pnpm --filter api test:cov        # unit tests with coverage
pnpm --filter api format          # bun fmt
pnpm --filter api duplicates origin/main  # code copied inside api/src since origin/main (jscpd)

cd app && flutter analyze
tool/test-shard.sh                # in app/: every app test, in 4 processes
flutter test test/home_test.dart  # in app/: one file, while you work on it
```

`tool/test-shard.sh` runs what a bare `flutter test` runs, for less than half the CPU time and 2 GB of disk writes instead of 28: `flutter test` compiles and starts every test file on its own.

The pre-commit hook ([.githooks/pre-commit](.githooks/pre-commit)) checks the format of the files a commit changes, and lints the API's with the rules that need only that file. The pre-push hook ([.githooks/pre-push](.githooks/pre-push)) runs the ones that need no database, on the parts a push changes: lint, types, layers, unit tests and formatting for `api/`, and analysis, formatting and import layers for `app/`. `--no-verify` skips either.

Every `flutter test` run also writes its failures, in full, to `app/build/test-failures.txt`. Read that file instead of running the tests again to see them.

## Building

### API

```bash
pnpm --filter api build           # compiles to api/dist
pnpm --filter api start:prod      # node dist/main; configuration comes from the environment
```

### API image (deployment)

The API runs on the project's server as a Docker container against the hosted Supabase project. `api/Dockerfile` builds from the repository root, where the workspace lockfile is: a build stage compiles `dist/` and `pnpm deploy --prod` copies the production dependencies, and the runtime stage runs `node dist/main.js` as the unprivileged `node` user with `NODE_ENV=production` (`/v1/docs` off). The base is `node:24-trixie-slim`: Node.js supports glibc on arm64 and x64 as tier 1, and musl (Alpine) only on x64, as tier 2 ([Node.js: platform list](https://github.com/nodejs/node/blob/v24.x/BUILDING.md#platform-list)). Node is PID 1, so `docker stop` reaches the shutdown hooks, which stop pg-boss before the database pool closes. `compose.yaml` sets `stop_grace_period: 40s`, so Docker doesn't kill the container before pg-boss's 30 s wait for running handlers ends. The image's health check calls `GET /v1/health`, which also checks the database.

`compose.yaml` reads `api/.env.production` (gitignored): the variables of `api/.env.example` with the hosted values. `DATABASE_URL` is the Session pooler string ([database.md § Connections](docs/backend/database.md#connections)). It publishes the API on host port `API_PORT` (default `8080`), so `3000` stays free for the development API and the Bruno collection. Migrations aren't part of the image; the deploy applies them with `supabase db push` ([database.md](docs/backend/database.md#migrations-workflow)).

Deployment is continuous and pull-based:

1. On a push to `main`, the `docker` CI job builds the image on an arm64 runner, labels it with the commit (`org.opencontainers.image.revision`) and pushes it to `ghcr.io/bavarianprayoga/tikum-api:<commit>`. The `org.opencontainers.image.source` label links the package to this repository ([GitHub: labelling container images](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry#labelling-container-images)).
2. On the server, the user systemd timer `tikum-deploy.timer` runs [`deploy/deploy.sh`](deploy/deploy.sh) every two minutes from a dedicated clone, `~/tikum-deploy`. The script reads the newest commit on `main` whose CI run succeeded. CI runs once at a time on `main`, and of the pushes that arrive during a run only the newest gets its own, so a commit in between has no image. When the container runs neither that commit nor a newer one, it checks the clone out at the commit, pulls its image, applies its migrations to the hosted project (`supabase db push --remote=<DATABASE_URL>`, from the clone's `api/.env.production`), and replaces the container with `docker compose up --wait`, which returns once the health check passes ([Docker: compose up](https://docs.docker.com/reference/cli/docker/compose/up/)). The health check probes every 2 s during its start period ([Dockerfile: HEALTHCHECK](https://docs.docker.com/reference/dockerfile/#healthcheck)).
3. When the health check fails, the script starts the previous image again. The migrations stay applied, so each migration has to work with the API already running ([database.md § Migrations workflow](docs/backend/database.md#migrations-workflow)). A commit whose migrations or health check failed is listed in `~/.local/state/tikum-deploy/failed` and skipped; the next green commit on `main` replaces it.
4. A commit that doesn't deploy opens an issue in the API's Sentry project, "Deploy of … failed", which Sentry mails. It opens at once when the commit is listed as failed. When the newest CI run on `main` ends without passing, the issue is "CI of … on main didn't pass" and links to the run. Any other failure is tried again by the next run and opens one only when that run fails as well. When GitHub itself can't be read, that's at most one issue a day. The reason is in the deploy log below. A timer that isn't running reports nothing.

The server pulls, so GitHub holds no credentials for it, and only code merged to `main` that passed CI runs there. A self-hosted Actions runner would run any branch's workflow on the server, and GitHub advises against them on public repositories ([GitHub: secure use reference](https://docs.github.com/en/actions/reference/security/secure-use)).

Setup on the server, once. It needs Docker with Compose v2, git, curl, jq, flock, Node.js through nvm (`~/.nvm/nvm.sh`), and pnpm installed standalone in `~/.local/share/pnpm` ([pnpm: installation](https://pnpm.io/installation)). Node.js 25 and later ship without Corepack, so pnpm doesn't come with nvm's Node.js ([Node.js 25 release notes](https://nodejs.org/en/blog/release/v25.0.0)). The GHCR package has to be public, or the server logged in to `ghcr.io`.

```bash
git clone https://github.com/bavarianprayoga/tikum.git ~/tikum-deploy
cp api/.env.production ~/tikum-deploy/api/.env.production   # the production configuration lives in the clone
mkdir -p ~/.config/systemd/user
ln -s ~/tikum-deploy/deploy/tikum-deploy.service ~/tikum-deploy/deploy/tikum-deploy.timer ~/.config/systemd/user/
loginctl enable-linger "$USER"                              # user timers run without a login session
systemctl --user daemon-reload
systemctl --user enable --now tikum-deploy.timer
```

Operations, from `~/tikum-deploy`:

```bash
journalctl --user -u tikum-deploy -f       # deploy log
systemctl --user list-timers               # next run
systemctl --user stop tikum-deploy.timer   # pause deploys; start it again to resume
docker compose ps                          # state and health
docker compose logs -f api                 # API logs of the running container
journalctl CONTAINER_NAME=tikum-api-1 --since "2026-12-16 18:00" --until "2026-12-16 19:00"   # API logs, earlier containers included
```

The API logs to journald (`logging.driver: journald` in `compose.yaml`), so its logs outlive the container a deploy replaces; the `json-file` default deletes them with it ([Docker: journald logging driver](https://docs.docker.com/engine/logging/drivers/journald/)). Compose names the container `tikum-api-1` (project `tikum`, service `api`) every time, so `CONTAINER_NAME=tikum-api-1` matches all of them. The server's journal is persistent and keeps 30 days (`/etc/systemd/journald.conf.d/30-day-retention.conf`); reading it needs the `adm` or `systemd-journal` group. The API writes one line per request except `GET /v1/health`: method, path without the query string or the push token of `DELETE /me/device-token/{token}`, status, duration, user id and request id, e.g. `GET /v1/me 200 43ms user=4f46973f-… request=4f8d5e0a-…`. A line ending in `client closed before the response finished` is a request the client gave up on. The request id is the response's `X-Request-Id` ([conventions.md § Request id](docs/backend/api/conventions.md#request-id)), and a `500`'s error line names it too, so `journalctl CONTAINER_NAME=tikum-api-1 --grep <request id>` finds both.

`docker compose up -d --build` builds a working tree as `ghcr.io/bavarianprayoga/tikum-api:local` and replaces the container. Stop the timer first, or the next run puts the newest green commit back within two minutes.

### Backups

The Supabase free plan has no backups ([Supabase: database backups](https://supabase.com/docs/guides/platform/backups)), so the user systemd timer `tikum-backup.timer` runs [`deploy/backup.sh`](deploy/backup.sh) on the server every night at 03:30 WIB. It writes to `~/tikum-backups`, which only the server's user can read:

| Path | Contents | Deleted |
| --- | --- | --- |
| `db/<time>-<commit>.dump` | A `pg_dump` archive of the accounts, the app's data and the scheduled jobs. `<commit>` is the deployed commit, whose migrations the tables follow. Without the districts and areas, which the migrations bring, and without sign-ins. | After two nights |
| `files/<bucket>/<path>` | The photos and videos in Storage. A file is downloaded once, since its path is never used for another file. | Two nights after it's gone from Storage |

A run that fails deletes nothing, so the last good backups stay. Each good run checks in with the Sentry cron monitor `tikum-backup`, which opens an issue when no check-in has come by 04:30 ([Sentry: Crons](https://docs.sentry.io/product/crons/getting-started/http/)). What someone deletes in the app stays in the backups for up to two days. The Auth settings that live only in the dashboard aren't in them ([architecture.md § Hosting](docs/backend/architecture.md#hosting)).

Setup on the server, once, after the [deployment](#api-image-deployment)'s:

```bash
ln -s ~/tikum-deploy/deploy/tikum-backup.service ~/tikum-deploy/deploy/tikum-backup.timer ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now tikum-backup.timer
systemctl --user start tikum-backup      # a backup now
journalctl --user -u tikum-backup        # what each night stored
```

To restore into a new, empty Supabase project, stop the API and the deploy timer, check out the commit in the dump's name, and apply its migrations with `supabase db push --remote=<url>`. Then load the dump and upload the files, with the new project's values in `DATABASE_URL`, `SUPABASE_URL` and `SUPABASE_SECRET_KEY`:

```bash
docker run --rm -e DATABASE_URL -v ~/tikum-backups/db/<time>-<commit>.dump:/dump:ro postgres:17-alpine sh -c '{
  echo "set session_replication_role = replica; truncate public.categories cascade; create schema pgboss;"
  pg_restore --no-owner --schema=pgboss -f - /dump
  pg_restore --data-only --schema=auth --table=users --table=identities -f - /dump
  pg_restore --data-only --schema=public -f - /dump
} | psql "$DATABASE_URL" -X --quiet --output /dev/null --set ON_ERROR_STOP=1 --single-transaction'

cd ~/tikum-backups/files
find * -type f | while read -r file; do
  curl --fail --silent --show-error --output /dev/null --header "apikey: $SUPABASE_SECRET_KEY" \
    --header "Content-Type: $(file --brief --mime-type "$file")" --data-binary "@$file" \
    "$SUPABASE_URL/storage/v1/object/$file"
done
```

`session_replication_role = replica` keeps triggers and foreign keys from acting on rows that arrive one table at a time. Everyone keeps their password and signs in again. When the API starts, it runs the jobs that came due since the backup: sessions start, end or get cancelled late, and reminders that are too old are skipped ([jobs.md](docs/backend/jobs.md)).

### App

`env.json` for a distributable build must point at the deployed API and Supabase project.

```bash
cd app
flutter build apk --debug --target-platform android-x64 --dart-define-from-file=env.json  # for an emulator: build/app/outputs/flutter-apk/app-debug.apk
flutter build apk --release --split-per-abi --dart-define-from-file=env.json  # one APK per ABI, for sideloading
flutter build appbundle --release --dart-define-from-file=env.json            # build/app/outputs/bundle/release/app-release.aab, for Google Play
```

A debug build for a phone, or for an emulator on an Apple silicon Mac, takes `--target-platform android-arm64`. Without the option it packs the engine for three ABIs, which doubles `app/build` to 2.4 GB. `flutter run` already builds only for the connected device.

Release builds are currently signed with the debug keystore (`app/android/app/build.gradle.kts`). Set up an upload keystore before distributing anything: [Build and release an Android app](https://docs.flutter.dev/deployment/android#sign-the-app).

## Documentation

| Resource | Contents |
| --- | --- |
| [docs/](docs/README.md) | API contract, product rules, database, storage, realtime, jobs, notifications, backend and app architecture, open items |
| [docs/frontend/app-structure.md](docs/frontend/app-structure.md) | Screens and navigation |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Branching, reviews, commits, migrations, secrets |
