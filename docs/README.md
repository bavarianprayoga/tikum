# Tikum engineering documentation

Contract and design documentation for the Tikum API and its integration with the Android app. Product requirements and UX rules live in Notion and the thesis proposal (links in the [root README](../README.md#documentation)). These pages turn them into an implementable contract.

**Status:** API contract `v1`, draft. Nothing in `docs/backend/api` is implemented yet. The contract changes through pull requests that update these pages together with the code (see [CONTRIBUTING.md](../CONTRIBUTING.md)).

## Map

| Page | Contents |
| --- | --- |
| [backend/architecture.md](backend/architecture.md) | Layers, domain model, NestJS modules, request lifecycle, persistence, auth, side effects, configuration, testing, decision record |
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
| [backend/notifications.md](backend/notifications.md) | Notification types, recipients, push (FCM) and email delivery |
| [frontend/architecture.md](frontend/architecture.md) | App-side integration: auth, API client, realtime, uploads, push, deep links, formatting |

## Sources and precedence

1. **Thesis proposal §3.3** (data design in §3.3.4, use cases in Tabel 3.6–3.14, functions in Tabel 3.3) defines tables, columns, status values and the API operations in Tabel 3.36. Names in code and JSON follow it.
2. **Notion design decisions** define product rules the thesis doesn't spell out (edit classification details, reserved spots, reminders, invite links, …).
3. **This folder** resolves the remaining gaps. Every addition beyond the thesis is marked in the page where it appears and listed below, so the thesis can be updated or the addition dropped.

## Glossary

| Thesis (Indonesian) | Code and API | Meaning |
| --- | --- | --- |
| Pengguna | `profiles`, `Profile` | Account holder. The same person can host one session and join another. |
| Penyelenggara (host) | `host` | User who created a session. Counts as a participant (design decision 5.4). |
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
| `POST /me` (profile creation) | [me.md](backend/api/me.md#post-me) | Sign-up happens in Supabase Auth; the profile row still has to be written by the API. |
| `DELETE /me`, `DELETE /me/device-token/{token}` | [me.md](backend/api/me.md) | Delete account (Figma), stop pushes to a device on sign-out. |
| `GET /categories`, `GET /areas/*`, `GET /places/*` | [reference-data.md](backend/api/reference-data.md) | Pickers and the location flow (Tabel 3.4 names the Google APIs but 3.36 lists no operation). |
| `DELETE /sessions/{id}` | [sessions.md](backend/api/sessions.md#delete-sessionsid) | Deleting drafts (design decision 5.8). |
| `GET /sessions/{id}/participants` | [participation.md](backend/api/participation.md#get-sessionsidparticipants) | UC-05 step 1 needs the list of requests. |
| `GET /chats/{id}`, `POST /chats/{id}/members` | [chats.md](backend/api/chats.md) | Opening a chat from a notification; adding people to a group (decision 2.2). |
| `GET /users`, `GET /users/suggestions` | [social.md](backend/api/social.md) | Add friends search and "People from your sessions" (decision 17). |
| `GET /blocks` | [social.md](backend/api/social.md#get-blocks) | Blocked users list in Settings. |
| `POST /notifications/read` | [notifications.md](backend/api/notifications.md#post-notificationsread) | Mark a whole tab read. |
| `GET /health` | [conventions.md](backend/api/conventions.md#health-check) | Liveness probe for hosting. |
| OpenCage reverse geocoding, `REVERSE_GEOCODER` (temporary) | [reference-data.md](backend/api/reference-data.md#get-placesreverse-geocode) | Tabel 3.4 names the Google Geocoding API, which needs a billing account the team doesn't have yet. OpenCage stands in for `GET /places/reverse-geocode` until then; the switch back to Google is a configuration change. |
| Columns `sessions.place_id`, `sessions.updated_at`, `areas.code`, `message_attachments.thumbnail_path/duration_seconds/width/height`, `notifications.actor_id`, `reports.details`, `reports.hide_session` | [database.md](backend/database.md#proposed-additions) | See the reasons there. |
| Table `districts` (`city_type`, `city_label`), `areas.district_code`, `profiles.home_district_code` (replaces `home_area_id`) | [database.md](backend/database.md#districts) | The Home area is a kecamatan (design decision 11, location resolver §8) and the Area filter matches per kecamatan. |
| `profiles.deleted_at` | [database.md](backend/database.md#profiles) | Account deletion: anonymised `deleted-…` usernames and `ProfileGuard` rejecting remaining tokens. |
| `chat_rooms.created_by`; group-name checks | [database.md](backend/database.md#chat_rooms) | Who started a room drives `is_incoming_request` and the Requests filter; every group has a 1–50 character name. |
| `messages.kind`, `event`, `subject_id` (system messages) | [chats.md](backend/api/chats.md#system-messages) | The app's centred event lines ("Bima joined the session"). |
| `security definer` function `private.is_chat_member` for the `messages` policy | [database.md](backend/database.md#row-level-security) | The documented subquery policy returned no rows: `chat_members` has RLS with no policy. |
| Job `session-end` (status `finished`) | [jobs.md](backend/jobs.md#session-end) | Tabel 3.37 has no job that ends a session. |
| Jobs `notification-delivery`, `chat-message-push`, `storage-orphans` | [jobs.md](backend/jobs.md#queues) | Push and email outside the request, and cleanup of uploads that were never used. Tabel 3.37 lists scheduled jobs only. |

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
| `GET /places`, `GET /areas` | `GET /places/autocomplete`, `/places/{place_id}`, `/places/reverse-geocode`, `/areas/nearby`, `/areas/districts` | Matches the Google calls in the location resolver page. |
| Timestamps with `+07:00` | UTC (`Z`) | [Time](backend/api/conventions.md#time). |
| Split share computed in the app | `Session.fee_per_person` computed by the API | One implementation of the pricing rule, shared with the fee filter. |
