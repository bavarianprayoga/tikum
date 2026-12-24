# People, friends and safety

User search, profiles, friendships, blocks and reports. Thesis: Fungsi 8 (pelaporan, blokir), Fungsi 12 (Pertemanan). Screens: [app-structure.md § Profile and friends](../../frontend/app-structure.md#profile-and-friends).

**Implementation status.** User search, suggestions, profiles and friendships are implemented: `GET /users`, `GET /users/{id}` and its `/friends` and `/sessions` lists in `api/src/users/`, `/friends` and `GET /users/suggestions` in `api/src/friends/` ([architecture.md § Module layout](../architecture.md#module-layout)). Blocks and reports (`/blocks`, `/reports`) are implemented in `api/src/safety/`, and the notification feed hides blocked actors (below). Home and session search leave out sessions hidden with `hide_session` ([sessions.md](sessions.md#get-home)). Friend notifications are created like the session ones, and the pushed types are sent by FCM ([notifications.md § How a notification is created](../notifications.md#how-a-notification-is-created), [§ Push (FCM)](../notifications.md#push-fcm)).

## Blocks apply everywhere

If either user blocked the other:

- each one's profile answers `404 NOT_FOUND` to the other, except that the blocker can still open the blocked user's profile (`relationship: "blocked"`) to unblock them,
- they are excluded from each other's user search, suggestions, Home and session search,
- starting a direct chat between them is refused (`403 MESSAGE_NOT_ALLOWED`). In their existing direct room the blocker can't send, while the blocked user's messages, reactions and typing silently never reach the blocker, and neither sees the other's read receipts or last seen, as on WhatsApp. Existing rooms stay listed and readable for both, except that a pending message request from the blocked user leaves the blocker's Requests ([chats.md § Blocks](chats.md#blocks)),
- friend requests between them are refused (`404 NOT_FOUND`),
- notifications whose actor is the other user are left out of the caller's feed ([notifications.md § GET /notifications](notifications.md#get-notifications)): its items, `unread_counts`, Me's `unread_notification_count`, `PATCH /notifications/{id}` (`404 NOT_FOUND`) and `POST /notifications/read` (which leaves them unread). The rows are kept, so unblocking brings them back.

Existing shared sessions are unaffected: both stay participants, the session chat stays shared, and a `joined` participant still sees the session the other one hosts ([sessions.md § Visibility](sessions.md#visibility)). The host's notifications about it are still left out of their feed (above), and aren't pushed ([notifications.md § Delivery](../notifications.md#delivery)).

## `GET /users`

Search by name or username for Add friends.

| Param | Notes |
| --- | --- |
| `q` | Required, trimmed, ≥ 2 characters after one leading `@` is removed. Matches a `username` prefix or `name` containing `q`, case-insensitive. `%` and `_` match themselves. |
| `cursor`, `limit` | [Cursor pagination](conventions.md#collections-and-pagination). |

Username prefix matches come first, by `username`, then the other name matches, by `name` and then id. A user matching both ways is listed once, among the username matches; the cursor carries the group. The caller, deleted accounts and users blocked either way are excluded. `mutual_friends_count`: users with an accepted friendship with both the caller and the result. `friendship_id`: the friendship or request between them, to accept, cancel or end it, or `null`.

**Responses:** `200 { "items": (ProfileSummary & { "mutual_friends_count": integer, "friendship_id": uuid? })[], "next_cursor": … }`.

## `GET /users/suggestions`

"People from your sessions": users who were `joined` in the same sessions as the caller (as host or participant), who aren't friends, have no pending request with the caller in either direction, and aren't blocked either way. People a user did a session with are the most likely new friends, and listing them saves asking for usernames.

| Param | Notes |
| --- | --- |
| `limit` | Default 20, maximum 50. No cursor. |

Only `joined` participations count, on both sides, in sessions of any status but `cancelled` (people from a cancelled session never met) and `rescheduled` (it's held as its replacement, which counts by itself); the host's own participation is `joined`. Deleted accounts are excluded. Ordered by the number of shared sessions, then the most recent shared session's `start_time`, then user id. `last_shared_session` is that most recent shared session, by `start_time`.

```json
{
  "items": [
    {
      "user": { "id": "…", "username": "andre.padel", "name": "Andre", "photo_path": null, "photo_url": null, "relationship": "none", "is_friend": false },
      "shared_session_count": 2,
      "last_shared_session": { "id": "…", "name": "Padel Fun Match", "status": "finished", "category": { "id": 1, "name": "Sports", "slug": "sports" }, "custom_category": null, "start_time": "…", "end_time": "…", "place_name": "Padel Point", "area": { "id": 1520, "name": "Pondok Karya", "district": "Pondok Aren", "district_code": "36.74.03", "city": "Tangerang Selatan", "city_label": "South Tangerang" }, "cover_photo_url": null }
    }
  ]
}
```

## `GET /users/{id}`

Another user's profile with their attendance record (Fungsi 12, Tabel 3.38 "beserta catatan kehadirannya"). `GET /users/{caller id}` returns the same shape for the caller.

**Responses:** `200` [Profile](objects.md#profile). `404 NOT_FOUND` when there's no such user, the account is deleted, or the user blocked the caller. A user the caller blocked reads with `relationship: "blocked"` and an empty `hosting_soon` and `mutual_friends` (the block hides their sessions and friends). For the caller's own id, `friendship` is `null`, `is_blocked` `false`, `mutual_friends_count` `0` and `mutual_friends` empty.

Added, not in the thesis: `mutual_friends` names up to 3 of the people behind `mutual_friends_count`, so the profile can say who ("Friends with Ana, Bo and 2 others"), as Instagram's "Followed by" does. They're the caller's own friends, so they show whatever the user's `friends_visibility`, which decides only who may open the full list ([below](#get-usersidfriends)).

The profile's stats open the two lists below: `attended_count` and `hosted_count` open `GET /users/{id}/sessions`, and `friends_count` opens `GET /users/{id}/friends` when `can_see_friends` is `true`.

## `GET /users/{id}/friends`

Added, not in the thesis: the friends count on a profile opens the list behind it. Its owner chooses who may open it with `friends_visibility` ([`PATCH /me`](me.md#patch-me)): `friends` (their friends only, the default), `everyone` or `nobody`. Everyone always sees `friends_count`.

| Param | Notes |
| --- | --- |
| `q` | Optional name or username filter, with the rules and matching of [`GET /users`](#get-users) (≥ 2 characters without a leading `@`). |
| `cursor`, `limit` | [Cursor pagination](conventions.md#collections-and-pagination). |

The user's accepted friends with a live profile, without users blocked either way with the caller, so the list can be shorter than `friends_count`. The caller comes first (when they're on the list), then the caller's own friends (mutual friends), then the others, each group by `name`, then id; the cursor carries the group. `mutual_friends_count` as on [`GET /users`](#get-users), `0` for the caller.

Who may open it (`canSeeFriends` in `users/domain/profile.ts`): the owner always; anyone else by `friends_visibility`, the same table as `message_permission` ([chats.md § Message requests](chats.md#message-requests)), so never across a block. Profile's `can_see_friends` gives that answer, so the app knows whether the friends stat opens: `false` for a user the caller blocked, who lists nothing here, like their `hosting_soon` and `GET /users/{id}/sessions`.

**Responses:** `200 { "items": (ProfileSummary & { "mutual_friends_count": integer })[], "next_cursor": … }`. `403 FRIENDS_HIDDEN` when `friends_visibility` shuts the caller out. `404 NOT_FOUND` as [`GET /users/{id}`](#get-usersid).

## `GET /users/{id}/sessions`

Added, not in the thesis: the profile's `attended_count` and `hosted_count` open the sessions behind them (Fungsi 12, the attendance record).

| Param | Values | Notes |
| --- | --- | --- |
| `role` | `attended` \| `hosted` | Required. |
| `cursor`, `limit` | | [Cursor pagination](conventions.md#collections-and-pagination). |

| Role | Includes |
| --- | --- |
| `attended` | Sessions of other hosts that went ahead (`confirmed` or `finished`) where the user's participation has `attended = true`: the sessions `attended_count` counts. |
| `hosted` | `finished` sessions the user hosts: the sessions `hosted_count` counts. |

Newest first (`start_time` descending, then id). Each session as the caller may see it ([sessions.md § Visibility](sessions.md#visibility)), so one whose host and the caller blocked each other is left out, unless the caller is `joined` in it, and the list can be shorter than the count. A user the caller blocked lists nothing, like their `hosting_soon`. A `friend_only` session is listed only to its host, the host's friends and the user themself, the audience discovery gives it ([sessions.md § GET /home](sessions.md#get-home)), so it's another way the list can be shorter than the count. `friends_visibility` covers the friends list only. `distance_km` is from the caller's home district: the sessions are past, so there's no `lat`/`lng`.

**Responses:** `200 { "items": Session[], "next_cursor": … }` ([Session](objects.md#session)), the shape of [`GET /me/sessions`](me.md#get-mesessions). `400 VALIDATION_FAILED` without a known `role`. `404 NOT_FOUND` as [`GET /users/{id}`](#get-usersid).

## `GET /friends`

| Param | Values | Contents |
| --- | --- | --- |
| `status` | `accepted` (default) | Friends, each with `next_session`. Ordered by name, then the friendship's id. |
| | `incoming` | Friend requests to the caller, newest first (Social → Friends and the Friends page "Friend requests", Notifications Friends tab). |
| | `outgoing` | Requests the caller sent, newest first (Social → Friends and the Friends page "Sent requests", "Requested" in Add friends). |
| `q` | | Optional name or username filter, for `accepted`, with the same rules and matching as [`GET /users`](#get-users) (≥ 2 characters without a leading `@`). Ignored for the request lists. |
| `cursor`, `limit` | | [Cursor pagination](conventions.md#collections-and-pagination). A cursor of one `status` is `400 VALIDATION_FAILED` on another. |

`next_session` is the friend's soonest `open` or `confirmed` session with `start_time` after now that they host or have joined, and that the caller may see ([sessions.md § Visibility](sessions.md#visibility)), else `null`. A `friend_only` session counts only when the caller is its host or the host's friend. Block rules need no filter here: a block deletes the friendship ([`POST /blocks`](#post-blocks)).

**Responses:** `200 { "items": Friendship[], "next_cursor": … }` ([Friendship](objects.md#friendship)).

## `POST /friends`

Sends a friend request. Friendship is mutual, because it unlocks `friend_only` sessions, invitations and direct messages without a request.

```json
{ "user_id": "…" }
```

| Situation | Result |
| --- | --- |
| No friendship yet | `201` Friendship (`pending`, `outgoing`). The addressee gets `friend_request`, at most once every 24 hours from the same caller. |
| The caller already sent one | `200` with the existing request. |
| The other user already sent one to the caller | That request is accepted, with the effects of [`PATCH /friends/{id}`](#patch-friendsid): `200` Friendship (`accepted`). The other user gets `friend_accepted`. |
| Already friends | `409 ALREADY_FRIENDS` |
| Self, unknown or deleted user, or a block either way | `400 VALIDATION_FAILED` (self) / `404 NOT_FOUND` |

The transaction starts with the pair lock ([`POST /blocks`](#post-blocks)), so a block of the pair can't commit between the block check and the insert, and requests sent both ways at the same moment run one after the other and end in one accepted friendship. The insert still does nothing on the pair's unique index (one row per pair, [database.md § friendships](../database.md#friendships)), and the existing row is then locked (`FOR UPDATE`) and decided by the table above. Notifications are created only when the row changed, so a retry creates none ([conventions.md § Idempotency](conventions.md#idempotency-and-retries)).

A cancelled or declined request leaves no row, so the caller can send another. When their last `friend_request` to the addressee is under 24 hours old, the new request creates no notification and no push. The earlier one works for it: `needs_action` and `refs` are read from the current friendship ([notifications.md § GET /notifications](notifications.md#get-notifications)).

## `PATCH /friends/{id}`

Accepts a request. Only the addressee may do this (`404 NOT_FOUND` for anyone else).

```json
{ "status": "accepted" }
```

`accepted` is the only value; anything else is `400 VALIDATION_FAILED`.

**Effects:** `status = accepted`. The requester gets `friend_accepted`. A message request between the two, `pending` or `declined`, becomes a normal chat ([chats.md § Message requests](chats.md#message-requests)).

The transaction takes the pair lock ([`POST /blocks`](#post-blocks)) before the friendship's row, so a direct chat that either of them starts at the same moment is opened too when it commits first, and starts between friends otherwise.

**Responses:** `200` Friendship (without `next_session`). `409 REQUEST_NOT_PENDING` when already accepted.

## `DELETE /friends/{id}`

Declines (addressee), cancels (requester) or unfriends (either). The row is deleted. Nobody is notified.

| Param | Notes |
| --- | --- |
| `status` | Optional, only `pending`: decline or cancel, but don't unfriend. If the request was accepted meanwhile, the friendship stays and the answer is `409 REQUEST_NOT_PENDING`. The app sends it for Decline and Cancel. Without it, the row is deleted whatever its status. |

Unfriending doesn't change existing sessions or chats. Future direct messages follow `message_permission`, and the user loses access to the other's `friend_only` sessions they haven't joined: `pending` and `declined` invitations to the `open` and `confirmed` `friend_only` sessions one of them hosts, for the other, become `expired`. Invitations to other sessions stay.

The transaction takes the pair lock ([`POST /blocks`](#post-blocks)), then locks those sessions in id order, then the friendship. An invitation being sent or accepted locks its session first, so it either commits before the invitations expire or sees that the friendship is gone (`403 NOT_FRIENDS`).

**Responses:** `204`. `404 NOT_FOUND` when the caller isn't the requester or the addressee. `409 REQUEST_NOT_PENDING` with `status=pending` when they're already friends.

## `GET /blocks`

Blocked users, for Settings.

| Param | Notes |
| --- | --- |
| `cursor`, `limit` | [Cursor pagination](conventions.md#collections-and-pagination). Newest first: the block's `created_at` descending, then its id, with a keyset cursor on both. |

A deleted account's blocks are deleted with it, both ways ([me.md § DELETE /me](me.md#delete-me)), so it never appears here.

**Responses:** `200 { "items": [{ "user": ProfileSummary, "created_at": timestamp }], "next_cursor": … }`.

## `POST /blocks`

```json
{ "user_id": "…" }
```

**Effects**, one transaction:

1. Insert the block (unique per pair and direction, [database.md § blocks](../database.md#blocks)). A user the caller blocked may block the caller back.
2. Delete any friendship between the two, `pending` or `accepted`.
3. Lock the `open` and `confirmed` sessions either of them hosts, in id order (lock order session → participations, [conventions.md § Concurrency](conventions.md#concurrency)). Joining, inviting, approving a request and accepting an invitation lock their session first, so one in progress commits before steps 4 and 5 read, and one that waited for the lock sees the block: the join answers `404 NOT_FOUND`, the invitation `403 NOT_FRIENDS` (the friendship is gone). Locking only the sessions with a `pending` row between the two would miss a request or invitation not yet committed.
4. Expire `pending` and `declined` invitations between them: to sessions one of them hosts, for the other. A declined invitation can still be accepted ([participation.md § PATCH /invitations/{id}](participation.md#patch-invitationsid)), so it would come back with an unblock.
5. Reject the blocked user's `pending` requests for the caller's sessions, and withdraw the caller's `pending` requests for the blocked user's sessions (the row is deleted, as [leave](participation.md#post-sessionsidleave) does).

`joined` participations and session chats are unaffected, and a `joined` participant keeps seeing the session, so they can still leave it ([§ Blocks apply everywhere](#blocks-apply-everywhere), [sessions.md § Visibility](sessions.md#visibility)). Blocking is silent: nobody is notified of the block or of anything it removes. When the caller had already blocked the user, nothing runs and the existing block is returned.

The transaction starts with the pair lock, `pg_advisory_xact_lock` on the sorted pair of user ids ([database.md § chat_rooms](../database.md#chat_rooms)), which [`POST /friends`](#post-friends), [`PATCH /friends/{id}`](#patch-friendsid) and [`DELETE /friends/{id}`](#delete-friendsid) also take. A friend request and a block of the same pair therefore run one after the other, and no friendship is left next to a block.

**Responses:** `201 { "user": ProfileSummary, "created_at": … }`, or `200` with the existing block when already blocked. `400 VALIDATION_FAILED` for the caller's own id or a malformed one. `404 NOT_FOUND` when there's no such user or the account is deleted.

## `DELETE /blocks/{user_id}`

Deletes the caller's block of the user. The other user's block of the caller, if any, stays.

**Responses:** `204`, also when not blocked. Nothing removed by the block comes back. `400 VALIDATION_FAILED` for a malformed id.

## `POST /reports`

Reports a message, a session or a user (Fungsi 8). Exactly one target, enforced by the table's check constraint (thesis note under Tabel 3.32).

```json
{
  "session_id": "…",
  "reason": "misleading_or_fake",
  "details": "The venue doesn't exist.",
  "hide_session": true
}
```

| Field | Rules |
| --- | --- |
| `message_id` \| `session_id` \| `user_id` | Exactly one. The target must be visible to the caller (below). A message must not be sent by the caller, a session must not be hosted by the caller (drafts included), and a user must not be the caller: `400 VALIDATION_FAILED` on the target field. |
| `reason` | One of the codes below for the target type. |
| `details` | Optional, ≤ 500 characters ("Details (optional)"). |
| `hide_session` | Session reports only, default `false`. Hides the session from the caller's Home and search, whatever the report's `status`. The session can still be opened by id. |
| `block_user` | User reports only, default `false`. Also blocks the user ("Also block …"), in the same transaction as [`POST /blocks`](#post-blocks). |

| Target | `reason` codes (labels from the report sheet) |
| --- | --- |
| Session | `misleading_or_fake`, `spam_or_advertising`, `unsafe_or_illegal`, `wrong_category`, `something_else` |
| User (including a host) | `no_show`, `asked_for_more_than_listed_fee`, `harassment_or_unsafe_behaviour`, `misleading_session_details`, `something_else` |
| Message | `sexual_or_violent_content`, `spam_or_scam`, `harassment_or_unsafe_behaviour`, `asks_for_personal_or_payment_details`, `something_else` |

| Target | Visible when |
| --- | --- |
| Session | [sessions.md § Visibility](sessions.md#visibility): not someone else's draft, and no block either way with the host unless the caller is `joined` in it. |
| User | As on [`GET /users/{id}`](#get-usersid): a profile that isn't deleted and whose user hasn't blocked the caller. A user the caller blocked can be reported. |
| Message | A `text` message that isn't unsent, in a room where the caller has a `chat_members` row. A system line or an unsent message answers `404` like an invisible one: neither carries content to report. |

The target is looked up first, so a target the caller can't see answers `404` before `reason` is checked against it.

**Effects:** insert `reports` with `status = pending`. A message's report also keeps the message's text as it is then in `message_content`, so a later edit or unsend doesn't change what the team reviews. WhatsApp does the same: a report sends it the last messages as they are when reported ([WhatsApp: About reporting and blocking](https://faq.whatsapp.com/414631957536067)). Photos and videos aren't kept: unsending deletes them ([storage.md](../storage.md)). A second report of the same target by the same reporter while the first is `pending` returns the existing report with `200`: the new `reason` and `details` are ignored, and `hide_session: true` still hides the session. No unique index can express "one pending report per target", so the check and the insert run under a transaction-level advisory lock on the reporter and the target. Once the report is `reviewed`, the target can be reported again. With `block_user`, the effects of [`POST /blocks`](#post-blocks) run in the same transaction, under the pair lock, also on a repeat report; they do nothing when the user is already blocked. Reports are reviewed outside the API ([Reviewing reports](#reviewing-reports)).

**Responses:** `201 { "id": uuid, "status": "pending", "created_at": timestamp }`, or `200` with the existing report. `400 VALIDATION_FAILED` for the field rules above. `404 NOT_FOUND` when the target doesn't exist or isn't visible.

### Reviewing reports

Tikum has no admin role, no moderation panel and no endpoint that changes a report: reports are recorded, and the development team reviews them with the developer commands of `src/cli.ts` ([README.md § Developer commands](../../../README.md#developer-commands)).

| Command | Effects |
| --- | --- |
| `list-reports` | Pending reports, oldest first, one line each: id, created date, target type and id, `reason`, the number of pending reports on the same target, the offender's username (or `deleted`), their strikes and, while they're suspended, `suspended_until`. "No pending reports." when there are none. |
| `show-report <report_id>` | The report (reporter, `reason`, `details`, dates, `status`, the decision and when it was made, `hide_session`), its target (a message's text when reported, from `message_content`, and now, or "unsent"; attachment count, sender, room and `sent_at`; a session's name, host, start, status and place; a user's name and username) and the offender (username, strikes, `suspended_until` while they're suspended, whether deleted, and their earlier reports with decisions and dates). Line breaks, control characters and text direction overrides in what users wrote print as codes (`\u000a`), so a report can't add lines to the output or control the reviewer's terminal. `not_found` and exit code 1 for an unknown id. |
| `review-report <report_id> <decision>` | Closes the report and every other `pending` report on the same target, and applies the decision (below). |
| `unsuspend-user <user_id>` | Sets `suspended_until = null` when the user is suspended. Prints `unsuspended` or `not_suspended`. Sessions, device tokens and strikes aren't restored. |

The **offender** of a report is the user it holds against: the reported user, a message's sender, or a session's host. It's stored with the report when it's filed (`reports.offender_id`).

#### `review-report`

`decision` is `none`, `warn`, `suspend <days>` (an integer from 1 to 365) or `ban`. Missing or invalid arguments print the usage and exit with 1. An unknown id prints `not_found` (exit code 1). A report that is already `reviewed` prints `already_reviewed` and changes nothing. Otherwise the command prints `reviewed` with the number of reports it closed. Everything below runs in one transaction.

1. **Closing.** The `pending` reports on the same target are locked in id order, so two reviews of one target can't deadlock. The review adds one [`moderation_decisions`](../database.md#moderation_decisions) row, and each report gets `status = reviewed` and its `decision_id`. Every reporter whose account isn't deleted gets `report_reviewed` ("We've reviewed your report.", System tab, no push; [notifications.md § Types](../notifications.md#types)), one per reporter: a reporter has at most one pending report per target ([`POST /reports`](#post-reports)). A deleted reporter gets none: deleting the account deleted their notifications.
2. **`none`** stops here.
3. **Removal**, for `warn`, `suspend` and `ban`:
   - A message is emptied as by the sender's own unsend ([chats.md § DELETE /chats/{id}/messages/{message_id}](chats.md#delete-chatsidmessagesmessage_id)), whoever sent it, in an archived room too: nothing the sender wrote stays, the attachments' Storage objects are deleted after the commit, and a pin of it is cleared. It also gets `is_removed`, so chats say "Message removed by Tikum" instead of showing the sender as having unsent it. `show-report` prints it as "removed". An unsent message is skipped; the report's `message_content` keeps the text the reporter saw.
   - A session that is `open` or `confirmed` and before its start is cancelled as a **removal**: `cancel_reason = 'removed'`; pending requests and invitations expire and the session chat is archived, as for any cancellation, without a system message, because there is no actor ([chats.md § System messages](chats.md#system-messages)). The joined participants, the former pending requesters and the former pending invitees get `session_cancelled` ("Tikum removed {name}.", `actor_id` `null`). The host doesn't: the decision is their notice. Any other session is skipped.
   - A user report has nothing to remove.
4. **Strike.** The decision row has `is_strike = true`. An offender's strikes are the number of those rows.
5. **`warn`:** the offender gets `account_warning` (System tab, no push, `session_id` and `actor_id` `null`). Its text names the target and the given report's `reason` (table below): "We removed your message for {reason}.", "We removed {session name} for {reason}." or "You were reported for {reason}.".
6. **`suspend <days>`:** `suspended_until = now() + days`, on the profile and on the decision, which keeps it when the suspension ends early or a later one replaces it. The offender's device tokens are deleted, so no push reaches them while they're suspended; the app registers its token again after the next sign-in. The offender is withdrawn from their upcoming sessions as [`DELETE /me`](me.md#delete-me) steps 1 and 2 withdraw a deleted account, except that the sessions they host are cancelled as removals (step 3), not with `account_deleted`. No `account_warning`: a suspended user can't read the feed, and the app's suspension screen is the notice. Until `suspended_until` passes, `ProfileGuard` answers `403 ACCOUNT_SUSPENDED` with `suspended_until` to every guarded route ([conventions.md § Error codes](conventions.md#error-codes)), and Realtime sends them no messages and refuses their typing ([realtime.md § Authorization](../realtime.md#authorization)). Nothing clears the column when it passes: a past value means the suspension is over.
7. **`ban`:** what `DELETE /me` does to the account ([me.md § DELETE /me](me.md#delete-me)): the withdrawal of step 6, with hosted sessions cancelled as removals; the social rows, device tokens, settings, interests and notifications deleted; the profile anonymised with `deleted_at`; the avatar removed after the commit. The Auth user is **banned** instead of soft-deleted: a soft delete obfuscates the email and the identities, so the same email or Google account could sign up again. `AuthAdmin.banUser` calls `auth.admin.updateUserById(id, { ban_duration: '876000h' })`, about 100 years, and Supabase Auth refuses sign-in and token refresh for a banned user ([Supabase: updateUserById](https://supabase.com/docs/reference/javascript/auth-admin-updateuserbyid)). The call runs inside the transaction, once the reports and the offender's profile are locked and before anything is written: a review that finds the report closed by another one bans nobody. When the call fails, the command exits with 1 and nothing in the database has changed, but after a timeout Auth may have banned the user: run `ban` again, which finishes the review. The offender's profile is locked `FOR NO KEY UPDATE` during the call, so requests that only reference the profile (joining the offender's session, a report) don't wait for it. When the transaction fails after it, a rerun bans again, which changes nothing, and repeats the rest. The transaction waits on Auth for 10 s at most, and only this command does that.

When the offender's account is already deleted, the reports are closed and the content removed, but there is no strike (`is_strike = false`), notice, suspension or ban, and the command prints a note saying so.

| `reason` | `{reason}` in `account_warning` |
| --- | --- |
| `sexual_or_violent_content` | sexual or violent content |
| `spam_or_scam` | spam or scams |
| `harassment_or_unsafe_behaviour` | harassment or unsafe behaviour |
| `asks_for_personal_or_payment_details` | asking for personal or payment details |
| `misleading_or_fake` | misleading or fake details |
| `spam_or_advertising` | spam or advertising |
| `unsafe_or_illegal` | unsafe or illegal activity |
| `wrong_category` | using the wrong category |
| `no_show` | not showing up |
| `asked_for_more_than_listed_fee` | asking for more than the listed fee |
| `misleading_session_details` | misleading session details |
| `something_else` | breaking our guidelines |

#### Moderation policy

The team follows a three-strike ladder. It decides each case itself, with the offender's strikes from `list-reports` or `show-report`: nothing escalates automatically, and strikes don't expire.

| Decision | When |
| --- | --- |
| `none` | Not a violation. `no_show`: the host's attendance record already shows absences ([participation.md § PUT /sessions/{id}/attendance](participation.md#put-sessionsidattendance)). `wrong_category`. |
| `warn` (a strike) | Spam or advertising, misleading or fake sessions, asking for personal or payment details, asking for more than the listed fee. Fee disputes get only a warning because payment happens outside Tikum. |
| `suspend 7` | Harassment or unsafe behaviour, sexual or violent content, unsafe or illegal activity, or a second strike. |
| `ban` | Threats, a scam that took money, anything involving minors, or a strike after a suspension. |
