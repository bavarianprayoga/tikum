# People, friends and safety

User search, profiles, friendships, blocks and reports. Thesis: Fungsi 8 (pelaporan, blokir), Fungsi 12 (Pertemanan); design decisions 10 and 17.

**Implementation status.** User search, suggestions, profiles and friendships are implemented: `GET /users` and `GET /users/{id}` in `api/src/users/`, `/friends` and `GET /users/suggestions` in `api/src/friends/` ([architecture.md § Module layout](../architecture.md#module-layout)). They apply the block rules below by reading `blocks`. Blocks and reports (`/blocks`, `/reports`) and hiding blocked actors in the notification feed come in the next change. Friend notifications are created as rows only, like the session ones ([notifications.md § How a notification is created](../notifications.md#how-a-notification-is-created)).

## Blocks apply everywhere

If either user blocked the other:

- each one's profile answers `404 NOT_FOUND` to the other, except that the blocker can still open the blocked user's profile (`is_blocked: true`) to unblock them,
- they are excluded from each other's user search, suggestions, Home and session search,
- direct messages between them are refused (`403 MESSAGE_NOT_ALLOWED`),
- friend requests between them are refused (`404 NOT_FOUND`).

Existing shared sessions are unaffected: both stay participants, and the session chat stays shared.

## `GET /users`

Search by name or username for Add friends. Added: design decision 17.

| Param | Notes |
| --- | --- |
| `q` | Required, trimmed, ≥ 2 characters after one leading `@` is removed. Matches a `username` prefix or `name` containing `q`, case-insensitive. `%` and `_` match themselves. |
| `cursor`, `limit` | [Cursor pagination](conventions.md#collections-and-pagination). |

Username prefix matches come first, by `username`, then the other name matches, by `name` and then id. A user matching both ways is listed once, among the username matches; the cursor carries the group. The caller, deleted accounts and users blocked either way are excluded. `mutual_friends_count`: users with an accepted friendship with both the caller and the result.

**Responses:** `200 { "items": (ProfileSummary & { "mutual_friends_count": integer })[], "next_cursor": … }`.

## `GET /users/suggestions`

"People from your sessions": users who were `joined` in the same sessions as the caller (as host or participant), who aren't friends, have no pending request with the caller in either direction, and aren't blocked either way. Added: design decision 17.

| Param | Notes |
| --- | --- |
| `limit` | Default 20, maximum 50. No cursor. |

Only `joined` participations count, on both sides, in sessions of any status but `cancelled` (people from a cancelled session never met); the host's own participation is `joined`. Deleted accounts are excluded. Ordered by the number of shared sessions, then the most recent shared session's `start_time`, then user id. `last_shared_session` is that most recent shared session, by `start_time`.

```json
{
  "items": [
    {
      "user": { "id": "…", "username": "andre.padel", "name": "Andre", "photo_path": null, "photo_url": null, "is_friend": false },
      "shared_session_count": 2,
      "last_shared_session": { "id": "…", "name": "Padel Fun Match", "status": "finished", "category": { "id": 1, "name": "Sports", "slug": "sports" }, "custom_category": null, "start_time": "…", "end_time": "…", "place_name": "Padel Point", "area": { "id": 1520, "name": "Pondok Karya", "district": "Pondok Aren", "district_code": "36.74.03", "city": "Tangerang Selatan", "city_label": "South Tangerang" }, "cover_photo_url": null }
    }
  ]
}
```

## `GET /users/{id}`

Another user's profile with their attendance record (Fungsi 12, Tabel 3.36 "beserta catatan kehadirannya"). `GET /users/{caller id}` returns the same shape for the caller.

**Responses:** `200` [Profile](objects.md#profile). `404 NOT_FOUND` when there's no such user, the account is deleted, or the user blocked the caller. A user the caller blocked reads with `is_blocked: true` and an empty `hosting_soon` (the block hides their sessions). For the caller's own id, `friendship` is `null`, `is_blocked` `false` and `mutual_friends_count` `0`.

## `GET /friends`

| Param | Values | Contents |
| --- | --- | --- |
| `status` | `accepted` (default) | Friends, each with `next_session`. Ordered by name, then the friendship's id. |
| | `incoming` | Friend requests to the caller, newest first (Friends page "Friend requests", Notifications Friends tab). |
| | `outgoing` | Requests the caller sent, newest first. |
| `q` | | Optional name or username filter, for `accepted`, with the same rules and matching as [`GET /users`](#get-users) (≥ 2 characters without a leading `@`). Ignored for the request lists. |
| `cursor`, `limit` | | [Cursor pagination](conventions.md#collections-and-pagination). A cursor of one `status` is `400 VALIDATION_FAILED` on another. |

`next_session` is the friend's soonest `open` or `confirmed` session with `start_time` after now that they host or have joined, and that the caller may see ([sessions.md § Visibility](sessions.md#visibility)), else `null`. Block rules need no filter here: a block deletes the friendship ([`POST /blocks`](#post-blocks)).

**Responses:** `200 { "items": Friendship[], "next_cursor": … }` ([Friendship](objects.md#friendship)).

## `POST /friends`

Sends a friend request (design decision 17).

```json
{ "user_id": "…" }
```

| Situation | Result |
| --- | --- |
| No friendship yet | `201` Friendship (`pending`, `outgoing`). The addressee gets `friend_request`. |
| The caller already sent one | `200` with the existing request. |
| The other user already sent one to the caller | That request is accepted: `200` Friendship (`accepted`). The other user gets `friend_accepted`. |
| Already friends | `409 ALREADY_FRIENDS` |
| Self, unknown or deleted user, or a block either way | `400 VALIDATION_FAILED` (self) / `404 NOT_FOUND` |

Requests sent both ways at the same moment end in one accepted friendship: the insert waits on the pair's unique index (one row per pair, [database.md § friendships](../database.md#friendships)) for the other transaction, does nothing when that one committed, and the existing row is then locked (`FOR UPDATE`) and decided by the table above. Notifications are created only when the row changed, so a retry creates none ([conventions.md § Idempotency](conventions.md#idempotency-and-retries)).

## `PATCH /friends/{id}`

Accepts a request. Only the addressee may do this (`404 NOT_FOUND` for anyone else).

```json
{ "status": "accepted" }
```

`accepted` is the only value; anything else is `400 VALIDATION_FAILED`.

**Effects:** `status = accepted`. The requester gets `friend_accepted`.

**Responses:** `200` Friendship (without `next_session`). `409 REQUEST_NOT_PENDING` when already accepted.

## `DELETE /friends/{id}`

Declines (addressee), cancels (requester) or unfriends (either). The row is deleted (design decision 13). Nobody is notified (design decision 17).

Unfriending doesn't change existing sessions or chats. Future direct messages follow `message_permission`, and the user loses access to the other's `friend_only` sessions they haven't joined.

**Responses:** `204`. `404 NOT_FOUND` when the caller isn't the requester or the addressee.

## `GET /blocks`

Blocked users, for Settings. Added.

**Responses:** `200 { "items": [{ "user": ProfileSummary, "created_at": timestamp }], "next_cursor": … }`.

## `POST /blocks`

```json
{ "user_id": "…" }
```

**Effects**, one transaction: insert the block (unique per pair and direction). Delete any friendship between the two. Expire pending invitations between them. Reject the blocked user's pending requests for the caller's sessions, and withdraw the caller's pending requests for the blocked user's sessions.

**Responses:** `201 { "user": ProfileSummary, "created_at": … }`, or `200` when already blocked. `400 VALIDATION_FAILED` for the caller's own id.

## `DELETE /blocks/{user_id}`

**Responses:** `204`, also when not blocked. Nothing removed by the block comes back.

## `POST /reports`

Reports a message, a session or a user (Fungsi 8, design decision 10). Exactly one target, enforced by the table's check constraint (thesis note under Tabel 3.30).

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
| `message_id` \| `session_id` \| `user_id` | Exactly one. The target must be visible to the caller. A message must be in a room the caller belongs to and not sent by the caller. |
| `reason` | One of the codes below for the target type. |
| `details` | Optional, ≤ 500 characters ("Details (optional)"). *Proposed column.* |
| `hide_session` | Session reports only, default `false`. Hides the session from the caller's Home and search while the report is reviewed. *Proposed column.* |
| `block_user` | User reports only, default `false`. Also blocks the user ("Also block …"), in the same transaction as [`POST /blocks`](#post-blocks). |

| Target | `reason` codes (labels from the report sheet) |
| --- | --- |
| Session | `misleading_or_fake`, `spam_or_advertising`, `unsafe_or_illegal`, `wrong_category`, `something_else` |
| User (including a host) | `asked_for_more_than_listed_fee`, `harassment_or_unsafe_behaviour`, `misleading_session_details`, `something_else` |
| Message | `sexual_or_violent_content`, `spam_or_scam`, `harassment_or_unsafe_behaviour`, `asks_for_personal_or_payment_details`, `something_else` |

**Effects:** insert `reports` with `status = pending`. A second report of the same target by the same reporter while the first is `pending` returns the existing report with `200`. Reviewing reports (`status = reviewed`) needs an admin tool and is out of scope for v1.

**Responses:** `201 { "id": uuid, "status": "pending", "created_at": timestamp }`.
