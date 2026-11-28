# Notifications

The in-app notification feed (Fungsi 9, design decision 2). Which events create notifications, and how push and email are delivered, is in [backend/notifications.md](../notifications.md). Response object: [Notification](objects.md#notification).

Chat messages aren't notifications. They live in the Inbox, and only produce push ([notifications.md § Chat messages](../notifications.md#chat-messages)).

## `GET /notifications`

| Param | Values | Notes |
| --- | --- | --- |
| `tab` | `sessions` (default) \| `friends` \| `system` | Design decision 2. |
| `needs_action` | `true` \| `false` | Optional. `true` returns the "Needs your action" group, `false` the rest. Omit for both. |
| `cursor`, `limit` | | [Cursor pagination](conventions.md#collections-and-pagination). Newest first. |

The Notifications screen makes two calls per tab: `needs_action=true` (small, unpaginated in practice) for the top group, then `needs_action=false` paginated below it.

```json
{
  "items": [],
  "next_cursor": null,
  "unread_counts": { "sessions": 2, "friends": 1, "system": 0 }
}
```

`needs_action` is recomputed on every read, so an invitation that expired or a request already answered drops out of the group without anyone updating the row.

## `PATCH /notifications/{id}`

```json
{ "is_read": true }
```

Recipient only (`404 NOT_FOUND` otherwise). `false` marks it unread again.

**Responses:** `200` [Notification](objects.md#notification).

## `POST /notifications/read`

Marks every unread notification in a tab as read. Added: opening a tab otherwise needs one `PATCH` per item.

```json
{ "tab": "sessions" }
```

`tab` is optional. Without it, all tabs are marked read.

**Responses:** `204`.
