# Contributing

## Branches and pull requests

`main` is protected: changes land through pull requests that pass CI (`api`, `docker`, `db` and `app` jobs) and CodeQL. No approving review is required. Force-pushes and deletion of `main` are blocked. Repository admins can bypass these rules.

1. Branch from an up-to-date `main`: `git switch main && git pull && git switch -c <type>/<short-name>`.
2. Branch prefixes: `feat/`, `fix/`, `refactor/`, `docs/`, `chore/`, `test/`.
3. Keep a pull request to one concern. A pull request that changes the API contract updates [docs/backend/api](docs/backend/api/README.md) in the same pull request, including `openapi.json` there: regenerate it with `pnpm --filter api openapi`. A changed response shape also changes the route's zod response schema (next to the presenter, or in the module's `.schemas.ts`): `nest build` fails when a presenter disagrees with its schema, and the end-to-end tests fail when a response body does. The `api` CI job fails when it's out of date and annotates the pull request with the breaking changes it finds. Its unit tests fail when the endpoint index or `objects.md` disagrees with `openapi.json`.
4. A pull request that touches `api/` or `supabase/` also runs the `perf` check ([api/perf/README.md § CI](api/perf/README.md#ci)). It fails when a recorded API response changes (the contract lock). With the `perf` label, which belongs on a pull request that changes a query or a hot path, it also compares the load against the base (about 16 min) and fails when an endpoint's p99 gets worse than its base's by more than the CI noise floor and 5%. Recorded responses are never re-recorded wholesale: an intended response change re-records only its own cases with `api/perf/contract.sh record --replace '<case name>'`, and commits the updated `api/perf/contract/snapshots.json` in a commit of its own for review.
5. Rebase on `main` before requesting review if `main` has moved. Delete the branch after merging.

Stacked pull requests are fine for large features, but each one has to build, pass CI and be reviewable on its own.

## Commits

[Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/): `<type>(<scope>): <summary>`, imperative mood, no trailing period.

- Types: `feat`, `fix`, `refactor`, `perf`, `test`, `docs`, `build`, `ci`, `chore`, `style`.
- Scopes: `api`, `app`, `db` (migrations and seed), `docs`, `ci`. Omit the scope for repository-wide changes.
- The body explains why. Reference issues with `Closes #<n>`.

## Toolchain

- pnpm is the only package manager. Don't commit `package-lock.json` or `yarn.lock`. Add dependencies with `pnpm --filter <package> add <dep>`.
- Changes to the toolchain (package manager, framework major versions, linters, CI) go through their own pull request with a stated reason.
- API: `pnpm --filter api format` (`bun fmt`, with `api/.prettierrc`), `pnpm --filter api lint` (`bun lint`, with `api/.oxlintrc.json`), `pnpm --filter api typecheck` (`bun check`, the tests too) and `pnpm --filter api layers` (dependency-cruiser, [architecture.md § Module layers](docs/backend/architecture.md#module-layers)) must be clean.
- App: Flutter 3.50.1, the version CI pins. `dart format lib test` and `flutter analyze` must be clean. (`dart format .` crashes on Windows once `app/build` holds an APK build.)
- Turn on the git hooks once per clone with `git config core.hooksPath .githooks`. The pre-commit hook checks the format of the files you commit and lints the API's, without the rules that read other files; the pre-push hook stops a push that would fail CI's formatting, lint, type, layer or unit test checks.
- `pnpm --filter api duplicates origin/main` (jscpd) lists code a branch copied inside `api/src`: 70 tokens or more, tests left out. The `api-duplicates` CI job runs it on every pull request. Share the code instead, or merge anyway when two copies are the better design: the job isn't a required check.

## Database changes

The schema lives only in `supabase/migrations/`. Details: [docs/backend/database.md](docs/backend/database.md).

- Create migrations with `pnpm exec supabase migration new <name>` and write them in SQL. Don't change the schema in Studio or the hosted dashboard, and don't let any tool in the API generate migrations.
- Every new table enables row level security in the same migration. Add policies only for tables the app reads directly. Currently that's Realtime: select on `messages` and `chat_room_changes` (Postgres Changes), and select and insert on `realtime.messages` (the typing Broadcast).
- `pnpm exec supabase db reset` must succeed on the branch before review.
- Regenerate the API's database types after a schema change (`pnpm --filter api db:types`, after `db reset`) and commit them with the migration. The `db` CI job fails when they don't match the migrations.
- Applied migrations are immutable. Fix a merged migration with a new migration.
- A migration has to work with the API already running. Drop or rename a column or table in a later pull request than the one that stops the API using it, and give a new `NOT NULL` column a default ([database.md § Migrations workflow](docs/backend/database.md#migrations-workflow)).
- Only migrations merged to `main` reach the hosted project: the server's deploy applies them once CI passes, before it starts the new API ([README.md § API image (deployment)](README.md#api-image-deployment)).

## Secrets

Never commit `.env`, `env.json`, API keys, the Firebase service-account JSON, signing keys (`supabase/signing_keys.json`) or Android keystores (`key.properties`, `*.jks`, `*.keystore`). The `.gitignore` files cover these paths. If a secret is committed, rotate it: removing it from history is not enough.

## Personal agent files

`CLAUDE.md`, `CLAUDE.local.md`, `AGENTS.md` and `.claude/` are personal and gitignored. Conventions that apply to everyone belong in this file or in `docs/`, where both people and coding agents read them.
