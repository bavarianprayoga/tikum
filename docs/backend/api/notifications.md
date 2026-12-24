# Notifications

The in-app notification feed (Fungsi 9, [app-structure.md § Navigation](../../frontend/app-structure.md#navigation)). Which events create notifications, and how push is delivered, is in [backend/notifications.md](../notifications.md). Response object: [Notification](objects.md#notification).

**Implementation status.** Every endpoint on this page is implemented in `api/src/notifications/` ([architecture.md § Module layout](../architecture.md#module-layout)). The feed shows every row the session and participation endpoints and the session jobs create ([notifications.md § How a notification is created](../notifications.md#how-a-notification-is-created)), the friend notifications the friendship endpoints create, and the System notifications from [`POST /me/password-changed`](me.md#post-mepassword-changed) and the developer commands ([README § Developer commands](../../../README.md#developer-commands)).

Chat messages aren't notifications. They live in Social, and only produce push ([notifications.md § Chat messages](../notifications.md#chat-messages)).

## `GET /notifications`

| Param | Values | Notes |
| --- | --- | --- |
| `tab` | `sessions` (default) \| `friends` \| `system` | The Notifications screen tabs. |
| `needs_action` | `true` \| `false` | Optional. `true` returns the "Needs your action" group, `false` the rest. Omit for both. Any other value is `400 VALIDATION_FAILED`. |
| `cursor`, `limit` | | [Cursor pagination](conventions.md#collections-and-pagination). Newest first: `sent_at` descending, then `id` descending, with a keyset cursor on both. |

The Notifications screen makes two calls per tab: `needs_action=true` (small, unpaginated in practice) for the top group, then `needs_action=false` paginated below it.

```json
{
  "items": [],
  "next_cursor": null,
  "unread_counts": { "sessions": 2, "friends": 1, "system": 0 }
}
```

`unread_counts` are the caller's unread notifications in each tab, the same on every page whatever `tab` and `needs_action` are.

**Blocks.** A notification whose `actor_id` and the caller are blocked in either direction is left out: of `items`, of `unread_counts` and of Me's `unread_notification_count` ([me.md](me.md#get-me)), so the badge matches the feed. `PATCH /notifications/{id}` answers `404 NOT_FOUND` for it, and `POST /notifications/read` leaves it unread. The row is kept, so unblocking brings it back as it was ([social.md § Blocks apply everywhere](social.md#blocks-apply-everywhere)). Its push isn't sent either, when the block exists by the time the delivery job runs ([notifications.md § Delivery](../notifications.md#delivery)). Notifications without an actor are never hidden, but their `session` is `null` while a block hides the session from the caller ([sessions.md § Visibility](sessions.md#visibility)), so they don't show its current name and status.

`needs_action` is recomputed on every read, so an invitation that expired or a request already answered drops out of the group without anyone updating the row. It is computed in SQL from the current rows, which is what lets it filter and paginate together:

| `type` | `needs_action` is `true` while |
| --- | --- |
| `join_request` | The actor's participation in the session is `pending`, and `now() < confirmation_deadline` |
| `invitation` | The recipient has a `pending` invitation to the session, and the session accepts participants as `Session.acceptsParticipants` defines it: `open` or `confirmed`, before `start_time` and `confirmation_deadline`, and `joined_count + reserved_slots < max_participants` ([participation.md § Capacity](participation.md#capacity)) |
| `under_minimum` | The session is still `open` and hasn't started. Rescheduling or cancelling changes the status, and the start job cancels it |
| `friend_request` | A `pending` friendship with the actor as requester and the recipient as addressee exists |
| Every other type | Never |

When someone asks to join, invites or sends a friend request again, the recipient has several notifications from the same actor, of the same type and about the same session. Only the last one, by `sent_at`, then `id`, can need an action.

`refs` holds only the keys that apply, `{}` otherwise: `requester_id` (the actor) on `join_request`; `invitation_id` on `invitation`, the recipient's latest invitation to the session by `sent_at`, then `id`, whatever its status (the same one as `Session.my_invitation`); `friendship_id` on `friend_request` and `friend_accepted`, the friendship between the actor and the recipient in either direction, while one exists.

## `PATCH /notifications/{id}`

```json
{ "is_read": true }
```

Recipient only (`404 NOT_FOUND` otherwise, also when the actor is blocked either way). `false` marks it unread again. `is_read` is required, and the id must be a UUID (`400 VALIDATION_FAILED` otherwise).

**Responses:** `200` [Notification](objects.md#notification).

## `POST /notifications/read`

Marks every unread notification in a tab as read, except those hidden by a block, so opening a tab doesn't need one `PATCH` per item.

```json
{ "tab": "sessions" }
```

`tab` is optional, and so is the body. Without it, all tabs are marked read.

**Responses:** `204`.
