# Tikum engineering documentation

Contract and design documentation for the Tikum API and the Android app. The thesis proposal defines the requirements ([root README](../README.md#documentation)). These pages hold the product rules, the app's screen structure and the implementable contract.

**Status:** API contract `v1`, draft. Every endpoint in `docs/backend/api` is implemented, and [openapi.json](backend/api/openapi.json) is generated from the code. The contract changes through pull requests that update these pages together with the code (see [CONTRIBUTING.md](../CONTRIBUTING.md)).

## Map

| Page | Contents |
| --- | --- |
| [backend/architecture.md](backend/architecture.md) | Layers, domain model, NestJS modules, request lifecycle, persistence, auth, side effects, configuration, hosting, testing, decision record |
| [backend/api/README.md](backend/api/README.md) | Endpoint index with thesis traceability |
| [backend/api/conventions.md](backend/api/conventions.md) | Base URL, authentication, JSON format, time, money, pagination, errors, idempotency |
| [backend/api/objects.md](backend/api/objects.md) | Shared response objects (`Session`, `ProfileSummary`, `ChatRoom`, `Message`, …) |
| [backend/api/me.md](backend/api/me.md) | Profile creation, account settings, device tokens, notification settings, own sessions |
| [backend/api/reference-data.md](backend/api/reference-data.md) | Categories, areas, Google Places proxy |
| [backend/api/sessions.md](backend/api/sessions.md) | Home feed, search, detail, create, edit, delete draft, cancel, reschedule |
| [backend/api/participation.md](backend/api/participation.md) | Join, leave, participants, join requests, attendance, invitations |
| [backend/api/chats.md](backend/api/chats.md) | Chat rooms, messages, message requests, read state |
| [backend/api/social.md](backend/api/social.md) | User search, profiles, friends, blocks, reports |
| [backend/api/notifications.md](backend/api/notifications.md) | Notification feed and read state |
| [backend/api/uploads.md](backend/api/uploads.md) | Signed upload URLs |
| [backend/database.md](backend/database.md) | Tables, constraints, indexes, RLS, migrations, type generation, seed data |
| [backend/storage.md](backend/storage.md) | Buckets, object paths, upload and download flow |
| [backend/realtime.md](backend/realtime.md) | Live chat delivery through Postgres Changes |
| [backend/jobs.md](backend/jobs.md) | pg-boss queues, schedules, idempotency |
| [backend/notifications.md](backend/notifications.md) | Notification types, recipients, push (FCM) delivery |
| [frontend/architecture.md](frontend/architecture.md) | App-side integration: auth, API client, realtime, uploads, push, deep links, formatting |
| [frontend/app-structure.md](frontend/app-structure.md) | Screens, navigation and the product rules that apply on the device |
| [qa-testing-guide.md](qa-testing-guide.md) | Manual testing: running the app, test accounts, code map, checklist per area, bug report template |

## Sources and precedence

1. **Thesis proposal §3.3** (data design in §3.3.4, use cases in Tabel 3.6–3.14, functions in Tabel 3.3) defines tables, columns, status values and the API operations in Tabel 3.38. Names in code and JSON follow it.
2. **This folder** defines the product rules the thesis doesn't spell out (edit classification, reserved spots, reminders, invite links, …) and resolves the remaining gaps. Every addition beyond the thesis is marked in the page where it appears and listed below, so the thesis can be updated or the addition dropped.

## Glossary

| Thesis (Indonesian) | Code and API | Meaning |
| --- | --- | --- |
| Pengguna | `profiles`, `Profile` | Account holder. The same person can host one session and join another. |
| Penyelenggara (host) | `host` | User who created a session. Counts as a participant ([participation.md § Capacity](backend/api/participation.md#capacity)). |
| Peserta | `participant` | User who joined, requested or was invited to someone else's session. |
| Sesi | `sessions`, `Session` | Hosted activity with time, place, fee and participant limits. |
| Keikutsertaan | `participations`, `Participation` | A user's membership of one session, including attendance. |
| Undangan | `invitations`, `Invitation` | Invitation after a reschedule (`reschedule`) or from the host (`friend`). |
| Tenggat konfirmasi | `confirmation_deadline` | Moment the participant count becomes final: minimum check, request expiry, last moment to leave. |
| Tempat yang dicadangkan | `reserved_slots` | Spots held for people outside the app. |
| Pembatalan otomatis | `auto_cancel` | Cancel automatically when the minimum isn't met at the deadline. |
| Penjadwalan ulang | reschedule | Creates a new session linked through `rescheduled_from_id` and invites the old participants. |
| RuangObrolan / AnggotaObrolan | `chat_rooms` / `chat_members` | Session chat, direct message or group chat, and its members. |
| Pesan / LampiranPesan | `messages` / `message_attachments` | Message and its photos or videos (at most 10). |
| Pertemanan | `friendships` | Mutual friendship or pending friend request. |
| Area | `areas` | Kelurahan with its kecamatan (`district`, `district_code`), city and centre point. |
| Kecamatan | `districts`, `District` | Kecamatan with its city, city type, English city label and centre point. The Home area and the Area filter work at this level. |

## Additions beyond thesis §3.3.4

| Addition | Where | Reason |
| --- | --- | --- |
| `GET /health` | [conventions.md](backend/api/conventions.md#health-check) | Liveness probe for hosting. |
| `security definer` function `private.is_chat_member` for the `messages` policy | [database.md](backend/database.md#row-level-security) | The documented subquery policy returned no rows: `chat_members` has RLS with no policy. |

## Differences from the sample backend in PRs #4–#9

The Flutter work in the open stacked pull requests runs on an in-memory sample backend (`app/lib/core/api/sample_*.dart`). It follows the thesis names, so most of it maps directly. Where this contract differs:

| Sample backend | This contract | Why |
| --- | --- | --- |
| Paths without prefix (`/sessions`) | `/v1/sessions` | Versioned base path. |
| Lists as bare arrays or `{total, sessions}` | `{items, next_cursor}` or `{items, total}` | One list envelope ([conventions](backend/api/conventions.md#collections-and-pagination)). |
| Presentation strings (`title`, `subtitle`, `archived_note`, `next_session_label`, `replace_note`, `attended_text`, `context`) | Data only; the app formats copy | Copy and localisation belong to the app. |
| `friends_going` as first names | `friends_going` as `ProfileSummary[]` plus `friends_going_count` | Avatars and profile links need ids. |
| `GET /chats/for-session/{id}` | `Session.chat_room_id` | One less round trip, no extra route. |
| `PATCH /chats/{id}/messages/{id}` (restore after unsend) | Not supported; the app delays `DELETE` until its undo snackbar closes | Unsend is final on the server, which keeps Realtime and push consistent. |
| `POST /me/password` | Supabase Auth (`auth.updateUser`) | Passwords never pass through the API. |
| `GET /places`, `GET /areas` | `GET /places/autocomplete`, `/places/{place_id}`, `/places/reverse-geocode`, `/areas/nearby`, `/areas/districts` | One endpoint per Google call of the location picker ([reference-data.md](backend/api/reference-data.md)). |
| Timestamps with `+07:00` | UTC (`Z`) | [Time](backend/api/conventions.md#time). |
| Split share computed in the app | `Session.fee_per_person` computed by the API | One implementation of the pricing rule, shared with the fee filter. |

## Open items

Product questions still open. The page that depends on each one links here.

| Topic | Open question | Current behaviour |
| --- | --- | --- |
| Drafts | How long drafts are kept. | Kept until published or deleted ([sessions.md § DELETE /sessions/{id}](backend/api/sessions.md#delete-sessionsid)). |
| Others activity | Whether changing a session's activity (`custom_category`) should create a new session. | Saved in place, like the name ([sessions.md § Published sessions](backend/api/sessions.md#published-sessions)). |
| Map view | Whether Discover needs a map, or the list is enough. | List only ([app-structure.md § Discover](frontend/app-structure.md#discover)). |
| Parties | An age limit or content rules for Entertainment's parties, or drop them from the category. | No rule ([reference-data.md § Category rules](backend/api/reference-data.md#category-rules)). |
| From hosts you've joined | A hide or mute option for a host in that Home section. | None ([sessions.md § GET /home](backend/api/sessions.md#get-home)). |
| Chat media | How long photos and videos are kept, compression settings, and the maximum file size. The 1 GB free-plan storage fills quickly in real use. | Kept with their message; 50 MB per file ([storage.md](backend/storage.md#retention-and-cleanup)). |
| Who can message me | Which options exist besides Everyone, and whether they also limit message requests. | `everyone`, `friends`, `nobody` ([chats.md § Message requests](backend/api/chats.md#message-requests)). |
| Push defaults | Which push toggles are on by default, and which types push at all. | All on except Recommendations ([me.md § Notification settings](backend/api/me.md#notification-settings), [notifications.md § Types](backend/notifications.md#types)). |
| Recommendations | The radius around the home district, to be set from the questionnaire's answers (5–10 km), and the daily limit. | 10 km, at most 2 a day ([notifications.md § Recommendations](backend/notifications.md#recommendations)). |
| Friend requests | A limit on pending requests, and whether someone who was declined can send another right away. | No limit; a declined request leaves no row, so a new one can be sent ([social.md § DELETE /friends/{id}](backend/api/social.md#delete-friendsid)). |
| Area names | Google's and Kemendagri's spellings of kelurahan, checked on a sample of real venues before relying on name matching. | Name matching with normalisation ([reference-data.md § GET /places/{place_id}](backend/api/reference-data.md#get-placesplace_id)). |
| Same-day hosting | The default deadline of 1 hour before the start rests on one host's experience that many sports sessions are created on the same day. If the thesis cites it, it needs interview or observation data. | Deadline defaults to 1 hour before the start ([sessions.md § POST /sessions](backend/api/sessions.md#post-sessions)). |
