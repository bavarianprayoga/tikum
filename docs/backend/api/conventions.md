# API conventions

Rules that apply to every endpoint. Endpoint pages only document what differs.

## Base URL and versioning

```text
{API_URL}/v1
```

| Environment | Base URL |
| --- | --- |
| Local, from the host | `http://localhost:3000/v1` |
| Local, from the Android emulator | `http://10.0.2.2:3000/v1` |
| Hosted | `https://<Tailscale Funnel host>:10000/v1`: the compose container on the project server ([README § API image](../../../README.md#api-image-deployment)) |

The prefix is set once with `app.setGlobalPrefix('v1')` ([NestJS: global prefix](https://docs.nestjs.com/faq/global-prefix)). Within `v1`, changes are additive only: new endpoints, new optional request fields, new response fields. Clients ignore unknown response fields. Removing or renaming a field, changing its type or meaning, or tightening validation requires `v2`. Two exceptions were made before the launch. On 26 December 2026, response bodies, response fields and query parameters that no released version of the app used were removed from `v1`. Later, once no build from before 24 December 2026 was in use, so was what only those used: `is_friend`, `is_blocked` and creating a session without an `id`.

All traffic outside local development uses HTTPS.

## Authentication

Every endpoint except [`GET /health`](#health-check), [`POST /accounts/lookup`](me.md#post-accountslookup) and the [invite and profile link pages](#invite-link-page) requires a Supabase Auth access token:

```http
Authorization: Bearer <access_token>
```

- The app obtains the token from `supabase_flutter` (`supabase.auth.currentSession?.accessToken`). The API never issues or refreshes tokens.
- The API verifies the signature against the project's JWKS (`{SUPABASE_URL}/auth/v1/.well-known/jwks.json`), and checks `iss` = `{SUPABASE_URL}/auth/v1`, `aud` = `authenticated` and `exp`. Details: [architecture.md § Authentication](../architecture.md#authentication).
- The caller's user id is the token's `sub` claim. User ids in request bodies never identify the caller.
- Missing, malformed, expired or wrongly signed tokens return `401 UNAUTHENTICATED`. The app refreshes the session once and retries; a second `401` signs the user out.
- A valid token whose user has no `profiles` row yet (sign-up finished, onboarding not) gets `404 PROFILE_NOT_FOUND` from `GET /me` and `403 PROFILE_REQUIRED` from every endpoint except `POST /me`, `GET /categories` and `GET /areas/districts` (onboarding lists the categories and the districts before the profile exists).
- A valid token whose profile has `deleted_at` set gets `401 UNAUTHENTICATED` from every endpoint, `POST /me` and `GET /me` included ([architecture.md § Authentication](../architecture.md#authentication)).
- CORS allows any origin, for the app's web build. The token travels in a header, never a cookie, so another site can't call the API as the user.

Spec: [RFC 6750](https://www.rfc-editor.org/rfc/rfc6750) (bearer tokens), [Supabase: JWTs](https://supabase.com/docs/guides/auth/jwts), [Supabase: JWT signing keys](https://supabase.com/docs/guides/auth/signing-keys).

## Requests

- Bodies are JSON (`Content-Type: application/json`, UTF-8). File content never goes through the API ([uploads.md](uploads.md)).
- Path ids are UUIDs, except `categories.id` and `areas.id` (integers) and Google `place_id` (string). A malformed id returns `400 VALIDATION_FAILED`; a well-formed id that doesn't exist or isn't visible to the caller returns `404 NOT_FOUND`.
- Query parameters that accept several values repeat the key: `?category_id=1&category_id=3`.
- Booleans in query strings are `true` or `false`.
- Strings are trimmed before validation. A string that is empty after trimming, or contains a null character (U+0000), which Postgres can't store, fails validation (`400 VALIDATION_FAILED`). So does the name of a profile, a group or a session without a visible character, such as one of only zero-width spaces. To keep a value, omit the field. To clear a nullable field, send `null`.
- Unknown body fields are rejected with `400 VALIDATION_FAILED` (strict schemas). This catches typos like `max_participant`.
- `PATCH` bodies are partial: omitted fields stay unchanged, `null` clears a nullable field.

## Responses

- JSON object keys are `snake_case` and equal to the thesis §3.3.4 column names. Status and enum values are lowercase `snake_case` strings, exactly as listed in the thesis (`split_total`, `friend_only`, …).
- Related rows are embedded as objects (`host`, `category`, `area`) instead of being returned as bare foreign keys. Requests reference them by id (`category_id`, `area_id`).
- Fields that are not stored but derived (`joined_count`, `distance_km`, `is_host`, …) are marked *computed* in [objects.md](objects.md).
- Nullable fields are always present, as `null` when empty. Keys are never omitted to mean "empty".
- Storage paths are returned with a ready URL next to them (`photo_path` and `photo_url`). See [storage.md](../storage.md#reading-files).

| Status | Used for |
| --- | --- |
| `200 OK` | Reads, updates, and idempotent repeats of a create that already happened |
| `201 Created` | A new resource was created; the body is the resource |
| `204 No Content` | Success without a body (deletes, read markers, reports, invitations sent, a decided join request, attendance) |
| `400` / `401` / `403` / `404` / `409` | See [Errors](#errors) |
| `502 Bad Gateway` | An upstream API (Google Places, Geocoding, the Supabase Auth key set) failed |
| `500 Internal Server Error` | Bug; logged with a request id |

### Request id

Every response, errors included, carries an `X-Request-Id` header: a UUID the API generates for the request. The API logs one line per request with that id ([README § API image](../../../README.md#api-image-deployment)), so a reported request id leads to its log line, and for a `500` to the error and its stack. A request id sent by the client is ignored.

## Identifiers

- `uuid` v4 strings for every table except `categories` and `areas`, which use integer ids.
- Requests may send UUIDs (path, query and body) in any letter case. The API lowercases them before use, and responses always return them lowercase.
- `POST /chats/{id}/messages` takes a client-generated message id, and `POST /sessions` a client-generated session id (see [Idempotency](#idempotency-and-retries)). No other endpoint accepts client ids.

## Time

- Every timestamp is an RFC 3339 instant in UTC with millisecond precision: `2026-11-15T12:00:00.000Z`. Requests may use any offset (`2026-11-15T19:00:00+07:00`); the API normalises to UTC.
- **Service time zone: `Asia/Jakarta` (WIB, UTC+7, no daylight saving).** Every area Tikum covers is in it. Two rules follow:
  1. **Display:** the app formats session times in `Asia/Jakarta`, not in the device's zone. A session at 19:00 WIB reads 19:00 for every viewer, including one whose phone is set to another zone. (If Tikum ever covers another zone, add `areas.time_zone` and return it with each session.)
  2. **Date-only inputs** (`date=2026-11-15`, "today", the Sessions tab split between past and upcoming) are calendar dates in `Asia/Jakarta`. `date=2026-11-15` means `[2026-11-14T17:00:00Z, 2026-11-15T17:00:00Z)`. Interpreting it in UTC would put every session between 00:00 and 07:00 WIB on the wrong day.
- Time-of-day inputs (`time_from=18:00`) are `HH:mm` in `Asia/Jakarta`.
- Durations are integer seconds (`duration_seconds`).

Spec: [RFC 3339](https://www.rfc-editor.org/rfc/rfc3339), [IANA time zone database](https://www.iana.org/time-zones).

## Money and numbers

- Money is an integer number of rupiah (`fee_amount: 500000`). No decimals, no currency field. Formatting (`Rp500k`) is the app's job.
- Integers in requests are 32-bit: the columns that store them (`categories.id`, `areas.id`, `fee_amount`, attachment `width` and `height`) are `integer`. A value above 2,147,483,647 is a `too_big` issue (`400 VALIDATION_FAILED`).
- Tikum handles no payment. It shows the fee, and the host collects it outside the app, which keeps payment providers, refunds and payouts out of v1. A host who asks for more than the listed fee can be reported (`asked_for_more_than_listed_fee`, [social.md § POST /reports](social.md#post-reports)).
- Per-person shares of a `split_total` fee are rounded up to the next rupiah, so the shares never add up to less than the total.
- Distances are kilometres as a number with one decimal place (`distance_km: 3.2`), straight-line (PostGIS geography distance).
- Coordinates are WGS 84 decimal degrees: `{ "lat": -6.2722, "lng": 106.7183 }`.

## Collections and pagination

Every endpoint that returns a list returns an object with `items`, so pagination and summary fields can be added without breaking clients.

**Cursor pagination** for feeds that grow at the top (chats, messages, notifications, friends, search results without totals):

```http
GET /v1/notifications?limit=20&cursor=eyJzIjoiMjAyNi0xMS0xNFQxMjowMDowMFoiLCJpIjoiLi4uIn0
```

```json
{ "items": [], "next_cursor": "eyJ..." }
```

- `limit`: default 20, maximum 50.
- `cursor` is opaque. Clients pass back `next_cursor` unchanged. `next_cursor: null` means the end.
- Cursors encode the sort key and the id (keyset pagination), so inserts don't shift pages. They're only valid with the same filter parameters.

**Offset pagination** only for session search, where the UI shows a result count:

```json
{ "items": [], "total": 42 }
```

- `offset`: default 0. `limit`: default 20, maximum 50.

Short bounded lists (categories, notification settings) return `{ "items": [...] }` without pagination fields.

## Errors

Error bodies extend the default NestJS exception body with a stable machine-readable `code`:

```json
{
  "statusCode": 409,
  "error": "Conflict",
  "code": "SESSION_FULL",
  "message": "This session has no free spots."
}
```

- The app branches on `code`, never on `message`. `message` is English, for logs and developer tools; user-facing copy comes from the app's strings, keyed by `code`.
- Some codes add fields, listed per code below.
- Validation errors list every failing field:

```json
{
  "statusCode": 400,
  "error": "Bad Request",
  "code": "VALIDATION_FAILED",
  "message": "Request validation failed",
  "issues": [
    { "path": ["min_participants"], "code": "too_big", "message": "min_participants must not exceed max_participants" },
    { "path": ["confirmation_deadline"], "code": "custom", "message": "confirmation_deadline must be at least 1 hour before start_time" }
  ]
}
```

`issues[].path` and `issues[].code` come from the zod issue ([zod: error handling](https://zod.dev/error-customization)). Cross-field rules use `code: "custom"` and the path of the field the user has to change.

### Error codes

| HTTP | `code` | Meaning |
| --- | --- | --- |
| 400 | `VALIDATION_FAILED` | Body, query or path failed validation. Adds `issues`. |
| 400 | `BAD_REQUEST` | The body isn't valid JSON. A client bug, so the app has no copy for it. |
| 400 | `LOCATION_REQUIRED` | A distance filter or sort was requested, but there's neither `lat`/`lng` nor a home district. |
| 400 | `AREA_NOT_NEAR_PIN` | `area_id` isn't one of the 6 areas nearest to the session's pin ([sessions.md § Validation](sessions.md#validation-for-status-open-uc-04-alternate-flow-2a)). Checked after the other rules, so `VALIDATION_FAILED` wins when both apply. |
| 400 | `INVALID_FILE_PATH` | A storage path is outside the caller's allowed prefix, or the object doesn't exist. |
| 401 | `UNAUTHENTICATED` | Token missing, malformed, expired or not signed by the project. |
| 403 | `ACCOUNT_SUSPENDED` | The account is suspended until `suspended_until`, which the body adds (timestamp). Every route except `@Public()` ones, `POST /me` and `GET /me` included ([social.md § Reviewing reports](social.md#reviewing-reports)). |
| 403 | `PROFILE_REQUIRED` | Token is valid but onboarding (`POST /me`) hasn't happened. Not returned by `POST /me`, `GET /me`, `GET /categories` and `GET /areas/districts`. |
| 403 | `NOT_HOST` | Only the session's host may do this, pinning in its chat included. |
| 403 | `NOT_FRIEND_OF_HOST` | `friend_only` session and the caller isn't the host's friend. |
| 403 | `NOT_FRIENDS` | The target users must be the caller's friends (group chat members, friend invitations). |
| 403 | `MESSAGE_NOT_ALLOWED` | Recipient's `message_permission` or a block prevents messaging. |
| 403 | `FRIENDS_HIDDEN` | The user's `friends_visibility` hides their friends list from the caller ([social.md § GET /users/{id}/friends](social.md#get-usersidfriends)). |
| 403 | `MESSAGE_REQUEST_DECLINED` | The recipient declined this message request. |
| 404 | `NOT_FOUND` | Doesn't exist, or the caller may not see it (other people's drafts, blocked users). |
| 404 | `PROFILE_NOT_FOUND` | `GET /me` before onboarding. |
| 409 | `PROFILE_EXISTS` | `POST /me` when the profile already exists. |
| 409 | `USERNAME_TAKEN` | Username already in use (case-insensitive). On `POST /me`, adds `suggestion: string \| null`, a free username to offer ([me.md § POST /me](me.md#post-me)). |
| 409 | `SESSION_NOT_JOINABLE` | Session is a draft, cancelled, rescheduled, finished or already started. Leaving answers it too. |
| 409 | `SESSION_FULL` | No free spots: `joined_count + reserved_slots >= max_participants`. |
| 409 | `DEADLINE_PASSED` | The confirmation deadline has passed (join, approve, invite). |
| 409 | `REQUEST_REJECTED` | The host rejected the caller's earlier request for this session. |
| 409 | `REQUEST_NOT_PENDING` | The join, friend or message request is no longer pending. |
| 409 | `HOST_CANNOT_LEAVE` | Hosts cancel their session instead of leaving it. |
| 409 | `SESSION_NOT_EDITABLE` | Edit after start, or on a cancelled, rescheduled or finished session. |
| 409 | `IMPORTANT_CHANGE` | The edit contains changes that need a new session (UC-06 S-3). Adds `important_fields: string[]`. Nothing was saved. |
| 409 | `NOT_A_DRAFT` | Only drafts can be deleted. |
| 409 | `SESSION_NOT_CANCELLABLE` | Cancel after start, or on a session that isn't `open` or `confirmed`. |
| 409 | `SESSION_NOT_RESCHEDULABLE` | Reschedule after start, on a session that isn't `open` or `confirmed`, or that was already rescheduled. |
| 409 | `INVITATION_EXPIRED` | Invitation no longer valid: session full, deadline passed, or session not joinable. |
| 409 | `INVALID_TRANSITION` | Status change not allowed from the current status (e.g. accepting an accepted invitation with a different outcome). |
| 409 | `ATTENDANCE_WINDOW_CLOSED` | Attendance can be recorded from start time until 48 hours after end time. |
| 409 | `EDIT_WINDOW_CLOSED` | A message can be edited for 15 minutes after it was sent ([chats.md § Edits](chats.md#edits)). |
| 409 | `CHAT_ARCHIVED` | Archived chats are read-only. |
| 409 | `PIN_LIMIT` | At most 3 chats can be pinned, counting the pinned rooms in the caller's Messages ([chats.md § Pin and archive chats](chats.md#pin-and-archive-chats)). |
| 409 | `MESSAGE_ID_CONFLICT` | A client message id was reused for a different message. |
| 409 | `SESSION_ID_CONFLICT` | A client session id was reused for a different session, or its session was edited since ([sessions.md § Repeating a create](sessions.md#repeating-a-create)). |
| 409 | `ALREADY_FRIENDS` | Friend request to an existing friend. |
| 429 | `TOO_MANY_REQUESTS` | The caller went over a rate-limited endpoint's limit: per client address on [`POST /accounts/lookup`](me.md#post-accountslookup), per user on the three Places endpoints ([reference-data.md § Google usage and cost](reference-data.md#google-usage-and-cost)). |
| 502 | `UPSTREAM_UNAVAILABLE` | Google Places or Geocoding failed or timed out, Supabase Storage timed out or couldn't be reached ([storage.md § Failures](../storage.md#failures)), or, on any route that needs a token, the Supabase Auth key set couldn't be fetched to verify it ([architecture.md § Authentication](../architecture.md#authentication)). |
| 500 | `INTERNAL_ERROR` | Unexpected error. |

`403` vs `404`: when revealing that a resource exists would leak something (another host's draft, a user who blocked the caller), the API answers `404 NOT_FOUND`. `403` is only used when the caller can already see the resource.

## Idempotency and retries

Mobile networks drop responses, so the app retries. The rules below make retries safe without an `Idempotency-Key` header:

- **State transitions are idempotent.** Repeating `POST /sessions/{id}/join` while already `joined` or `pending` returns `200` with the current state and sends no second notification. The same holds for `leave`, accepting an accepted invitation, re-sending a pending friend request, blocking a blocked user, and unblocking.
- **Messages carry a client-generated id.** `POST /chats/{id}/messages` with an `id` that already exists for the same sender and room returns `200` with the stored message. No duplicate row, no duplicate push.
- **Side effects run once per state change.** Notifications and push are created in the same transaction as the change that causes them ([architecture.md § Side effects](../architecture.md#side-effects-notifications-push-and-jobs)), so a retried request that changes nothing produces nothing.
- **Sessions carry a client-generated id.** `POST /sessions` with an `id` that already exists for the same host and body returns `200` with the stored session: no second session, chat, jobs or notifications ([sessions.md § Repeating a create](sessions.md#repeating-a-create)). The app keeps one `id` per Create form, so tapping Create again after a lost response finds the session instead of publishing a second one.

## Concurrency

Operations that check a limit and then write lock the row that holds the limit (`SELECT … FOR UPDATE`) inside one transaction. Two simultaneous joins for the last spot can't both succeed (thesis §3.3.4c). Locks are taken in the order session → participations → chat room, which rules out deadlocks between endpoints. The exception is [`DELETE /me`](me.md#delete-me), which locks the caller's profile first: it can deadlock with a request in the same milliseconds that locks one of the same sessions or chats and refers to that profile. Postgres then cancels one of the two, which answers `500` and changes nothing.

## Health check

```http
GET /v1/health
```

No authentication. `200 {"status":"ok"}` when the process is up and a `select 1` against the database succeeds within 1 s, otherwise `503 {"status":"unavailable"}`. The API image's Docker `HEALTHCHECK` calls it, and the deploy waits for it with `docker compose up --wait` ([README § API image](../../../README.md#api-image-deployment)).

## Invite link page

```http
GET /s/{id}
GET /s/category/{file}
GET /u/{id}
```

Outside `/v1`, so invite links stay short (`https://<API host>/s/<session id>`), and no authentication. `id` must be a UUID (`400 VALIDATION_FAILED` otherwise). `200 text/html` with an "Open in Tikum" button that opens the session in the app (`intent://app/s/{id}#Intent;scheme=tikum;package=com.tikum.tikum;end`); Chrome opens the Play Store listing when the app isn't installed ([frontend/architecture.md § Invite links and deep links](../../frontend/architecture.md#invite-links-and-deep-links)).

**Link preview.** For a session that isn't a draft or `friend_only`, the page shows its name, start and venue ("Sat 12 Dec, 12:00 · hachi grill", in Asia/Jakarta) and its cover. Open Graph tags (`og:title`, `og:description`, `og:image`, `og:url`) give the same to chat apps such as WhatsApp, which draw a preview card from them. This is what the app's share text already says, so the public page reveals nothing more. The image is the cover's public Storage URL. Without a cover it's the category photo at `GET /s/category/{slug}.jpg`, which the API serves from `api/assets/categories` (1200 px wide, under 300 KB, the size WhatsApp loads), cached for a day. Absolute URLs use the address the request came to (`X-Forwarded-Proto` and `X-Forwarded-Host` from Tailscale Funnel). An unknown id, a draft or a `friend_only` session gets the page without a preview: the app doesn't share `friend_only` sessions ([frontend/architecture.md § Calendar and share](../../frontend/architecture.md#calendar-and-share)), and a page without sign-in can't tell who is asking. So does a session Tikum removed (`cancel_reason` `removed`, [social.md § Reviewing reports](social.md#reviewing-reports)) and any session whose host deleted their account or was banned (the host's `deleted_at` is set, [me.md § DELETE /me](me.md#delete-me)), past ones included: their name and cover stay in the table, but a public page shouldn't show them. A session its host cancelled keeps its preview. For the same reason blocks don't apply to the preview: a user the host blocked who has a link to a session that isn't `friend_only` still sees its name, start and venue.

**Profile link page.** `GET /u/{id}` is where Share profile's link (`https://<API host>/u/<user id>`) lands: the same page and button, for `intent://app/u/{id}`. It has no preview and never looks the user up, so without sign-in it reveals neither who the person is nor whether they exist. In the app, `GET /users/{id}` applies blocks as usual ([social.md § GET /users/{id}](social.md#get-usersid)).

## OpenAPI

The OpenAPI 3.0 document is generated by [`@nestjs/swagger`](https://docs.nestjs.com/openapi/introduction#standard-schema-zod-valibot) from the zod schemas passed to the parameter decorators, and served outside production: Swagger UI at `/v1/docs`, the JSON document at `/v1/docs-json`. It declares one HTTP bearer scheme (`bearer`) as the global security requirement; `GET /health` and `POST /accounts/lookup` are listed under it too, although they take no token. It covers request bodies, query and path parameters, and success response bodies; error bodies follow [Errors](#errors). These Markdown pages remain the reviewed contract. The generated document has to agree with them, and a mismatch is a bug in one of the two.
