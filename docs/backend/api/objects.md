# Shared objects

Response objects used by more than one endpoint. Columns come from thesis §3.3.4 (Tabel 3.18–3.36); *computed* fields are derived per request and never stored. Types: `uuid`, `string`, `integer`, `number`, `boolean`, `timestamp` (RFC 3339 UTC), `?` = nullable.

## Category

Table `categories`.

```json
{ "id": 1, "name": "Sports", "slug": "sports" }
```

| Field | Type | Notes |
| --- | --- | --- |
| `id` | integer | |
| `name` | string | Display label (English, [category rules](reference-data.md#category-rules)). |
| `slug` | string | Stable key: `sports`, `games`, `automotive`, `food_drinks`, `entertainment`, `creative_learning`, `others`. |

Helper texts ("Badminton, Futsal, Running, Hiking.") and category images are app assets keyed by `slug`.

## Area

Table `areas`: one row per kelurahan.

```json
{ "id": 812, "name": "Cipulir", "district": "Kebayoran Lama", "district_code": "31.74.05", "city": "Jakarta Selatan", "city_label": "South Jakarta" }
```

| Field | Type | Notes |
| --- | --- | --- |
| `id` | integer | |
| `name` | string | Kelurahan. |
| `district` | string | Kecamatan. Cards show this level ([app-structure.md § Cards and rows](../../frontend/app-structure.md#cards-and-rows)). |
| `district_code` | string | Kemendagri kecamatan code (`NN.NN.NN`), the key of [District](#district). |
| `city` | string | City or regency, Indonesian name. |
| `city_label` | string | English label of the city (`South Jakarta`, `Tangerang Regency`), from `districts.city_label`. |

`center` is not exposed. Endpoints that need distances return `distance_km` instead.

## District

Table `districts`: one row per kecamatan. The Home area and the Area filter work at this level.

```json
{ "code": "36.74.03", "name": "Pondok Aren", "city": "Tangerang Selatan", "city_label": "South Tangerang" }
```

| Field | Type | Notes |
| --- | --- | --- |
| `code` | string | Kemendagri kecamatan code (`NN.NN.NN`). |
| `name` | string | Kecamatan. |
| `city` | string | City or regency, Indonesian name. |
| `city_label` | string | English label of the city. |

`center` is not exposed.

## ProfileSummary

A person embedded in another object (host, participant, sender, friend).

```json
{
  "id": "6f1c2b6e-1d7e-4a1c-9a43-1f3f6f1b2a10",
  "username": "raka",
  "name": "Raka Pratama",
  "photo_path": "6f1c2b6e-1d7e-4a1c-9a43-1f3f6f1b2a10/2b9e….jpg",
  "photo_url": "http://127.0.0.1:54321/storage/v1/object/public/avatars/6f1c…/2b9e….jpg",
  "relationship": "friends",
  "is_friend": true
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `id`, `username`, `name` | | From `profiles`. |
| `photo_path` | string? | Path in the `avatars` bucket. |
| `photo_url` | string? | *Computed.* Public URL for `photo_path`. |
| `relationship` | `none` \| `request_sent` \| `request_received` \| `friends` \| `blocked` | *Computed.* How the caller relates to the person: the caller asked, the person asked, friends, or the caller blocked them. `none` for the caller themself. Someone who blocked the caller reads as `none` too, wherever they still show: the API doesn't say so. |
| `is_friend` | boolean | *Computed.* `relationship` is `friends`. For app versions from before `relationship`. |

## Me

Returned by `GET /me`, `POST /me`, `PATCH /me`.

```json
{
  "id": "0c7f…",
  "username": "alvin",
  "name": "Alvin",
  "email": "alvin@mail.com",
  "photo_path": null,
  "photo_url": null,
  "home_district": { "code": "36.74.03", "name": "Pondok Aren", "city": "Tangerang Selatan", "city_label": "South Tangerang" },
  "message_permission": "everyone",
  "friends_visibility": "friends",
  "last_seen_visibility": "everyone",
  "interests": [{ "id": 1, "name": "Sports", "slug": "sports" }],
  "created_at": "2026-11-01T03:12:44.120Z",
  "hosted_count": 3,
  "attended_count": 12,
  "attendance_recorded_count": 13,
  "friends_count": 8,
  "unread_notification_count": 3,
  "unread_chat_count": 2,
  "message_request_count": 1
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `email` | string | *Computed.* From the token's `email` claim (stored in `auth.users`, not `profiles`). |
| `home_district` | District? | From `home_district_code`. Its centre is the origin for distances when location is off. |
| `message_permission` | `everyone` \| `friends` \| `nobody` | Who may start a direct message with this user. |
| `friends_visibility` | `everyone` \| `friends` \| `nobody` | Who may open this user's friends list ([social.md § GET /users/{id}/friends](social.md#get-usersidfriends)), `friends` by default. Everyone always sees `friends_count`. |
| `last_seen_visibility` | `everyone` \| `friends` \| `nobody` | Who may see this user's online status and last seen, `everyone` by default. `nobody` also hides everyone else's from the user ([me.md § Last seen](me.md#last-seen)). |
| `interests` | Category[] | From `user_interests`. Empty when skipped at onboarding. |
| `hosted_count` | integer | *Computed.* Finished sessions hosted. |
| `attended_count` / `attendance_recorded_count` | integer | *Computed.* Attendance record shown as "attended 12 of 13": participations (not as host) in sessions that went ahead (`confirmed` or `finished`) where `attended = true` / where `attended is not null` or the user left after the deadline. That leave is an absence ([participation.md § POST /sessions/{id}/leave](participation.md#post-sessionsidleave)); it doesn't count when the session is then cancelled or rescheduled. |
| `friends_count` | integer | *Computed.* |
| `unread_notification_count` | integer | *Computed.* Home tab dot and the bell count. Unread notifications the feed shows: those from an actor blocked either way don't count ([notifications.md § GET /notifications](notifications.md#get-notifications)). |
| `unread_chat_count` | integer | *Computed.* Rooms in Social → Messages (`GET /chats?filter=active`: the caller is a member, not archived, not archived by the caller, `request_status` not `declined`, not an incoming pending request) with at least one `text` message from another member sent after the caller's `last_read_at` (any, when it's `null`). Muted rooms count; rooms the caller archived don't ([chats.md § Pin and archive chats](chats.md#pin-and-archive-chats)). |
| `message_request_count` | integer | *Computed.* Pending incoming message requests (the count on the Message requests row): rooms the caller is a member of with `request_status = pending`, `created_by` neither the caller nor someone the caller blocked, and at least one message. |

## Profile

Another user's profile (`GET /users/{id}`). Extends `ProfileSummary`.

| Field | Type | Notes |
| --- | --- | --- |
| *ProfileSummary fields* | | |
| `interests` | Category[] | |
| `hosted_count`, `attended_count`, `attendance_recorded_count`, `friends_count` | integer | *Computed.* As in `Me`. |
| `mutual_friends_count` | integer | *Computed.* Users with an accepted friendship with both the caller and this user. `0` on the caller's own profile. |
| `mutual_friends` | ProfileSummary[] | *Computed.* Up to 3 of those users, by `name`, then id, whatever this user's `friends_visibility`. Empty on the caller's own profile, or when the caller blocked this user ([social.md § GET /users/{id}](social.md#get-usersid)). |
| `friendship` | Friendship? | *Computed.* The friendship row between caller and user, if any, without `next_session`. Its id accepts, cancels or ends what `relationship` says. |
| `is_blocked` | boolean | *Computed.* `relationship` is `blocked`. For app versions from before `relationship`. |
| `can_see_friends` | boolean | *Computed.* Whether the caller may open this user's friends list: always on their own profile; otherwise this user's `friends_visibility` (`everyone`, friends only, `nobody`), and never when either blocked the other. The setting itself isn't exposed. |
| `hosting_soon` | SessionSummary[] | *Computed.* Up to 5 `open` or `confirmed` sessions this user hosts with `start_time` after now that the caller may see ([sessions.md § Visibility](sessions.md#visibility)), `friend_only` ones only for the user and their friends, soonest first. Empty when either blocked the other. |
| `created_at` | timestamp | |

## Friendship

Table `friendships`.

```json
{
  "id": "a3b1…",
  "status": "pending",
  "direction": "incoming",
  "user": { "id": "…", "username": "tika", "name": "Tika", "photo_path": null, "photo_url": null, "relationship": "request_received", "is_friend": false },
  "created_at": "2026-11-13T10:00:00.000Z"
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `status` | `pending` \| `accepted` | Declined, cancelled and removed friendships are deleted ([social.md § DELETE /friends/{id}](social.md#delete-friendsid)). |
| `direction` | `incoming` \| `outgoing` | *Computed.* `incoming`: the caller is `addressee_id`. Accepted friendships keep the original direction. |
| `user` | ProfileSummary | *Computed.* The other person. |
| `next_session` | SessionSummary? | *Computed.* Only in `GET /friends?status=accepted`: the friend's soonest `open` or `confirmed` session with `start_time` after now, hosted or joined, that the caller may see ([sessions.md § Visibility](sessions.md#visibility)), a `friend_only` one only when the caller is its host or the host's friend. |

## Session

Table `sessions`. The same object is returned by the feed, search, detail and every mutation that changes a session or the caller's part in it.

```json
{
  "id": "5d0b7a6e-62a9-4b0e-9a0f-0c2b8f1e9d11",
  "status": "open",
  "name": "Badminton Doubles",
  "description": "Friendly doubles, all levels welcome.",
  "category": { "id": 1, "name": "Sports", "slug": "sports" },
  "custom_category": null,
  "cover_photo_path": null,
  "cover_photo_url": null,
  "start_time": "2026-11-15T12:00:00.000Z",
  "end_time": "2026-11-15T14:00:00.000Z",
  "confirmation_deadline": "2026-11-15T11:00:00.000Z",
  "place_id": "ChIJ…",
  "place_name": "GOR Bintaro",
  "address": "Jl. Bintaro Utama 3A, Pondok Karya, Pondok Aren, Tangerang Selatan",
  "location": { "lat": -6.2722, "lng": 106.7183 },
  "location_note": "Court 3",
  "area": { "id": 1520, "name": "Pondok Karya", "district": "Pondok Aren", "district_code": "36.74.03", "city": "Tangerang Selatan", "city_label": "South Tangerang" },
  "fee_type": "split_total",
  "fee_amount": 500000,
  "min_participants": 5,
  "max_participants": 10,
  "reserved_slots": 0,
  "privacy": "request",
  "auto_cancel": false,
  "cancel_reason": null,
  "rescheduled_from_id": null,
  "created_at": "2026-11-10T08:00:00.000Z",
  "updated_at": "2026-11-12T09:30:00.000Z",
  "host": {
    "id": "…",
    "username": "raka",
    "name": "Raka Pratama",
    "photo_path": null,
    "photo_url": null,
    "relationship": "friends", "is_friend": true,
    "attendance": { "attended_count": 18, "recorded_count": 18 },
    "hosted_count": 6
  },

  "joined_count": 8,
  "available_slots": 2,
  "fee_per_person": { "min": 50000, "max": 100000, "current": 62500 },
  "distance_km": 3.2,
  "is_host": false,
  "my_participation_status": "joined",
  "join_error": null,
  "my_invitation": null,
  "friends_going": [{ "id": "…", "username": "dimas", "name": "Dimas", "photo_path": null, "photo_url": null, "relationship": "friends", "is_friend": true }],
  "friends_going_count": 1,
  "participants_preview": [],
  "chat_room_id": "e4a2…",
  "rescheduled_to": null,
  "rescheduled_from": null,
  "replacement_changes": null
}
```

### Stored fields

| Field | Type | Notes |
| --- | --- | --- |
| `status` | `draft` \| `open` \| `confirmed` \| `cancelled` \| `rescheduled` \| `finished` | Lifecycle below. |
| `name` | string? | ≤ 80 characters. Nullable only on drafts. |
| `description` | string? | ≤ 2000 characters. |
| `category` | Category? | Nullable only on drafts. |
| `custom_category` | string? | The activity for `others` ([category rules](reference-data.md#category-rules)), ≤ 30 characters. Required when the category is `others`, otherwise `null`. Shown in place of the category label. |
| `cover_photo_path` / `cover_photo_url` | string? | Path in `session-covers`; URL *computed*. `null` → the app shows the category image. |
| `start_time`, `end_time` | timestamp? | `end_time > start_time`; may cross midnight. Nullable only on drafts. |
| `confirmation_deadline` | timestamp? | Defaults to `start_time − 24 h` for a session published at least 48 h ahead, else `start_time − 1 h` ([sessions.md § Validation](sessions.md#validation-for-status-open-uc-04-alternate-flow-2a)); never later than `start_time − 1 h`. |
| `place_id` | string? | Google place id; `null` for a dropped pin. |
| `place_name`, `address` | string? | Venue name and address as confirmed by the host. |
| `location` | `{lat, lng}`? | The pin. Stored as `geography(Point)`. |
| `location_note` | string? | ≤ 200 characters ("Court 3, 2nd floor"). |
| `area` | Area? | From `area_id`. |
| `fee_type` | `free` \| `per_person` \| `split_total` \| null | Nullable only on drafts. |
| `fee_amount` | integer | Rupiah. `0` for `free`; per person for `per_person`; total for `split_total`. |
| `min_participants`, `max_participants` | integer? | Include the host and reserved spots ([participation.md § Capacity](participation.md#capacity)). `2 ≤ min ≤ max ≤ 100`. Nullable only on drafts. |
| `reserved_slots` | integer | Spots for people outside the app. `0 ≤ reserved_slots ≤ max − joined_count`. |
| `privacy` | `open` \| `request` \| `friend_only` \| null | Nullable only on drafts. |
| `auto_cancel` | boolean | |
| `cancel_reason` | string? | Host's reason, or a reserved value: `under_minimum` for system cancellations, `account_deleted` when the host deleted their account ([me.md](me.md#delete-me)), `removed` when the development team removed the session after a report ([social.md § Reviewing reports](social.md#reviewing-reports)). |
| `rescheduled_from_id` | uuid? | The session this one replaced. |
| `updated_at` | timestamp | Last change. Drafts are listed by it. |

### Computed fields

| Field | Type | Definition |
| --- | --- | --- |
| `host` | ProfileSummary & `{attendance, hosted_count}` | The host (`host_id`): a [ProfileSummary](#profilesummary) plus `attendance` (`{attended_count, recorded_count}`, as on [Participant](#participant)) and `hosted_count` (as on [Me](#me)), for "Attended 18 of 18 · hosted 6". Only the host has them: `my_invitation.invited_by`, `friends_going` and `participants_preview` are plain ProfileSummary. |
| `joined_count` | integer | Participations with status `joined`, host included. Reserved spots excluded. |
| `available_slots` | integer? | `max(0, max_participants − joined_count − reserved_slots)`. `null` for a draft without `max_participants`. |
| `fee_per_person` | `{min, max, current}`? | `free`: all `0`. `per_person`: all `fee_amount`. `split_total`: `min = ⌈fee / max_participants⌉`, `max = ⌈fee / min_participants⌉`, `current = ⌈fee / max(joined_count + reserved_slots, min_participants)⌉`. `null` for a draft without `fee_type`, or a `split_total` draft without both participant limits. |
| `distance_km` | number? | From the request's `lat`/`lng`, else from the centre of the caller's home district, else `null`. `null` for ended, cancelled and rescheduled sessions. |
| `is_host` | boolean | |
| `my_participation_status` | `pending` \| `joined` \| `left` \| `rejected` \| `expired` \| null | The caller's part in the session: the status of their join request, or else of their participation ([participation.md § Participation status](participation.md#participation-status)). The host reads `joined`, except on a draft (`null`: drafts have no participations). |
| `join_error` | code? | Why the caller can't join: the error [`POST /sessions/{id}/join`](participation.md#post-sessionsidjoin) would answer now, `SESSION_NOT_JOINABLE`, `DEADLINE_PASSED`, `NOT_FRIEND_OF_HOST`, `REQUEST_REJECTED` or `SESSION_FULL`. `null` when it wouldn't refuse, also for a caller who is `joined` or `pending`. A caller the session is now hidden from, in the response to their leave, also reads `null`: the join answers `404`. |
| `my_invitation` | Invitation? | The caller's `pending` invitation to this session, else the latest by `sent_at`, when it's `pending`, `declined` or `expired` and the session is still joinable (`open` or `confirmed`, `now < start_time`). |
| `friends_going` | ProfileSummary[] | Up to 3 of the caller's friends with status `joined` (the host included), by `joined_at`. |
| `friends_going_count` | integer | All of them. |
| `participants_preview` | ProfileSummary[] | Up to 6 joined participants for the avatar stack: the caller first when joined, then the host, then by `joined_at`. |
| `chat_room_id` | uuid? | The session chat, when the caller is a member (host or `joined`). Otherwise `null`. |
| `rescheduled_to` | `{id, start_time}`? | The session that replaced this one (`status = rescheduled`). |
| `rescheduled_from` | `{id, start_time}`? | The session this one replaced. The app chooses "Rescheduled" or "Replaced" wording by comparing the two `start_time` values ([app-structure.md § Rescheduled or replaced](../../frontend/app-structure.md#rescheduled-or-replaced)). |
| `replacement_changes` | string[]? | Only when `rescheduled_to` or `rescheduled_from` is set: the field names that differ between the two sessions (`place_name`, `fee_amount`, …), as named in the `POST /sessions` body (`category_id`, `area_id`) and in its order. `cover_photo_path` isn't compared. A session that is both a replacement and replaced compares with `rescheduled_to`. Used for "Dimas changed the venue to GOR Cilandak." |

Drafts are only visible to their host. All nullable "Nullable only on drafts" fields are guaranteed non-null for every other status. A draft whose `start_time` has passed reads with `start_time`, `end_time` and `confirmation_deadline` set to `null` from every endpoint, and loses them on its next `PATCH`.

### Lifecycle

```mermaid
stateDiagram-v2
    [*] --> draft: POST /sessions (status=draft)
    [*] --> open: POST /sessions (status=open)
    draft --> open: PATCH (status=open)
    draft --> [*]: DELETE
    open --> confirmed: deadline job, minimum met
    open --> cancelled: host cancels / deadline job (auto_cancel) / start job (still under minimum)
    confirmed --> cancelled: host cancels before start
    open --> rescheduled: POST reschedule / important edit
    confirmed --> rescheduled: POST reschedule / important edit
    confirmed --> finished: end job
```

"Ongoing" and "Ended" in the UI are derived from the clock: `confirmed` and `start_time ≤ now < end_time` is ongoing, and `finished` is ended. The `session-end` job writes `finished` at `end_time` ([jobs.md](../jobs.md)).

## SessionSummary

A compact session embedded in notifications, chats and profiles.

```json
{
  "id": "5d0b…",
  "name": "Badminton Doubles",
  "status": "open",
  "category": { "id": 1, "name": "Sports", "slug": "sports" },
  "custom_category": null,
  "start_time": "2026-11-15T12:00:00.000Z",
  "end_time": "2026-11-15T14:00:00.000Z",
  "place_name": "GOR Bintaro",
  "area": { "id": 1520, "name": "Pondok Karya", "district": "Pondok Aren", "district_code": "36.74.03", "city": "Tangerang Selatan", "city_label": "South Tangerang" },
  "cover_photo_url": null
}
```

## Participant

An entry of `GET /sessions/{id}/participants`. Table `participations`, or `join_requests` for a request, plus the user.

```json
{
  "user": { "id": "…", "username": "dita.w", "name": "Dita", "photo_path": null, "photo_url": null, "relationship": "none", "is_friend": false },
  "status": "pending",
  "joined_at": null,
  "attended": null,
  "is_host": false,
  "attendance": { "attended_count": 9, "recorded_count": 9 },
  "mutual_friends_count": 2
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `status` | `pending` \| `joined` \| `left` \| `rejected` \| `expired` | |
| `joined_at` | timestamp? | When the status became `joined`. |
| `attended` | boolean? | Recorded by the host after start. `null` until recorded. |
| `is_host` | boolean | *Computed.* |
| `attendance` | `{attended_count, recorded_count}` | *Computed.* The user's overall record, so the host can judge a request. |
| `mutual_friends_count` | integer | *Computed.* As on [Profile](#profile): users with an accepted friendship with both the caller and this user. `0` on the caller's own entry. |

## Invitation

Table `invitations`.

```json
{
  "id": "91c3…",
  "session_id": "5d0b…",
  "source": "friend",
  "status": "pending",
  "sent_at": "2026-11-13T09:00:00.000Z",
  "valid_until": "2026-11-15T11:00:00.000Z",
  "invited_by": { "id": "…", "username": "tika", "name": "Tika", "photo_path": null, "photo_url": null, "relationship": "friends", "is_friend": true }
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `source` | `reschedule` \| `friend` | |
| `status` | `pending` \| `accepted` \| `declined` \| `expired` | |
| `valid_until` | timestamp | *Computed.* The session's `confirmation_deadline`. The invitation also stops being valid earlier when the session fills up ([participation.md § PATCH /invitations/{id}](participation.md#patch-invitationsid)). |
| `invited_by` | ProfileSummary? | *Computed.* The host for `friend` invitations, as a plain ProfileSummary (without the `attendance` and `hosted_count` of the session's `host`); `null` for `reschedule`. |

## ChatRoom

Tables `chat_rooms` and the caller's `chat_members` row.

```json
{
  "id": "e4a2…",
  "type": "direct",
  "name": null,
  "session": null,
  "other_user": { "id": "…", "username": "kevin", "name": "Kevin", "photo_path": null, "photo_url": null, "relationship": "none", "is_friend": false },
  "member_count": 2,
  "members_preview": [],
  "request_status": "pending",
  "is_incoming_request": true,
  "is_archived": false,
  "is_muted": false,
  "is_pinned": false,
  "is_archived_for_me": false,
  "unread_count": 1,
  "last_message": {
    "id": "b7d0…",
    "sender_id": "…",
    "sender_name": "Kevin",
    "event": null,
    "subject_name": null,
    "content": "Hi, is the 21 Nov session still on?",
    "location": null,
    "media_types": [],
    "sent_at": "2026-11-14T10:05:00.000Z",
    "unsent_at": null,
    "is_removed": false
  },
  "created_at": "2026-11-14T10:05:00.000Z"
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `type` | `session` \| `direct` \| `group` | |
| `name` | string? | Group chats only. |
| `session` | SessionSummary? | Session chats only. |
| `other_user` | ProfileSummary? | *Computed.* Direct chats only. |
| `member_count` | integer | *Computed.* |
| `members_preview` | ProfileSummary[] | *Computed.* Group chats: up to 3 members other than the caller, by `joined_at`, then user id. Empty for other rooms. |
| `request_status` | `pending` \| `accepted` \| `declined` \| null | Direct chats started by a non-friend. `null` otherwise. |
| `is_incoming_request` | boolean | *Computed.* `request_status = pending` and `created_by` (the user who started the room) isn't the caller. The room is listed under Requests. |
| `is_archived` | boolean | *Computed.* Read-only: the chat of a cancelled or rescheduled session. |
| `is_muted` | boolean | The caller's `chat_members.is_muted`. |
| `is_pinned` | boolean | *Computed.* The caller pinned the room (`chat_members.pinned_at`) and it is in their `active` list, so a pin of a room that left the list (a cancelled session, a declined request) never shows ([chats.md § Pin and archive chats](chats.md#pin-and-archive-chats)). |
| `is_archived_for_me` | boolean | *Computed.* The caller archived the room for themself (`chat_members.archived_at`). Not to be confused with `is_archived`. |
| `unread_count` | integer | *Computed.* Text messages from others after the caller's `last_read_at`, all of them when it's `null`. System messages don't count; unsent text messages do. |
| `last_message` | MessagePreview? | *Computed.* `event` is the system message's event, as on [Message](#message), and `null` for text messages. `sender_name` and `subject_name` are the `profiles.name` of the sender and of the subject (the added person of `member_added`), so the Inbox can write "Bima joined the session"; `null` when there is none or the profile is gone. `content` is `null` when unsent. `location` is the shared location, as on [Message](#message), so the app can show "📍 GOR Bintaro" or "📍 Location"; `null` when unsent or not a location. `media_types` lists the attachments' `media_type` values, so the app can show "Photo", "Video" or "N items". `unsent_at` and `is_removed` are as on [Message](#message). |

`GET /chats/{id}` and `POST /chats/{id}/members` add `members`, ordered by `joined_at`, then user id, `other_last_seen_at`, `pinned_message` and `is_host`:

```json
"members": [
  { "user": { "id": "…", "username": "kevin", "name": "Kevin", "photo_path": null, "photo_url": null, "relationship": "none", "is_friend": false }, "joined_at": "…", "last_read_at": null }
],
"other_last_seen_at": "2026-11-14T10:05:00.000Z",
"pinned_message": {
  "id": "b7d0…",
  "sender": { "id": "…", "username": "kevin", "name": "Kevin", "photo_path": null, "photo_url": null, "relationship": "none", "is_friend": false },
  "content": "Meet at gate 3.",
  "location": null,
  "media_types": [],
  "sent_at": "2026-11-14T10:05:00.000Z"
},
"is_host": false
```

`last_read_at` drives read receipts. It's `null` for the recipient of a pending request until they accept or reply, and stays `null` after a decline ([chats.md § Message requests](chats.md#message-requests)), and for the other member of a direct room when either blocked the other ([chats.md § Blocks](chats.md#blocks)).

`other_last_seen_at` is the other member's last activity in a direct room, for the header's "online" or "last seen". `null` in group and session chats, and whenever the two don't share it with each other ([me.md § Last seen](me.md#last-seen)).

`pinned_message` is the room's pinned message as it is now, with its `id`, `sender`, `content`, `location` and `media_types` (as on MessagePreview) and `sent_at`. `null` without a pin, and for a member the message is hidden from: they deleted it for themselves, or it came from someone they blocked ([chats.md § Pinned message](chats.md#pinned-message)).

`is_host` is *computed*: the caller hosts the room's session (`sessions.host_id`), so the app offers Pin and Unpin in a session chat only to them ([chats.md § Pinned message](chats.md#pinned-message)). `false` in direct and group chats.

## Message

Tables `messages`, `message_attachments` and `message_reactions`. A message the caller deleted for themselves (`message_hides`) isn't returned to them.

```json
{
  "id": "b7d0…",
  "chat_room_id": "e4a2…",
  "sender": { "id": "…", "username": "kevin", "name": "Kevin", "photo_path": null, "photo_url": null, "relationship": "none", "is_friend": false },
  "kind": "text",
  "event": null,
  "subject": null,
  "content": "Parking is behind the hall.",
  "location": null,
  "is_forwarded": false,
  "mentions": [],
  "mention_ranges": [],
  "reply_to": {
    "id": "5c2a…",
    "sender": { "id": "…", "username": "sari", "name": "Sari", "photo_path": null, "photo_url": null, "relationship": "friends", "is_friend": true },
    "content": "Where do we park?",
    "location": null,
    "media_types": [],
    "unsent_at": null,
    "is_removed": false
  },
  "reactions": [
    { "emoji": "👍", "users": [{ "id": "…", "username": "sari", "name": "Sari", "photo_path": null, "photo_url": null, "relationship": "friends", "is_friend": true }] }
  ],
  "sent_at": "2026-11-14T10:05:00.000Z",
  "edited_at": null,
  "unsent_at": null,
  "is_removed": false,
  "attachments": [
    {
      "id": "0f3e…",
      "media_type": "photo",
      "file_path": "e4a2…/b7d0…/8c1d….jpg",
      "url": "http://127.0.0.1:54321/storage/v1/object/sign/chat-media/e4a2…/b7d0…/8c1d….jpg?token=…",
      "url_expires_at": "2026-11-14T11:05:00.000Z",
      "thumbnail_path": null,
      "thumbnail_url": null,
      "duration_seconds": null,
      "width": 1600,
      "height": 1200
    }
  ]
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `sender` | ProfileSummary | The author; for a system message, the person who caused the event. |
| `kind` | `text` \| `system` | `system`: a centred event line ([chats.md § System messages](chats.md#system-messages)). |
| `event` | string? | System messages only: `group_created`, `member_added`, `left_group`, `joined_session`, `left_session`, `rescheduled`, `cancelled`, `message_pinned`. `null` for text messages. |
| `subject` | ProfileSummary? | *Computed* from `subject_id`. The second person of a `member_added` event (who was added). `null` otherwise. |
| `content` | string? | ≤ 4000 characters. `null` for attachment-only and location-only messages, unsent messages and system messages. |
| `location` | object? | A shared point, not live ([chats.md § Share a location](chats.md#share-a-location)). `null` when unsent or not a location. |
| `location.lat`, `lng` | number | Latitude −90 to 90, longitude −180 to 180. |
| `location.name` | string? | ≤ 100 characters, as the user typed it. |
| `location.address` | string? | ≤ 200 characters, usually filled from [`GET /places/reverse-geocode`](reference-data.md#get-placesreverse-geocode). |
| `is_forwarded` | boolean | Sent with the "Forwarded" label ([chats.md § Forwarding](chats.md#forwarding)). |
| `mentions` | ProfileSummary[] | *Computed.* The members the message mentions, by name. Empty when there are none ([chats.md § Mentions](chats.md#mentions)). |
| `mention_ranges` | MentionRange[] | `{ "user_id", "start", "length" }`: where `content` names them, in order. Empty when unsent, and when the sender's app didn't say ([chats.md § Mentions](chats.md#mentions)). |
| `reply_to` | object? | *Computed* from `reply_to_id`: the quoted message of a reply as it is now, with its `id`, `sender`, `content`, `location` and `media_types` (as on MessagePreview), `unsent_at` and `is_removed`. Once it's unsent or removed, `content` and `location` are `null` and `unsent_at` is set. `null` for other messages, and when a block kept the quoted message from the caller ([chats.md § Replies](chats.md#replies)). |
| `reactions` | Reaction[] | *Computed.* One entry per emoji, the most chosen first (ties: the earliest reaction first), each with its `users` in the order they reacted. A member has at most one reaction per message. Empty when there are none ([chats.md § Reactions](chats.md#reactions)). |
| `edited_at` | timestamp? | The last edit; `null` for a message never edited ([chats.md § Edits](chats.md#edits)). |
| `unsent_at` | timestamp? | Set when the sender unsends, or when Tikum removes the message. Everything the sender wrote is then empty: `content`, `location`, `attachments`, `mentions`, `mention_ranges`, `reply_to` and `edited_at`, with `is_forwarded` `false`. So are the `reactions`. |
| `is_removed` | boolean | Tikum removed the message after a report ([social.md § Reviewing reports](social.md#reviewing-reports)); the sender didn't unsend it. |
| `attachments` | Attachment[] | At most 10, in the order they were sent (`message_attachments.position`). |
| `attachments[].media_type` | `photo` \| `video` | |
| `attachments[].url` / `url_expires_at` | string / timestamp | *Computed.* Signed download URL, valid 1 hour ([storage.md](../storage.md#reading-files)). The app caches files by `file_path`, not by URL. |
| `attachments[].thumbnail_path` / `thumbnail_url` | string? | Videos: a JPEG poster frame made by the app and uploaded next to the video, shown with the play button before the video loads. `null` for photos. URL signed like `url`. |
| `attachments[].duration_seconds` | integer? | Videos (≤ 60). |
| `attachments[].width`, `height` | integer? | Pixel size, for layout before the image loads. |

## Notification

Table `notifications`.

```json
{
  "id": "c2d9…",
  "type": "invitation",
  "tab": "sessions",
  "content": "Tika invited you to Morning Run 5K.",
  "is_read": false,
  "sent_at": "2026-11-13T09:00:00.000Z",
  "session": { "id": "…", "name": "Morning Run 5K", "status": "open", "category": { "id": 1, "name": "Sports", "slug": "sports" }, "custom_category": null, "start_time": "…", "end_time": "…", "place_name": "Scientia Garden", "area": { "id": 1377, "name": "Curug Sangereng", "district": "Kelapa Dua", "district_code": "36.03.28", "city": "Tangerang", "city_label": "Tangerang Regency" }, "cover_photo_url": null },
  "actor": { "id": "…", "username": "tika", "name": "Tika", "photo_path": null, "photo_url": null, "relationship": "friends", "is_friend": true },
  "needs_action": true,
  "refs": { "invitation_id": "91c3…" }
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `type` | string | See the catalogue in [notifications.md](../notifications.md#types). |
| `tab` | `sessions` \| `friends` \| `system` | *Computed* from `type`, as in the [types table](../notifications.md#types). |
| `content` | string | Rendered when created. Also used as the push body. |
| `session` | SessionSummary? | From `session_id`. `null` while a block hides the session from the caller ([sessions.md § Visibility](sessions.md#visibility)). |
| `actor` | ProfileSummary? | The user who caused it. From `actor_id`. |
| `needs_action` | boolean | *Computed* on every read. The notification still asks for an answer: a pending valid invitation, a pending friend request, a pending join request before the deadline, or an under-minimum session the host hasn't rescheduled or cancelled and that hasn't started. The exact rules are in [notifications.md § GET /notifications](notifications.md#get-notifications). |
| `refs` | object | *Computed.* Ids needed to act from the notification, only the keys that apply (`{}` otherwise): `requester_id` (join request), `invitation_id` (the recipient's `pending` invitation to the session, else the latest), `friendship_id` (friend request or accepted, while the friendship exists). |
