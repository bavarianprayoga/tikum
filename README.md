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
│   ├── lib/core/        Cross-feature code: API client, models, theme, routing, shared widgets
│   ├── lib/features/    One folder per feature (auth, home, discover, sessions, chats, …)
│   └── android/         Gradle project (application id com.tikum.tikum)
├── supabase/            Supabase CLI project
│   ├── config.jsonc     Local stack configuration
│   ├── migrations/      SQL migrations: the single source of truth for the database schema
│   └── seed.sql         Reference and sample data, applied by `supabase db reset`
├── docs/                Engineering documentation: API contract, data model, architecture
├── .github/workflows/   CI (API lint/test/build; the Docker image; database types, integration and e2e tests; Flutter analyze/test)
├── compose.yaml         The deployed API: api/Dockerfile, configured by api/.env.production
├── package.json         pnpm workspace root (pins pnpm and the Supabase CLI)
└── pnpm-workspace.yaml
```

The app talks to the API for everything except sign-in (Supabase Auth), live chat delivery (Supabase Realtime) and media uploads (Supabase Storage, through signed URLs issued by the API). See [docs/backend/architecture.md](docs/backend/architecture.md).

## Prerequisites

### Backend (`api/`, `supabase/`)

| Tool | Version | Notes |
| --- | --- | --- |
| Node.js | 24 LTS or newer | Enforced through `engines` in the root `package.json`. |
| pnpm | 12 | The exact version is pinned in `packageManager` (currently `pnpm@12.18.0`), and pnpm switches to it automatically. [Installation](https://pnpm.io/installation). |
| Docker | Docker Engine or Docker Desktop | Required by `supabase start`, which runs Postgres, Auth, Storage, Realtime and Studio in containers. |
| Supabase CLI | 3.4 | Installed as a workspace dev dependency. Run it through `pnpm exec supabase`; no global install. |
| Bruno | 3.1 or newer | Optional. API client for the collection in `api/bruno`, which uses the OpenCollection YAML format ([download](https://www.usebruno.com/downloads)). |

### App (`app/`)

| Tool | Version | Notes |
| --- | --- | --- |
| Flutter SDK | stable channel, ≥ 3.47 (Dart ≥ 3.14) | Constraint from `app/pubspec.lock`. |
| JDK | 17 | The Gradle build targets Java 17 (`app/android/app/build.gradle.kts`). Android Studio's bundled JBR works. |
| Android SDK | Platform and build tools for `flutter.compileSdkVersion` | Install through Android Studio's SDK Manager. |
| Device | Android emulator (AVD) or a physical device with USB debugging | |

Run `flutter doctor` until the Flutter, Android toolchain and Android Studio checks pass.

## Local setup

```bash
pnpm install                                    # API dependencies and the Supabase CLI
echo '[]' > supabase/signing_keys.json         # once; gitignored, one key per developer
pnpm exec supabase gen signing-key --algorithm ES256 --append
# writes the key into supabase/signing_keys.json (docs/backend/architecture.md § Local signing keys)
pnpm exec supabase start                        # first run pulls the Docker images; applies the migrations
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
| Supabase Studio | `http://127.0.0.1:54323` | n/a |
| Mail testing UI (auth emails) | `http://127.0.0.1:54324` | n/a |

The emulator reaches the host machine at `10.0.2.2`. A physical device needs the host's LAN IP in `app/env.json`, or `adb reverse tcp:3000 tcp:3000` and `adb reverse tcp:54321 tcp:54321` with `localhost` URLs.

## Configuration

`api/.env` is loaded by the `start`, `start:dev` and `start:debug` scripts through `nest start --env-file .env`. `start:prod` reads the process environment only.

| Variable | Description |
| --- | --- |
| `PORT` | HTTP port (default `3000`). |
| `DATABASE_URL` | Postgres connection string. Local: `postgresql://postgres:postgres@127.0.0.1:54322/postgres`. |
| `SUPABASE_URL` | Supabase API URL. Used for JWKS (token verification) and Storage. |
| `SUPABASE_SECRET_KEY` | Secret API key. Server-side only, used to issue signed upload URLs. Never ship it in the app. |
| `GOOGLE_MAPS_API_KEY` | Google Maps Platform server key for Places API (New) and the Geocoding API ([reference-data.md](docs/backend/api/reference-data.md)). Server-side only. Any non-empty value starts the API; `/places/*` then answers `502 UPSTREAM_UNAVAILABLE`. |
| `REVERSE_GEOCODER` | `google` (default) or `opencage`: the upstream of `GET /places/reverse-geocode` ([reference-data.md](docs/backend/api/reference-data.md#get-placesreverse-geocode)). Temporary: `opencage` until billing is enabled on the Google project. |
| `OPENCAGE_API_KEY` | OpenCage Geocoding API key. Required when `REVERSE_GEOCODER=opencage`. Server-side only. |
| `FIREBASE_SERVICE_ACCOUNT` | The Firebase Admin SDK service account JSON, as the variable's value (not a file path), for push ([notifications.md § Push](docs/backend/notifications.md#push-fcm)). Server-side only. Any non-empty value starts the API; push delivery jobs then fail and retry. |

`app/env.json` is compiled into the app with `--dart-define-from-file`, so it must only contain values that are safe to publish.

| Key | Description |
| --- | --- |
| `API_URL` | API base URL, without the `/v1` prefix. |
| `SUPABASE_URL` | Supabase API URL. |
| `SUPABASE_PUBLISHABLE_KEY` | Publishable (client) API key. |

## Running

### API

```bash
pnpm --filter api start:dev       # watch mode on PORT (default 3000)
pnpm --filter api start:debug     # watch mode with the Node inspector attached
```

To call the API by hand, open `api/bruno` in Bruno and copy `api/bruno/.env.example` to `api/bruno/.env` (gitignored). It holds the local publishable key and the email and password of an existing local user. Run **Supabase Auth → Sign in** first. It stores the access token for the session, and the API requests send it as a Bearer token. The same collection runs headless with the [Bruno CLI](https://docs.usebruno.com/bru-cli/overview), which reads the same `.env`:

```bash
cd api/bruno && pnpm dlx @usebruno/cli run --env local   # signs in, then runs every request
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
pnpm exec supabase db reset               # recreates the local database: all migrations, then seed.sql
pnpm --filter api db:types                # regenerates api/src/database/database.types.ts after a schema change
pnpm exec supabase status                 # URLs and keys of the running stack
pnpm exec supabase stop                   # stops the stack and keeps its data volumes
```

### Checks

CI runs the same commands on every pull request and on pushes to `main`.

```bash
pnpm --filter api lint            # oxlint (type-aware)
pnpm --filter api test            # unit tests (Vitest)
pnpm --filter api test:integration  # database integration tests (local Supabase running)
pnpm --filter api test:e2e        # end-to-end tests (local Supabase running)
pnpm --filter api test:cov        # unit tests with coverage
pnpm --filter api format          # Prettier

cd app && flutter analyze && flutter test
```

## Building

### API

```bash
pnpm --filter api build           # compiles to api/dist
pnpm --filter api start:prod      # node dist/main; configuration comes from the environment
```

### API image (deployment)

The API runs on the project's server as a Docker container against the hosted Supabase project. `api/Dockerfile` builds from the repository root, where the workspace lockfile is: a build stage compiles `dist/` and `pnpm deploy --prod` copies the production dependencies, and the runtime stage runs `node dist/main.js` as the unprivileged `node` user with `NODE_ENV=production` (`/v1/docs` off). The base is `node:24-trixie-slim`: Node.js supports glibc on arm64 and x64 as tier 1, and musl (Alpine) only on x64, as tier 2 ([Node.js: platform list](https://github.com/nodejs/node/blob/v24.x/BUILDING.md#platform-list)). Node is PID 1, so `docker stop` reaches the shutdown hooks, which stop pg-boss before the database pool closes. The image's health check calls `GET /v1/health`, which also checks the database.

`compose.yaml` reads `api/.env.production` (gitignored): the variables of `api/.env.example` with the hosted values. `DATABASE_URL` is the Session pooler string ([database.md § Connections](docs/backend/database.md#connections)). It publishes the API on host port `API_PORT` (default `8080`), so `3000` stays free for the development API and the Bruno collection. Migrations aren't part of the image; they reach the hosted project with `supabase db push` ([database.md](docs/backend/database.md#migrations-workflow)).

```bash
docker compose up -d --build      # build the image and start or replace the container
docker compose ps                 # state and health
docker compose logs -f api        # logs (rotated: 3 files of 10 MB)
docker compose down               # stop and remove the container
```

### App

`env.json` for a distributable build must point at the deployed API and Supabase project.

```bash
cd app
flutter build apk --debug --dart-define-from-file=env.json                    # build/app/outputs/flutter-apk/app-debug.apk
flutter build apk --release --split-per-abi --dart-define-from-file=env.json  # one APK per ABI, for sideloading
flutter build appbundle --release --dart-define-from-file=env.json            # build/app/outputs/bundle/release/app-release.aab, for Google Play
```

Release builds are currently signed with the debug keystore (`app/android/app/build.gradle.kts`). Set up an upload keystore before distributing anything: [Build and release an Android app](https://docs.flutter.dev/deployment/android#sign-the-app).

## Documentation

| Resource | Contents |
| --- | --- |
| [docs/](docs/README.md) | API contract, database, storage, realtime, jobs, notifications, backend and app architecture |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Branching, reviews, commits, migrations, secrets |
| [Notion: Tikum](https://app.notion.com/p/087351f1b7de826ba9288145ef96db81) | Project hub |
| [Notion: Tech stack](https://app.notion.com/p/417351f1b7de81d18494f93c91706acb) | Components and how they connect |
| [Notion: App structure](https://app.notion.com/p/415351f1b7de801e8997caeadb15d829) | Screens and navigation |
| [Notion: Design decisions](https://app.notion.com/p/415351f1b7de8044a4b2f09fa40f0178) | Product rules and their rationale |
| [Notion: Location resolver](https://app.notion.com/p/415351f1b7de81a396bfd9b3e4c9b3e6) | Venue search, area matching and display rules |
| [Thesis proposal (Google Docs)](https://docs.google.com/document/d/1X2S1lRzOGmt1qdVoK19C7KvodCsgn83g2SmdZjiSM00/edit?tab=t.69n0gs1no1n4) | Requirements, use cases, UML, data design (§3.3.4) |
| [Figma: Tikum Mockup 8 Golden Rules](https://www.figma.com/design/F8buiiPa6ZqeIUYt66Yz2d/?node-id=644-16270) | UI design |
