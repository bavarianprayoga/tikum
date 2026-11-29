# People, friends and safety

User search, profiles, friendships, blocks and reports. Thesis: Fungsi 8 (pelaporan, blokir), Fungsi 12 (Pertemanan); design decisions 10 and 17.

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
| `q` | Required, ≥ 2 characters. A leading `@` is ignored. Matches a `username` prefix or `name` containing `q`, case-insensitive. |
| `cursor`, `limit` | [Cursor pagination](conventions.md#collections-and-pagination). |

Username prefix matches come first, then name matches by name. The caller and blocked users are excluded.

**Responses:** `200 { "items": (ProfileSummary & { "mutual_friends_count": integer })[], "next_cursor": … }`.

## `GET /users/suggestions`

"People from your sessions": users who were `joined` in the same sessions as the caller (as host or participant), who aren't friends, have no pending request with the caller in either direction, and aren't blocked either way. Added: design decision 17.

| Param | Notes |
| --- | --- |
| `limit` | Default 20, maximum 50. |

Ordered by the number of shared sessions, then the most recent shared session.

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

**Responses:** `200` [Profile](objects.md#profile). `404 NOT_FOUND` when the user blocked the caller.

## `GET /friends`

| Param | Values | Contents |
| --- | --- | --- |
| `status` | `accepted` (default) | Friends, each with `next_session`. Ordered by name. |
| | `incoming` | Friend requests to the caller, newest first (Friends page "Friend requests", Notifications Friends tab). |
| | `outgoing` | Requests the caller sent, newest first. |
| `q` | | Optional name or username filter, for `accepted`. |
| `cursor`, `limit` | | [Cursor pagination](conventions.md#collections-and-pagination). |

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
| Self, unknown user, or a block either way | `400 VALIDATION_FAILED` (self) / `404 NOT_FOUND` |

## `PATCH /friends/{id}`

Accepts a request. Only the addressee may do this (`404 NOT_FOUND` for anyone else).

```json
{ "status": "accepted" }
```

**Effects:** `status = accepted`. The requester gets `friend_accepted`.

**Responses:** `200` Friendship. `409 REQUEST_NOT_PENDING`.

## `DELETE /friends/{id}`

Declines (addressee), cancels (requester) or unfriends (either). The row is deleted (design decision 13). Nobody is notified (design decision 17).

Unfriending doesn't change existing sessions or chats. Future direct messages follow `message_permission`, and the user loses access to the other's `friend_only` sessions they haven't joined.

**Responses:** `204`.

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
