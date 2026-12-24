# Account: `/me`

The caller's own profile and settings. Thesis: Fungsi 1 (Akun dan profil), Fungsi 9 (Notifikasi), Fungsi 11 (Riwayat).

Sign-up and sign-in happen in Supabase Auth from the app. The API only sees the resulting access token, apart from [`POST /accounts/lookup`](#post-accountslookup), which tells the entry screen what an email address signs in with. The flow from a new email address to a usable account:

```mermaid
sequenceDiagram
    participant App
    participant Auth as Supabase Auth
    participant API
    App->>API: POST /v1/accounts/lookup {email}
    API-->>App: 200 {account: none}
    App->>Auth: signUp(email, password)
    Auth-->>App: user, no session (email confirmation on)
    Auth-->>App: 6-digit code by email
    App->>Auth: verifyOTP(email, code, type: email)
    Auth-->>App: session (access token, sub = user id)
    App->>Auth: updateUser(password)
    App->>API: GET /v1/me
    API-->>App: 404 PROFILE_NOT_FOUND
    App->>App: onboarding, name page (name, username)
    App->>API: POST /v1/me
    API-->>App: 201 Me
    App->>App: interests, location, notifications, display
```

A Google sign-in (`signInWithIdToken`) starts the session directly and joins at `GET /v1/me`. Leaving after the code and before `POST /me` leaves a signed-in user without a profile, so the next launch opens onboarding again (`404 PROFILE_NOT_FOUND`). Screens: [app-structure.md § Sign-in and onboarding](../../frontend/app-structure.md#sign-in-and-onboarding).

## `POST /accounts/lookup`

What an email address signs in with, for the app's email-first entry screen. Public: no token ([conventions.md § Authentication](conventions.md#authentication)). Not in Tabel 3.38: the thesis has separate sign-in and sign-up forms, which need no lookup.

**Body**

```json
{ "email": "alvin@mail.com" }
```

| Field | Rules |
| --- | --- |
| `email` | Required. A valid address after trimming ([zod `z.email()`](https://zod.dev/api#emails)). Compared case-insensitively. |

**Response** `200`

```json
{ "account": "password" }
```

| `account` | Meaning | Next screen in the app |
| --- | --- | --- |
| `none` | No `auth.users` row with this email and `email_confirmed_at` set. | Create a password |
| `password` | A confirmed user with a password: an email sign-up, or a Google user who set one through a reset link. | Enter your password |
| `google` | A confirmed user without a password (`encrypted_password` empty): a Google sign-up. | "This account signs in with Google." under the email field |

An unconfirmed sign-up counts as `none`. Whoever owns the inbox can still create the account, and the emailed code proves ownership before a session starts. Supabase keeps the first password of an unconfirmed user on a repeated `signUp`, so the app sets the password again with `updateUser` after the code ([frontend/architecture.md § Authentication](../../frontend/architecture.md#authentication)).

The answer reveals whether an address has an account (account enumeration, [OWASP WSTG-IDNT-04](https://owasp.org/www-project-web-security-testing-guide/latest/4-Web_Application_Security_Testing/03-Identity_Management_Testing/04-Testing_for_Account_Enumeration_and_Guessable_User_Account)), the trade-off every email-first sign-in makes. The endpoint allows 30 requests per minute per client IP address ([`@nestjs/throttler`](https://docs.nestjs.com/security/rate-limiting), in memory per API process); more answer `429 TOO_MANY_REQUESTS`. The client address comes from `X-Forwarded-For`, which Express trusts only from loopback and private-network proxies (`trust proxy` = `loopback, uniquelocal`, [Express: behind proxies](https://expressjs.com/en/guide/behind-proxies.html)); Tailscale Funnel sets it to the caller's address and replaces any value the caller sent ([architecture.md § Hosting](../architecture.md#hosting)).

**Responses:** `200`. `400 VALIDATION_FAILED`, `429 TOO_MANY_REQUESTS`.

## `POST /me`

Creates the caller's `profiles` row: sign-up writes `auth.users` only, and the API is the only writer of `public` tables.

**Body**

```json
{
  "username": "alvin",
  "name": "Alvin",
  "home_district_code": "36.74.03",
  "interest_category_ids": [1, 2]
}
```

| Field | Rules |
| --- | --- |
| `username` | Required. 3–30 characters of `a–z`, `0–9`, `.` and `_`; starts with a letter or digit. Stored lowercase. Unique, case-insensitive. |
| `name` | Required. 1–50 characters. For Google sign-ups the app pre-fills it from the Google profile. |
| `home_district_code` | Optional. Existing `districts.code` ([database.md](../database.md#districts)). |
| `interest_category_ids` | Optional, default `[]`. Existing `categories.id` values, no duplicates. Skipping interests is allowed. |

**Effects** (one transaction): insert `profiles` with `id = sub`, `message_permission = everyone`, `friends_visibility = friends`, `last_seen_visibility = everyone`, `created_at = now()`. Insert `user_interests`. Insert the default `notification_settings` rows ([defaults](#notification-settings)).

**Responses:** `201` [Me](objects.md#me). `409 PROFILE_EXISTS`, `409 USERNAME_TAKEN`, `400 VALIDATION_FAILED`.

An unknown `home_district_code` or category id is a `400 VALIDATION_FAILED` with one `custom` issue on `home_district_code` or `interest_category_ids`. The foreign keys and the unique index on `lower(username)` decide these cases and `PROFILE_EXISTS` inside the insert, so concurrent requests can't pass a pre-check together. `username` may be sent in any case; it's stored and returned lowercase.

Username availability is checked here. `409 USERNAME_TAKEN` from `POST /me` adds `suggestion`: a free username built from the one sent, or `null`. The API tries the sent username with 2, 3 and then 4 random digits, five of each, cut so each fits 30 characters (`alvin` → `alvin47`), and returns the first one no profile has. The check runs after the failed insert, outside its transaction, so a concurrent sign-up can still take the suggestion; the next `POST /me` then answers `USERNAME_TAKEN` with a new one.

```json
{
  "statusCode": 409,
  "error": "Conflict",
  "code": "USERNAME_TAKEN",
  "message": "The username is already in use",
  "suggestion": "alvin47"
}
```

The app sends `POST /me` when the user leaves onboarding's name page, which has the name and a username made from it. On `USERNAME_TAKEN` it stays on the page with the suggestion filled in.

## `GET /me`

**Responses:** `200` [Me](objects.md#me). `404 PROFILE_NOT_FOUND` before onboarding.

The badge counts (`unread_notification_count`, `unread_chat_count`, `message_request_count`) make this the call the app repeats on resume and on push receipt.

## `PATCH /me`

Partial update. Every field is optional.

```json
{
  "name": "Alvin W.",
  "username": "alvinw",
  "photo_path": "0c7f…/5a1e….jpg",
  "home_district_code": "36.74.03",
  "message_permission": "friends",
  "friends_visibility": "friends",
  "last_seen_visibility": "friends",
  "interest_category_ids": [1, 2, 4]
}
```

| Field | Rules |
| --- | --- |
| `username`, `name` | As in `POST /me`. |
| `photo_path` | A path in the `avatars` bucket under `{caller id}/`, obtained from [`POST /uploads`](uploads.md) and already uploaded. `null` removes the photo. |
| `home_district_code` | Existing district, or `null`. |
| `message_permission` | `everyone` \| `friends` \| `nobody` |
| `friends_visibility` | `everyone` \| `friends` \| `nobody`: who may open the caller's friends list ([social.md § GET /users/{id}/friends](social.md#get-usersidfriends)). |
| `last_seen_visibility` | `everyone` \| `friends` \| `nobody`: who may see the caller's online status and last seen ([§ Last seen](#last-seen)). |
| `interest_category_ids` | Replaces the whole set. `[]` clears it, so Home sends `popular_nearby` without `recommended`. |

**Effects:** after commit, a replaced or removed avatar object is deleted from Storage.

**Responses:** `200` [Me](objects.md#me). `409 USERNAME_TAKEN`, `400 INVALID_FILE_PATH`, `400 VALIDATION_FAILED`, `502 UPSTREAM_UNAVAILABLE` (the `photo_path` check in Storage). `401 UNAUTHENTICATED` when a `DELETE /me` commits before the update locks the profile row; nothing is written.

`photo_path` must be exactly `{caller id}/{uuid}.{jpg|png|webp}`, the shape `POST /uploads` issues, and the object must exist in `avatars`. Both are checked before the transaction. The old object is removed only after the commit; a failed removal is logged and left to `storage-orphans`.

## Last seen

The header of a direct chat shows "online" or "last seen …" from [ChatRoom](objects.md#chatroom)'s `other_last_seen_at`, as WhatsApp does ([WhatsApp: About last seen and online](https://faq.whatsapp.com/419827870318306)).

**Recording.** Every authenticated request counts as activity, except a suspended user's, which `ProfileGuard` refuses. `ProfileGuard`, which already reads the caller's `profiles` row on every request ([architecture.md § Request lifecycle](../architecture.md#request-lifecycle)), sets `last_seen_at = now()` in the same statement when the stored value is over a minute old, so a user in the app writes the row at most once a minute and there is no extra request. The app calls the API when it returns to the foreground and while it's in use, and never from the background, so `last_seen_at` is the user's last moment in the app to within a minute. The app shows "online" while `other_last_seen_at` is under 2 minutes old. An open chat refreshes its header every minute, so two people in a chat stay online to each other; someone idle on another screen for over 2 minutes reads as "last seen".

**Visibility.** `other_last_seen_at` is the other member's `last_seen_at` only when all of these hold, else `null`:

| Rule | Why |
| --- | --- |
| The room is `direct` | Group and session chats show no status. |
| The other user's `last_seen_visibility` is `everyone`, or `friends` and they're friends with the caller | Their setting. |
| The caller's own `last_seen_visibility` isn't `nobody` | Reciprocal: "If you don't share your last seen, you can't see other contacts' last seen" ([WhatsApp](https://faq.whatsapp.com/419827870318306)). |
| No block either way | A blocked user can't see the blocker's last seen or online ([WhatsApp: About reporting and blocking](https://faq.whatsapp.com/414631957536067)); by the reciprocal rule the blocker doesn't see theirs either. |
| `request_status` is `null` or `accepted` | A pending request shows neither side's activity, as its recipient's `last_read_at` stays hidden ([chats.md § Message requests](chats.md#message-requests)); a declined one never shows it. |
| The other account isn't deleted | `DELETE /me` also clears `last_seen_at`. |

The field is computed for [`GET /chats/{id}`](chats.md#get-chatsid) (and the group-only `POST /chats/{id}/members`, where it's `null`), not for the list: only the open chat's header shows it.

## `DELETE /me`

Deletes the account: Settings › Delete account.

**Effects**, one transaction. The `profiles` row is locked first, `FOR NO KEY UPDATE`. Then each upcoming session the caller is in (`open` or `confirmed`, `start_time` after now, the caller `joined`, as host too, or `pending`) is locked in id order, so two deletions can't deadlock. Nor can a deletion and a request that holds one of those sessions: the foreign key checks of the rows it writes for the user, such as a notification, don't wait for this profile lock. The session's status is checked again under the lock:

1. Sessions the caller hosts are cancelled with `cancel_reason = account_deleted`, exactly as [`POST /sessions/{id}/cancel`](sessions.md#post-sessionsidcancel) does: the session chat is archived with a `cancelled` system message from the caller, pending requests and invitations expire, and joined participants, the former pending requesters and the former pending invitees get `session_cancelled` ("The host cancelled {name}."). Scheduled jobs find the session cancelled and do nothing.
2. In the other sessions, a `joined` participation becomes `left` with the effects of [leave](participation.md#post-sessionsidleave), but without a reason: the `chat_members` row is deleted, a `left_session` system message is inserted, the host gets `participant_left`, and on `split_total` the remaining joined participants get `price_changed` if their share rose. A `pending` request is withdrawn (its row is deleted, as leave does), and nobody is notified. The caller's pending invitations, to any session, become `expired`.
3. Friendships (either side), blocks (either direction), device tokens, notification settings, interests and the caller's own notifications are deleted.
4. The caller's messages stay, so other people's chat history remains readable. `sender` is the anonymised profile, so it reads as `Deleted user` with no photo. Chat memberships other than those of step 2 stay, including the host's membership of the archived chats of step 1. The notifications they caused stay too, with `Deleted user` in place of the name, including a name they had before ([notifications.md § Content templates](../notifications.md#content-templates)).
5. The `profiles` row is anonymised, not deleted, because messages and past sessions reference it: `username` → `deleted-` followed by the first 12 hex digits of the id, `name` → `Deleted user`, `photo_path` → `null`, `last_seen_at` → `null`, `deleted_at` → `now()`. The username check accepts `deleted-…` only with `deleted_at` set ([database.md](../database.md#profiles)). Other columns are left as they are.

The caller's drafts, past sessions and their participations aren't touched: nobody else sees a draft, and the history refers to the anonymised profile.

**Concurrent requests.** A request that adds a row for another user locks that user's profile `FOR SHARE`, which waits for the deletion's lock on the row: [`POST /friends`](social.md#post-friends), [`POST /blocks`](social.md#post-blocks), [`POST /reports`](social.md#post-reports) on a user, a direct or group chat ([`POST /chats`](chats.md#post-chats)), [`POST /chats/{id}/members`](chats.md#post-chatsidmembers), [`POST /sessions/{id}/invitations`](participation.md#post-sessionsidinvitations) and the decision on a join request ([`PATCH /sessions/{id}/participants/{user_id}`](participation.md#patch-sessionsidparticipantsuser_id)). One that waited reads the rows after the commit, so it answers as a request sent after the deletion (`404 NOT_FOUND`, or `403 NOT_FRIENDS` where friends are required: the friendship is gone) and leaves no friend request, block, membership, invitation or spot that the deletion's cleanup couldn't see. The caller's own [`POST /sessions/{id}/join`](participation.md#post-sessionsidjoin) and [`PATCH /invitations/{id}`](participation.md#patch-invitationsid) do the same when they passed `ProfileGuard` before the deletion committed, and answer `401 UNAUTHENTICATED`. They also wait for a suspension, which withdraws the user from their sessions the same way, and answer `403 ACCOUNT_SUSPENDED`. The caller's other requests aren't covered: a session published at that moment can still commit after the deletion.

Steps 1 and 2 are `ParticipantsService.withdrawAccount`, which a report decision also runs for a suspended or banned user, with one difference: their hosted sessions are cancelled as removals (`cancel_reason = 'removed'`, no system message, the host not notified), not with `account_deleted`. A ban runs steps 1 to 5 the same way, and bans the Auth user inside the transaction instead of queuing its soft delete ([social.md § Reviewing reports](social.md#reviewing-reports)).

**The Auth user.** The transaction also queues an [`auth-user-delete`](../jobs.md#auth-user-delete) job, which runs right after the commit and calls `auth.admin.deleteUser(sub, true)`. The second argument soft-deletes the Auth user: the `auth.users` row stays, so the `profiles` foreign key (`on delete cascade`) doesn't remove the anonymised profile, the email and identities are obfuscated, and the user can no longer sign in or refresh ([Supabase: deleteUser](https://supabase.com/docs/reference/javascript/auth-admin-deleteuser)). A failed call is retried for about 12 hours ([jobs.md § Retry policy](../jobs.md#retry-policy)), and the response doesn't wait for it. Until the job has run, normally a moment, during an Auth outage longer, the Auth user is live behind the deleted profile. It can still sign in and refresh, but `ProfileGuard` answers `401 UNAUTHENTICATED` to every token it holds or obtains, and [`POST /accounts/lookup`](#post-accountslookup) still answers `password` or `google` for the email, which leads only to a sign-in the API refuses. After the soft delete the email no longer matches, so the lookup answers `none` and the address can sign up again as a new account.

**After the commit** the caller's avatar is deleted. A failure is logged and the response is still `204`: the object is no longer referenced, so `storage-orphans` removes it ([storage.md](../storage.md#retention-and-cleanup)).

**Responses:** `204`. `401 UNAUTHENTICATED` once the account is deleted, also on a repeated `DELETE /me` and on one that waited for a concurrent deletion's lock on the profile row.

## `PUT /me/device-token`

Registers the device's FCM registration token for push ([notifications.md](../notifications.md#push-fcm)).

```json
{ "token": "fcm-registration-token" }
```

**Effects:** upsert on the unique `token`. If the token belongs to another user (a shared device after sign-out without unregistering), it moves to the caller. Sets `updated_at = now()`.

The app calls this after sign-in, on every app start, and from `FirebaseMessaging.onTokenRefresh` ([FCM: manage tokens](https://firebase.google.com/docs/cloud-messaging/manage-tokens)).

**Responses:** `204`. `400 VALIDATION_FAILED` (`token` missing, empty or over 800 characters).

## `DELETE /me/device-token/{token}`

Removes a token: sign-out has to stop pushes to that device. The app calls it before `supabase.auth.signOut()`.

**Responses:** `204`, also when the token is unknown. Only a token the caller holds is removed; another user's token with the same value stays.

## `POST /me/password-changed`

Records a password change as a `password_changed` notice in the System tab ([notifications.md § Types](../notifications.md#types)) and stops push on the caller's other devices. The password changes in Supabase Auth, and the API never sees the call, so the app calls this endpoint right after `auth.updateUser(UserAttributes(password: …))` succeeds ([architecture.md § Authentication](../../frontend/architecture.md#authentication)). Not in Tabel 3.38: the thesis puts account notices in the System tab, and the API can't observe the change itself.

**Body:** optional.

```json
{ "device_token": "fcm-registration-token" }
```

| `device_token` | The caller's device tokens |
| --- | --- |
| This device's FCM registration token | Every other one is deleted. This one stays if it's registered; the call doesn't register it |
| `null`: this device has no token | All are deleted |
| Left out, or no body | None is deleted |

The app doesn't send a body yet, so its calls only add the notice.

**Effects:** one transaction inserts one `password_changed` notification for the caller, "You're signed out on your other devices.", with `session_id` and `actor_id` `null`. It is feed-only: no push. Supabase Auth revokes the user's other sessions when the password changes ([`User.UpdatePassword`](https://github.com/supabase/auth/blob/master/internal/models/user.go)). Their access tokens stay valid until they expire, then those devices are signed out, so the notice is in practice read on the device that made the change. Each call adds a notice; a repeated call isn't deduplicated.

With `device_token`, the same transaction deletes the other device tokens as in the table.

**Responses:** `204`. `400 VALIDATION_FAILED` (`device_token` empty or over 800 characters, or an unknown field).

## Notification settings

Table `notification_settings`: one row per type the user can toggle. Each toggle controls push for that type ([notifications.md](../notifications.md#channels)); Tikum sends no email notifications.

| `type` | Default |
| --- | --- |
| `session_updates` | on |
| `reminders` | on |
| `invitations` (session invitations and friend requests) | on |
| `messages` | on |
| `recommendations` | off |

The defaults are a proposal ([open item](../../README.md#open-items)).

### `GET /me/notification-settings`

```json
{
  "items": [
    { "type": "session_updates", "is_enabled": true },
    { "type": "reminders", "is_enabled": true },
    { "type": "invitations", "is_enabled": true },
    { "type": "messages", "is_enabled": true },
    { "type": "recommendations", "is_enabled": false }
  ]
}
```

Always returns all 5 types.

### `PUT /me/notification-settings`

Sets the listed types. Types that aren't listed keep their value, so one toggle sends one item.

```json
{ "items": [{ "type": "reminders", "is_enabled": false }] }
```

**Responses:** `200` with the full list as in `GET`. `400 VALIDATION_FAILED` for an unknown `type` or key (`channel` included), or a type listed twice.

## `GET /me/sessions`

The Sessions tab: one list grouped by date, with past dates above and upcoming below, anchored at today ([app-structure.md § Sessions tab](../../frontend/app-structure.md#sessions-tab)). Also the drafts sheet ([app-structure.md § Drafts](../../frontend/app-structure.md#drafts)).

**Query**

| Param | Values | Notes |
| --- | --- | --- |
| `scope` | `upcoming` (default) \| `past` \| `drafts` | |
| `cursor`, `limit` | | [Cursor pagination](conventions.md#collections-and-pagination). |
| `lat`, `lng` | | Optional, for `distance_km`. |

| Scope | Includes | Order |
| --- | --- | --- |
| `upcoming` | Non-draft sessions the caller hosts, plus sessions they joined or have a `pending` request for, with `start_time ≥` start of today in `Asia/Jakarta`. Today's ongoing and ended sessions are included. | `start_time` ascending |
| `past` | The same set with `start_time <` start of today. Includes `cancelled`, `rescheduled` and `finished` sessions the caller was in when it happened. | `start_time` descending |
| `drafts` | The caller's drafts. A draft whose `start_time` has passed is returned with `start_time`, `end_time` and `confirmation_deadline` set to `null`. | `updated_at` descending |

Sessions they left, and those whose request was rejected or expired, are excluded. A block with the host doesn't hide a session the caller has joined ([sessions.md § Visibility](sessions.md#visibility)), and it ends the caller's `pending` requests to that host ([social.md § POST /blocks](social.md#post-blocks)), so no session here is hidden by a block. Ties in the sort key are ordered by `id`, which the cursor carries with the key (microsecond precision), so pages never skip or repeat a session.

**Responses:** `200 { "items": Session[], "next_cursor": string | null }`.

The app loads every page of both scopes, `upcoming` and then `past`, into one list kept on the device (`mySessionsProvider`), and shows it in a `CustomScrollView` with a `center` key: it opens at the upcoming sessions, and the past ones are above them. Row notes like "Rescheduled to Sun 16 Nov" and "Cancelled · under minimum" come from `status`, `rescheduled_to` and `cancel_reason`.
