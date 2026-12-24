# Sessions

Finding, creating and managing sessions. Thesis: UC-01 (Mencari sesi), UC-04 (Membuat sesi), UC-06 (Mengelola sesi), UC-07 (Menjadwalkan ulang sesi). Response object: [Session](objects.md#session).

**Implementation status.** `GET /sessions`, `GET /sessions/{id}`, `POST /sessions`, `PATCH /sessions/{id}`, `DELETE /sessions/{id}`, `POST /sessions/{id}/cancel` and `POST /sessions/{id}/reschedule` are implemented in `api/src/sessions/` with their jobs and notifications ([jobs.md](../jobs.md), [notifications.md](../notifications.md)), and `GET /home` in `api/src/home/` ([architecture.md § Module layout](../architecture.md#module-layout)). Notifications are created in the same transaction as the change, and the pushed types are sent by FCM ([notifications.md § How a notification is created](../notifications.md#how-a-notification-is-created), [§ Push (FCM)](../notifications.md#push-fcm)).

## Visibility

A session is visible to the caller unless:

- it's a `draft` and the caller isn't the host,
- the host blocked the caller or the caller blocked the host, and the caller has no `joined` participation in it.

A block leaves a `joined` participant in the session ([social.md § POST /blocks](social.md#post-blocks)), so the session stays visible to them: they can still open it, follow its status and [leave](participation.md#post-sessionsidleave) it. Once their participation is no longer `joined`, the block hides it again; the leave's own response still returns it. Joining, join requests and invitations stay refused across a block.

Hidden sessions answer `404 NOT_FOUND` everywhere, including the host-only endpoints: for a hidden session they answer `404 NOT_FOUND`, for a visible session of another host `403 NOT_HOST` ([conventions.md § Errors](conventions.md#errors), 403 vs 404). The lists (Home, search, [`GET /me/sessions`](me.md#get-mesessions), [`GET /users/{id}/sessions`](social.md#get-usersidsessions)) apply more filters, described per endpoint. Home's sections and search leave out every session whose host and the caller blocked each other, joined or not; `happening_now` and `GET /me/sessions` list the caller's own sessions, so they keep a joined one.

## `GET /home`

Home tab (Fungsi 2, [app-structure.md § Home](../../frontend/app-structure.md#home)).

| Param | Notes |
| --- | --- |
| `lat`, `lng` | Optional current location, for distances and "nearby", sent together. Without it the centre of the caller's home district is used. |

```json
{
  "happening_now": null,
  "sections": [
    { "key": "recommended", "items": [] },
    { "key": "popular_nearby", "items": [] },
    { "key": "friends", "items": [] },
    { "key": "hosts_joined", "items": [] }
  ]
}
```

| Part | Contents |
| --- | --- |
| `happening_now` | A session the caller hosts or joined that is `confirmed` with `start_time ≤ now < end_time`; the earliest-starting one if several, then by `id`. Otherwise `null`. |
| `recommended` | Feed candidates (below) in the caller's interest categories, by `start_time`, up to 10. Sent when the caller has interests. |
| `popular_nearby` | Feed candidates within 10 km of the origin, by `joined_count` descending then `start_time`, up to 10. Without any origin, every feed candidate, in the same order. The first section when the caller has no interests; otherwise it follows `recommended` and leaves out its items. |
| `friends` | Feed candidates that a friend hosts or joined, by `start_time`, up to 10. |
| `hosts_joined` | Feed candidates hosted by people whose finished sessions the caller joined (participation `joined`), not among the items of `friends`, by `start_time`, up to 10. |

**Feed candidates:** status `open` or `confirmed`, `start_time > now`, not hosted by the caller, caller's participation not `joined`/`pending`, visible to the caller, not hidden by the caller's reports, and for `friend_only` sessions the caller is the host's friend. Sessions can appear in more than one section, except that `popular_nearby` leaves out the items of `recommended`, and `hosts_joined` those of `friends`.

Every order ends with `id`, so ties are stable. "Hidden by the caller's reports" means a report by the caller on the session with `hide_session = true`, whatever the report's `status`: no report is reviewed in v1. "A friend joined" includes a friend hosting, since the host's participation is `joined`. Items are full [Session](objects.md#session) objects, the read model of `GET /sessions/{id}`, and each part is one query (five per call, six when the caller has interests).

Section titles and subtitles ("Sessions near Pondok Aren") are app copy. Empty sections are returned with `items: []`, and the app hides them.

## `GET /sessions`

Search and filter (UC-01: "kategori, kata kunci, tanggal, rentang waktu, jarak, area, rentang biaya, dan ketersediaan tempat"; [app-structure.md § Discover](../../frontend/app-structure.md#discover)).

| Param | Type | Rule |
| --- | --- | --- |
| `q` | string, 1–100 after trimming | Case-insensitive substring match on `name`, `custom_category`, `place_name`, the category name, and the area's kelurahan (`areas.name`) and kecamatan (`areas.district`). `%`, `_` and `\` match themselves. |
| `category_id` | integer, repeatable | Any of (`?category_id=1&category_id=3`; one value works too). |
| `date` | `YYYY-MM-DD` | Sessions starting on that `Asia/Jakarta` calendar date. |
| `time_from`, `time_to` | `HH:mm` | Default `00:00` and `23:59`, in `Asia/Jakarta`. Sessions whose local start time is ≥ `time_from` and that end on their local start date with a local end time ≤ `time_to`, both bounds inclusive. `time_to = 23:59` places no end bound, so a session that ends after midnight only matches it. `time_from > time_to` is `400 VALIDATION_FAILED` on `time_to`. |
| `max_distance_km` | number > 0 | Straight-line distance from the origin ≤ value. |
| `district_code` | string, repeatable | Any of (kecamatan codes from [`GET /areas/districts`](reference-data.md#get-areasdistricts)). Combined with distance using AND. |
| `fee_min`, `fee_max` | integer ≥ 0 | The session's `fee_per_person` range `[min, max]` overlaps `[fee_min, fee_max]`: `max ≥ fee_min` and `min ≤ fee_max`, each when given. Free sessions have the range `[0, 0]`. `fee_min > fee_max` is `400 VALIDATION_FAILED` on `fee_max`. |
| `has_slots` | `true` \| `false` | `true`: `available_slots > 0`. `false` doesn't filter. |
| `lat`, `lng` | number | Origin. Without them the centre of the caller's home district is used. |
| `sort` | `start_time` (default) \| `distance` | `distance` (exact, not the rounded `distance_km`) falls back to `start_time` for ties. Both end with `id`. |
| `offset`, `limit` | | [Offset pagination](conventions.md#collections-and-pagination): `offset` default 0, `limit` default 20, maximum 50. |

**Always excluded:** drafts; `cancelled`, `rescheduled` and `finished` sessions; sessions with `start_time ≤ now`; sessions the caller hosts; sessions not visible to the caller; sessions the caller reported with `hide_session`; `friend_only` sessions whose host isn't the caller's friend. "Reported with `hide_session`" applies whatever the report's `status`, as on Home. Sessions the caller joined are included and show `my_participation_status = joined`.

**Responses:** `200 { "items": Session[], "total": integer }`, `total` counting every match. `400 VALIDATION_FAILED` for a malformed or unknown parameter. `400 LOCATION_REQUIRED` when `max_distance_km` or `sort=distance` is given without `lat`/`lng` and the caller has no home district.

Implementation: `ST_DWithin(sessions.location, origin, max_distance_km * 1000)` for the filter and `ST_Distance` for `distance_km`, both on `geography` ([ST_DWithin](https://postgis.net/docs/ST_DWithin.html), [ST_Distance](https://postgis.net/docs/ST_Distance.html)). `q` is an `ILIKE` on the session's `name`, `place_name` and `custom_category`, ORed with `EXISTS` checks on its category name and its area's kelurahan and kecamatan names. It has no trigram index: a bitmap OR needs an index on every arm, which the `EXISTS` arms can't have ([PostgreSQL: Combining Multiple Indexes](https://www.postgresql.org/docs/current/indexes-bitmap-scans.html)), so Postgres filters the rows the other conditions leave ([database.md](../database.md#indexes)). `date` is a range on `start_time` (`[date 00:00, date + 1 00:00)` in `Asia/Jakarta`), and the time window compares `start_time at time zone 'Asia/Jakarta'` and `end_time at time zone 'Asia/Jakarta'` as `date` and `time`.

## `GET /sessions/{id}`

| Param | Notes |
| --- | --- |
| `lat`, `lng` | Optional current location, for `distance_km`, sent together. Without it the centre of the caller's home district is used. *Added*, as on `GET /home` and `GET /sessions`. |

**Responses:** `200` [Session](objects.md#session). `404 NOT_FOUND` when not visible. `400 VALIDATION_FAILED` for a malformed id or only one of `lat`/`lng`.

Anyone who can see a session can open it by its id, `friend_only` sessions included; joining enforces the privacy rule. Lists show a `friend_only` session only to its host and the host's friends: Home, search, a profile's `hosting_soon` and session lists, and a friend's `next_session`.

## `POST /sessions`

Creates a session (`status: "open"`) or saves a draft (`status: "draft"`). UC-04.

```json
{
  "id": "5d0b7a6e-62a9-4b0e-9a0f-0c2b8f1e9d11",
  "status": "open",
  "name": "Badminton Doubles",
  "description": "Friendly doubles, all levels welcome.",
  "category_id": 1,
  "custom_category": null,
  "start_time": "2026-11-15T12:00:00.000Z",
  "end_time": "2026-11-15T14:00:00.000Z",
  "confirmation_deadline": null,
  "place_id": "ChIJ…",
  "place_name": "GOR Bintaro",
  "address": "Jl. Bintaro Utama 3A, Pondok Karya, Pondok Aren, Tangerang Selatan",
  "location": { "lat": -6.2722, "lng": 106.7183 },
  "location_note": "Court 3",
  "area_id": 1520,
  "fee_type": "split_total",
  "fee_amount": 500000,
  "min_participants": 5,
  "max_participants": 10,
  "reserved_slots": 0,
  "privacy": "request",
  "auto_cancel": false,
  "cover_photo_path": "5d0b7a6e-62a9-4b0e-9a0f-0c2b8f1e9d11/9f3c….jpg"
}
```

### Repeating a create

`id` is optional: a UUID v4 the client generates for the session, so a create whose response was lost can be sent again ([conventions.md § Idempotency](conventions.md#idempotency-and-retries)). Without it the API generates one, and every request creates a session. It applies to `open` and `draft`.

| `id` | Response |
| --- | --- |
| Not stored yet | `201`: the session is created with this id. |
| The caller's session, with the fields of this body | `200`: the session as it is now. Nothing is created, scheduled or notified again. |
| Anything else: another body, a session edited since, another host's session | `409 SESSION_ID_CONFLICT`. Nothing changes. The answer is the same in each case, so it doesn't tell whose session it is. |

- The body is compared with the stored session after normalising: trimmed text, times as instants, and omitted fields as their defaults. `cover_photo_path` is compared only when the body sends it.
- What changes without an edit of those fields doesn't count: the status of a published session (`confirmed`, `cancelled`, …), the cover, and the deadline a `confirmation_deadline: null` got. A `draft` body matches a draft only, and an `open` body a published session only.
- The stored session is looked up after the per-field format checks and before the rules below, so a repeat gets its `200` when `start_time` is less than 1 h away by now or Google doesn't answer.
- Of two simultaneous requests with one `id`, one creates the session (`201`) and the other waits for it (`200`).

### Validation for `status: "open"` (UC-04 alternate flow 2a)

| Rule | Field in `issues[].path` |
| --- | --- |
| `name` 1–80, `description` ≤ 2000, `place_name` ≤ 200, `address` ≤ 500, `location_note` ≤ 200 characters | the field |
| `name`, `category_id`, `start_time`, `end_time`, `place_name`, `address`, `location`, `area_id`, `fee_type`, `min_participants`, `max_participants` and `privacy` are required (not `null`) | the field |
| `category_id` exists | `category_id` |
| `custom_category` (1–30 characters) is required when the category is `others` and must be `null` otherwise | `custom_category` |
| `start_time ≥ now + 1 h`: otherwise the default deadline of a session less than 48 h away (`start_time − 1 h`) would already have passed on publishing, closing joins and running the minimum check at once | `start_time` |
| `end_time > start_time` | `end_time` |
| `confirmation_deadline` defaults to `start_time − 24 h` when `start_time ≥ now + 48 h`, which leaves at least a day to join and tells participants a day ahead whether the session goes ahead, else to `start_time − 1 h`. Hosts mostly announce sessions days ahead: in the requirements questionnaire, 19 of 23 hosts announce 3 or more days before and 1 on the same day. If given: `now < confirmation_deadline ≤ start_time − 1 h`. A start less than 1 h away is reported on `start_time` only. | `confirmation_deadline` |
| `fee_type = free` ⇒ `fee_amount = 0`; otherwise `fee_amount ≥ 1000` | `fee_amount` |
| `2 ≤ min_participants ≤ max_participants ≤ 100` | `min_participants` (cross-field), `min_participants` / `max_participants` (range) |
| `0 ≤ reserved_slots ≤ max_participants − 1` (the host takes a spot) | `reserved_slots` |
| `privacy` is `open`, `request` or `friend_only` | `privacy` |
| `fee_amount`, `reserved_slots` and `auto_cancel` default to `0`, `0` and `false` | |
| `area_id` is one of the 6 areas nearest to `location`, or the area matched for `place_id` while `location` is within 10 m of the place | Not an issue: the top-level code `400 AREA_NOT_NEAR_PIN` |

Domain rules report `code: "custom"` ([conventions.md § Errors](conventions.md#errors)). `AREA_NOT_NEAR_PIN` is checked only once every other rule passes: when both apply, the answer is `400 VALIDATION_FAILED`.

**The area rule.** The host picks the area from the `area` and `nearby_areas` of [`GET /places/{place_id}`](reference-data.md#get-placesplace_id) or [`GET /places/reverse-geocode`](reference-data.md#get-placesreverse-geocode). A place's `area` is matched by its city, so it can lie outside the 6 nearest (a kelurahan whose centroid is far from the venue). On save:

| Case | Accepted `area_id` |
| --- | --- |
| Any session | One of the 6 areas nearest `location`, the query of [`GET /areas/nearby`](reference-data.md#get-areasnearby). |
| `place_id` set and `location` within 10 m of Google's location for the place | Also the area matched for the place, from a fresh Place Details call with `X-Goog-FieldMask: addressComponents,location` (the Place Details Essentials SKU, [Place Details (New)](https://developers.google.com/maps/documentation/places/web-service/place-details)) and the city-based matching of [§ Area matching](reference-data.md#get-placesplace_id). |
| A dropped pin (`place_id: null`), or a place's pin dragged further than 10 m | The 6 nearest only. |

Google is called only when `area_id` isn't one of the 6 nearest and `place_id` is set, before the transaction ([architecture.md § Side effects](../architecture.md#side-effects-notifications-push-and-jobs)). A `place_id` Google doesn't know, or a place without a matched area, falls back to the 6 nearest. A failed call answers `502 UPSTREAM_UNAVAILABLE`. 10 m is the distance within which the pin still marks the place: it absorbs coordinates the app rounds (4 decimals are at most about 8 m off), and a pin dragged further marks another spot.

### Validation for `status: "draft"`

Every field except `status` is optional, and every nullable column may be `null`. `fee_amount`, `reserved_slots` and `auto_cancel` are `not null` columns with defaults, so they take a value, not `null`. Fields that are present get the per-field format checks (types, lengths, enum values, `category_id` exists, the area rule when the pin and the area are both set). A `PATCH` applies the area rule only when it sends `place_id`, `location` or `area_id`: a stored pair was checked when it was saved, so other edits and publishing don't call Google again. Of the cross-field rules, a draft is held to those the table's check constraints enforce for every status ([database.md § sessions](../database.md#sessions)): `end_time > start_time`, `confirmation_deadline ≤ start_time − 1 h`, `fee_type = free` ⇒ `fee_amount = 0`, `min_participants ≤ max_participants`, `reserved_slots ≤ max_participants − 1`, each when both fields are set. Required fields, the `others` rule, the 1 000 minimum fee and the clock rules are checked when the draft is published.

### Effects

`status: "open"`, in one transaction:

1. Insert the session with `status = open`.
2. Insert the host's participation: `status = joined`, `joined_at = now()`. The host counts toward the limits ([participation.md § Capacity](participation.md#capacity)).
3. Insert the session chat (`chat_rooms.type = session`, `created_by` the host) and the host's `chat_members` row (UC-04 step 5).
4. Schedule the session's jobs: confirmation deadline, start, end and reminders ([jobs.md](../jobs.md)).
5. Notify the users it suits with `session_recommended` ([notifications.md § Recommendations](../notifications.md#recommendations)).

`status: "draft"`: insert the session only. Drafts have no chat room and no jobs (class diagram: "sesi berstatus draf belum memiliki ruang obrolan").

**Responses:** `201` [Session](objects.md#session), or `200` for a repeat with the same `id` ([§ Repeating a create](#repeating-a-create)). `400 VALIDATION_FAILED`, `400 AREA_NOT_NEAR_PIN`, `409 SESSION_ID_CONFLICT`, `502 UPSTREAM_UNAVAILABLE` (the Place Details call of the area rule).

**Cover photo.** The object path contains the session id, so the client generates the `id` first: [`POST /uploads`](uploads.md) (`purpose: session_cover`, `session_id` the new id), the upload, then `POST /sessions` with that `id` and the returned path as `cover_photo_path`. A path that isn't an uploaded cover in this session's folder is `400 INVALID_FILE_PATH` ([uploads.md § Referencing an uploaded file](uploads.md#referencing-an-uploaded-file)), checked before the rules above, and so is any path without an `id`. Storage timing out or unreachable during that check is `502 UPSTREAM_UNAVAILABLE`. A cover can also be set later with `PATCH /sessions/{id}`. "Host again" is a client-side pre-fill of this request from an ended session ([app-structure.md § Host again](../../frontend/app-structure.md#host-again)).

## `PATCH /sessions/{id}`

Edits a session or completes a draft. Host only (`403 NOT_HOST`).

### Drafts

Any field from `POST /sessions` except `id` can be set or cleared. `"status": "open"` publishes the draft: the merged draft must pass the full `open` validation, and the effects of `POST /sessions` apply. Creating the session from the draft consumes the draft: the row keeps its id and becomes `open`. A draft whose `start_time` has passed loses `start_time`, `end_time` and `confirmation_deadline` on its next edit, as it already reads without them ([me.md § GET /me/sessions](me.md#get-mesessions)).

### Published sessions

Allowed while `status` is `open` or `confirmed` and `now < start_time`: once a session has started, participants are there or on their way. Otherwise `409 SESSION_NOT_EDITABLE`.

The API classifies each changed field. A change participants didn't agree to (when, where, what, or a higher price) is important and needs their consent again; a change that is cosmetic or only benefits them is regular, so fixing a typo never drops anyone. If any change is important, it saves nothing and answers `409 IMPORTANT_CHANGE` with the important fields. The app shows "Create a new session?", and on confirm sends the same edited details to [`POST /sessions/{id}/reschedule`](#post-sessionsidreschedule) (UC-06 S-3 → UC-07 alternate flow 1a).

```json
{
  "statusCode": 409,
  "error": "Conflict",
  "code": "IMPORTANT_CHANGE",
  "message": "These changes create a new session.",
  "important_fields": ["place_name", "address", "location", "area_id"]
}
```

| Change | Classification | Source |
| --- | --- | --- |
| `name`, `description` | regular | UC-06 |
| `custom_category` | regular | In place, like the name |
| `cover_photo_path` | regular | Not listed in UC-06; cosmetic |
| `location_note` | regular | Not listed in UC-06; doesn't move the venue |
| `max_participants` increase | regular | UC-06 |
| `max_participants` decrease | **important** | UC-06 |
| `fee_amount` decrease, including switching to `free` | regular | UC-06 |
| `fee_amount` increase | **important** | UC-06 |
| `fee_type` change other than to `free` | **important** | UC-06 |
| `min_participants` decrease on `per_person` or `free` | regular | UC-06 (`free` by the same reasoning: the price can't rise) |
| `min_participants` decrease on `split_total` | **important** | UC-06 (raises the top of the per-person range) |
| `min_participants` increase | **important** | UC-06 |
| `reserved_slots` increase (up to `available_slots`) | regular | UC-06 |
| `reserved_slots` decrease | **important** | UC-06 (can drop the session below its minimum or raise a Split total share) |
| `auto_cancel` | regular | UC-06 |
| `confirmation_deadline` later | regular, while the current deadline hasn't passed (`409 DEADLINE_PASSED` after). New value: `now < deadline ≤ start_time − 1 h`. | UC-06 |
| `confirmation_deadline` earlier | **important** | Not listed in UC-06. Joining, and leaving without an absence ([participation.md § POST /sessions/{id}/leave](participation.md#post-sessionsidleave)), would close sooner than participants planned for, so only a reschedule, which invites them again, sets an earlier one. |
| `category_id`, `start_time`, `end_time`, `place_id`, `place_name`, `address`, `location`, `area_id`, `privacy` | **important** | UC-06 |

Fields sent with their current value count as unchanged.

| Detail | Rule |
| --- | --- |
| Order of checks | `SESSION_NOT_EDITABLE`, then `IMPORTANT_CHANGE` (all important fields at once), then `DEADLINE_PASSED`, then `VALIDATION_FAILED` on the edited session (the `open` rules without `start_time ≥ now + 1 h`; `now < confirmation_deadline` only for a new deadline). |
| `min_participants` decrease | Classified by the `fee_type` the session has after the edit. |
| Switch to `free` | Send `"fee_amount": 0` with it; `fee_type = free` with another amount fails on `fee_amount`. |
| `reserved_slots` increase beyond `available_slots` | `400 VALIDATION_FAILED` on `reserved_slots`: the stored rule is `reserved_slots ≤ max_participants − joined_count`. |
| `confirmation_deadline: null` | The default for the time left before `start_time`, as on creation ([Validation](#validation-for-status-open-uc-04-alternate-flow-2a)), classified as later or earlier than the current deadline. |
| `status` | Only `"open"`, and only on a draft. On a published session `400 VALIDATION_FAILED` unless it equals the current status. |

**Effects of a regular edit**, in one transaction: update the row and `updated_at`. Notify joined participants (not the host) and pending requesters with `session_updated`. An edit that changes nothing (every field sent with its current value) notifies nobody. A changed deadline moves the deadline job and the deadline reminder ([jobs.md § Idempotency](../jobs.md#idempotency)). On an `open` session whose deadline has passed, an edit that brings `joined_count + reserved_slots` up to `min_participants` (more reserved spots, a lower minimum) also confirms it, and the joined participants get the confirmation `session_updated` in place of the edit's ([jobs.md](../jobs.md#session-confirmation-deadline)).

**Responses:** `200` [Session](objects.md#session). `409 IMPORTANT_CHANGE`, `409 SESSION_NOT_EDITABLE`, `409 DEADLINE_PASSED`, `403 NOT_HOST`, `404 NOT_FOUND`, `400 VALIDATION_FAILED`, `400 INVALID_FILE_PATH` (`cover_photo_path`, [uploads.md](uploads.md#referencing-an-uploaded-file)), `400 AREA_NOT_NEAR_PIN` (drafts, the area rule), `502 UPSTREAM_UNAVAILABLE` (drafts, the area rule; or Storage timing out or unreachable during the `cover_photo_path` check). A replaced or removed cover is deleted after the commit ([storage.md § Retention](../storage.md#retention-and-cleanup)).

## `DELETE /sessions/{id}`

Deletes a draft, from the drafts sheet ([app-structure.md § Drafts](../../frontend/app-structure.md#drafts)). Host only. Nothing else removes a draft: it is kept until the host publishes or deletes it.

**Responses:** `204`. `409 NOT_A_DRAFT` for any other status (cancel instead), `403 NOT_HOST`, `404 NOT_FOUND`. The cover object, if any, is deleted after commit.

## `POST /sessions/{id}/cancel`

UC-06 S-2. Host only.

```json
{ "reason": "Court flooded after the rain." }
```

| Rule | |
| --- | --- |
| `reason` | Required, 1–300 characters ("Alasan pembatalan wajib diisi"). Not one of the reserved `cancel_reason` values ([objects.md § Session](objects.md#session)): `400 VALIDATION_FAILED` on `reason`. |
| Preconditions | `status` is `open` or `confirmed` and `now < start_time`. Otherwise `409 SESSION_NOT_CANCELLABLE`. |

**Effects**, one transaction:

1. `status = cancelled`, `cancel_reason = reason`.
2. The session chat becomes read-only: `chat_rooms.is_archived = true`.
3. Pending participations become `expired`, and pending invitations become `expired`.
4. Notify joined participants (not the host), the former pending requesters and the former pending invitees with `session_cancelled`.
5. Insert a `cancelled` system message in the session chat, sender the host ([chats.md § System messages](chats.md#system-messages)).

Scheduled jobs find the session cancelled and do nothing.

**Responses:** `200` [Session](objects.md#session). `409 SESSION_NOT_CANCELLABLE`, `403 NOT_HOST`, `404 NOT_FOUND`, `400 VALIDATION_FAILED`.

## `POST /sessions/{id}/reschedule`

UC-07. Replaces the session with a new one and invites its participants and pending invitees. Host only. It's reached in two ways:

- **Under the minimum** ([jobs.md § session-confirmation-deadline](../jobs.md#session-confirmation-deadline)): the body carries the new times only. The sheet edits `start_time`, `end_time`, `confirmation_deadline` and `auto_cancel`.
- **Important edit** (UC-06 S-3, [§ Published sessions](#published-sessions)): the body carries the edited fields from the rejected `PATCH`.

```json
{
  "start_time": "2026-11-21T13:00:00.000Z",
  "end_time": "2026-11-21T16:00:00.000Z",
  "confirmation_deadline": null,
  "auto_cancel": false
}
```

The body accepts any field of `POST /sessions` except `id` and `status`, all optional; either of them or an unknown key is `400 VALIDATION_FAILED`. An empty body `{}` makes a replacement with the same details. Omitted fields are copied from the old session, and so is `reserved_slots`; `null` clears a nullable field, as on a draft. Two fields aren't copied:

- `confirmation_deadline` is the body's value, else (omitted or `null`) the default for the new `start_time` ([Validation](#validation-for-status-open-uc-04-alternate-flow-2a)). The old deadline belongs to the old start and has often passed.
- `cover_photo_path`: the new session gets its own copy of the old cover (below), or none when the old session has none.

The resulting session must pass the full `open` validation, including `start_time ≥ now + 1 h` and a future deadline.

| Order | Check | Error |
| --- | --- | --- |
| 1 | The session is visible to the caller, and the caller is the host | `404 NOT_FOUND` (unknown, someone else's draft, across a block), `403 NOT_HOST` |
| 2 | Old `status` is `open` or `confirmed`, and `now < start_time` | `409 SESSION_NOT_RESCHEDULABLE` |
| 3 | The merged session passes the `open` validation | `400 VALIDATION_FAILED` |
| 4 | The area rule of [`POST /sessions`](#validation-for-status-open-uc-04-alternate-flow-2a) on the merged place, pin and area, only when the body sends `place_id`, `location` or `area_id` | `400 AREA_NOT_NEAR_PIN`, `502 UPSTREAM_UNAVAILABLE` |

A draft fails check 2. So does a session that was already rescheduled: the status is read under the row lock, and the same transaction sets `rescheduled`, so of two concurrent reschedules one answers `201` and the other `409`. The unique `rescheduled_from_id` is the backstop. An old session's pin and area were checked when it was saved, so a body without them skips the area rule and never calls Google.

**Before the transaction**, from an unlocked read and only when that read shows the caller is the host of a session check 2 accepts (otherwise the transaction answers the error): the Place Details call of the area rule, when check 4 applies and needs it, and the cover copy. The new session's id is generated first, and the old cover is copied in `session-covers` from `{old_id}/{name}` to `{new_id}/{name}`, the same object name in the new session's folder ([storage.md § Retention](../storage.md#retention-and-cleanup)). A shared path would break: a later cover change on either session deletes its old object. A copy that a failed transaction leaves unreferenced is removed by the `storage-orphans` job.

**Effects**, one transaction (UC-07 steps 3–8), in lock order session → participations → chat room:

1. Lock the old session row and run checks 1–4.
2. Insert the new session: the merged fields, `status = open`, `rescheduled_from_id = old.id`.
3. Publish it as `POST /sessions` does: the host's participation (`joined`), the new session chat (`created_by` the host) and the host's membership, then the confirmation deadline, start and end jobs and the reminders still ahead ([jobs.md](../jobs.md)), then `session_recommended` to the users it suits ([notifications.md § Recommendations](../notifications.md#recommendations)).
4. Old session: `status = rescheduled`. Old pending participations and pending invitations become `expired`; the requesters whose request expired aren't notified. Old chat: `is_archived = true`, still readable, with one `rescheduled` system message, sender the host, no subject ([chats.md § System messages](chats.md#system-messages)).
5. For each participant who was `joined` in the old session and each user whose invitation to it was `pending` (read before step 4 expires it), except the host and anyone blocked either way with the host: insert an invitation (`source = reschedule`, `status = pending`, `sent_at = now()`) to the new session and notify them with `invitation` (actor the host, `session_id` the new session, [notifications.md § Content templates](../notifications.md#content-templates)). Blocked participants are skipped because the new session is hidden from them ([§ Visibility](#visibility)), and the feed would hide the notification anyway ([social.md § Blocks apply everywhere](social.md#blocks-apply-everywhere)).

The old session's jobs find it `rescheduled` and do nothing ([jobs.md § Idempotency](../jobs.md#idempotency)), and its `under_minimum` notification no longer needs action. The new session is open to new participants as well, which improves its chance of reaching the minimum. Invitees must accept to join, even when they agreed in chat; accepting joins directly, as for friend invitations ([participation.md § PATCH /invitations/{id}](participation.md#patch-invitationsid)).

**Responses:** `201` [Session](objects.md#session), the new session as the host sees it (`rescheduled_from` and `replacement_changes` are set). `409 SESSION_NOT_RESCHEDULABLE`, `403 NOT_HOST`, `404 NOT_FOUND`, `400 VALIDATION_FAILED`, `400 AREA_NOT_NEAR_PIN`, `502 UPSTREAM_UNAVAILABLE` (the Place Details call of the area rule, or Storage timing out or unreachable while copying the cover).
