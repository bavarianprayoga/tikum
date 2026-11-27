# Tikum

Android app for finding participants and planning shared activities (BINUS thesis).

## Layout

| Folder | Contents |
| --- | --- |
| `app/` | Flutter app (Android). `lib/core/` holds shared code, `lib/features/<feature>/` one folder per feature. |
| `api/` | NestJS API, the only code that reads or writes tables. `src/<module>/` per feature, `src/jobs/` for pg-boss scheduled jobs. |
| `supabase/` | Database schema as SQL migrations, seed data, and the local Supabase config. |

Feature folders in `app/` and `api/` share names where possible, so one person can own a feature end to end.

## Setup (once per laptop)

1. Install Git, Node.js LTS, Docker Desktop, and Flutter with Android Studio.
2. Run `npm install` in the repo root. It installs the API packages and the pinned Supabase CLI.
3. Start Docker Desktop, then run `npx supabase start`. The first run downloads the images.
4. Copy `api/.env.example` to `api/.env` and `app/env.example.json` to `app/env.json`, and fill them in from `npx supabase status`.
5. In `app/`, run `flutter pub get`.

## Run

| What | Command |
| --- | --- |
| API on port 3000 | `npm run start:dev -w api` |
| App | in `app/`: `flutter run --dart-define-from-file=env.json` |
| Reset the local DB (all migrations + seed) | `npx supabase db reset` |
| New migration | `npx supabase migration new <name>` |

On the Android emulator your laptop is `10.0.2.2`, not `localhost`.

## Team rules

- Never commit to `main`. Start each branch from an up-to-date main (`git switch main`, `git pull`, `git switch -c feat/<name>`) and merge through a PR that one teammate approves.
- Schema changes only as files in `supabase/migrations/`. Never edit tables in the dashboard, and never let the API generate migrations.
- Every new table gets `enable row level security` in the same migration. Add policies only where the app reads a table directly (`messages`, for Realtime).
- Only merged migrations go to the cloud project: one person runs `npx supabase db push` from `main`.
- Never commit `.env`, `env.json`, keys, or the Firebase service-account file.
- `CLAUDE.md` files are personal and gitignored. Rules everyone needs go in this README.
