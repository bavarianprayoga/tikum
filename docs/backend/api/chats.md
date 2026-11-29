# Chats

Session chats, direct messages, group chats and message requests. Thesis: UC-08 (Mengirim pesan sesi), Fungsi 8; design decisions 2.2 and 16. Response objects: [ChatRoom](objects.md#chatroom), [Message](objects.md#message).

Sending goes through the API. Receiving while the chat is open goes through Supabase Realtime ([realtime.md](../realtime.md)). Push for closed apps is sent by the API ([notifications.md](../notifications.md#chat-messages)).

## Room types and membership

| Type | Created by | Members | Read-only when |
| --- | --- | --- | --- |
| `session` | Publishing a session (`POST /sessions`, publishing a draft, reschedule) | Host and `joined` participants. Join adds the member, leave removes them. | The session is cancelled or rescheduled (`is_archived = true`) |
| `direct` | `POST /chats` with `type: direct` | The two users | Never archived. Sending is blocked by a block or a declined request. |
| `group` | `POST /chats` with `type: group` | Creator plus friends; members can add their friends | Never archived |

Only members can read or write a room. Non-members get `404 NOT_FOUND`.

Every room records who started it in `chat_rooms.created_by` (*proposed column*): the host for a session chat, the caller of `POST /chats` otherwise.

## Message requests

A direct chat started by someone who isn't the recipient's friend is a message request (design decision 2.2):

- `request_status = pending` from creation. The recipient, the member who isn't `created_by`, sees the room under Requests (`is_incoming_request = true`), with the sender's attendance record and the reason they wrote.
- The sender sees the room in their normal list and can keep sending until the recipient decides.
- The recipient can accept (`PATCH request_status: accepted`), delete (`declined`) or block. Replying also accepts.
- While `pending`, the recipient's `last_read_at` is hidden from the sender, so reading creates no pressure to reply.
- Between friends, `request_status` is `null`.

Who may start a direct chat with a user is set by their `message_permission`:

| `message_permission` | Friends | Others |
| --- | --- | --- |
| `everyone` | Direct chat | Message request |
| `friends` | Direct chat | `403 MESSAGE_NOT_ALLOWED` |
| `nobody` | `403 MESSAGE_NOT_ALLOWED` | `403 MESSAGE_NOT_ALLOWED` |

A block in either direction always answers `403 MESSAGE_NOT_ALLOWED`. This table is a proposal: design decision 18 still has open which options exist besides Everyone, and whether they also limit message requests.

## `GET /chats`

| Param | Values | Contents |
| --- | --- | --- |
| `filter` | `active` (default) | Non-archived rooms, except incoming pending requests and declined requests. Includes the caller's own outgoing requests. |
| | `archived` | Archived session chats ("Archived" section). |
| | `requests` | Incoming pending message requests: `request_status = pending` and `created_by` isn't the caller. |
| `cursor`, `limit` | | [Cursor pagination](conventions.md#collections-and-pagination). |

Sorted by the last message's `sent_at` descending, falling back to `created_at` for rooms without messages. Rooms without any message are hidden from the recipient (a request only appears once it says something).

**Responses:** `200 { "items": ChatRoom[], "next_cursor": string | null }`.

## `POST /chats`

Starts a direct message or a group chat.

```json
{ "type": "direct", "user_id": "…" }
```

```json
{ "type": "group", "name": "Sunmori crew", "member_ids": ["…", "…"] }
```

| Type | Rules | Result |
| --- | --- | --- |
| `direct` | `user_id` exists, isn't the caller, isn't blocked either way; `message_permission` allows it (table above) | Existing room between the two: `200` with it. Otherwise `201` with a new room. `request_status = pending` when they aren't friends. |
| `group` | `name` 1–50 characters; `member_ids` 1–49 distinct friends of the caller (`403 NOT_FRIENDS`) | `201` with a new room. Members: the caller plus `member_ids`. A `group_created` system message, sender the caller. |

Uniqueness of a direct room per pair is enforced in the transaction with `pg_advisory_xact_lock` on the sorted pair of user ids. The schema has no column that could carry a unique index ([database.md](../database.md#chat_rooms)).

**Responses:** `200` / `201` [ChatRoom](objects.md#chatroom). `403 MESSAGE_NOT_ALLOWED`, `403 NOT_FRIENDS`.

## `GET /chats/{id}`

Room header and member list. Added: opening a chat from a notification or a deep link needs the room without the list.

**Responses:** `200` [ChatRoom](objects.md#chatroom) with `members` ([objects.md](objects.md#chatroom)).

## `PATCH /chats/{id}`

Any combination of:

| Field | Who | Rules |
| --- | --- | --- |
| `request_status` | The recipient of a pending request | `accepted` or `declined`. Delete in the Requests tab is `declined`. After that the sender gets `403 MESSAGE_REQUEST_DECLINED` and the room leaves the recipient's lists. |
| `is_muted` | Any member, for themself | Muted rooms send no push. They're still counted as unread. |
| `name` | Any member of a `group` | 1–50 characters. |

**Responses:** `200` [ChatRoom](objects.md#chatroom). `409 REQUEST_NOT_PENDING`, `400 VALIDATION_FAILED` for a field that doesn't apply to the room type.

## `POST /chats/{id}/members`

Adds people to a group chat. Added: design decision 2.2, "members can add people".

```json
{ "user_ids": ["…"] }
```

Group rooms only (`400 VALIDATION_FAILED` otherwise). Each id must be one of the caller's friends (`403 NOT_FRIENDS`). Existing members are skipped. The total stays ≤ 50.

**Effects:** one `member_added` system message per added user, sender the caller, subject the added user.

**Responses:** `200` [ChatRoom](objects.md#chatroom) with `members`.

## System messages

Centred event lines in a chat ("Bima joined the session", "Bima added Sari to the group"). They are `messages` rows with `kind = system`, an `event`, no `content` and no attachments (*proposed columns*, [database.md § messages](../database.md#messages)). The API inserts them in the transaction of the operation that causes them. The app renders the line from `event`, `sender` and `subject` in the reader's language, so a row reads correctly in both `en` and `id`.

| `event` | Inserted by | Room | `sender` (actor) | `subject` | App line (en) |
| --- | --- | --- | --- | --- | --- |
| `group_created` | [`POST /chats`](#post-chats) with `type: group` | The new group | Creator | — | Bima created the group |
| `member_added` | [`POST /chats/{id}/members`](#post-chatsidmembers), one per added user | The group | The member who added | The added user | Bima added Sari to the group |
| `joined_session` | Joining a session: [`POST /sessions/{id}/join`](participation.md#post-sessionsidjoin) (direct join or valid invitation), approval in [`PATCH /sessions/{id}/participants/{user_id}`](participation.md#patch-sessionsidparticipantsuser_id), acceptance in [`PATCH /invitations/{id}`](participation.md#patch-invitationsid) | The session chat | The new participant | — | Bima joined the session |
| `left_session` | [`POST /sessions/{id}/leave`](participation.md#post-sessionsidleave) by a `joined` participant | The session chat | The participant who left | — | Bima left the session |
| `rescheduled` | [`POST /sessions/{id}/reschedule`](sessions.md#post-sessionsidreschedule) | The old session's chat (archived in the same transaction) | Host | — | Lina rescheduled the session to Sun 16 Nov (date from the session's `rescheduled_to`) |
| `cancelled` | [`POST /sessions/{id}/cancel`](sessions.md#post-sessionsidcancel) | The session chat (archived in the same transaction) | Host | — | Lina cancelled the session |

System cancellations by the deadline and start jobs (`cancel_reason = 'under_minimum'`) insert no system message: they have no actor, and `sender_id` is not null. The archived chat's header states the cancellation.

System messages don't count towards `unread_count` and send no push. They can't be unsent: `DELETE /chats/{id}/messages/{message_id}` answers `404 NOT_FOUND` for them.

## `GET /chats/{id}/messages`

UC-08 steps 1–3. Archived rooms are readable.

| Param | Notes |
| --- | --- |
| `before` | Message id. Returns older messages, newest first. Omit for the latest page. |
| `after` | Message id. Returns newer messages, oldest first: catch-up after a Realtime event or a reconnect. |
| `limit` | Default 30, maximum 100. |

`before` and `after` are mutually exclusive. Order key: `(sent_at, id)`.

**Responses:** `200 { "items": Message[], "next_cursor": string | null }`. `next_cursor` is the message id to pass to the same parameter for the next page.

## `POST /chats/{id}/messages`

UC-08 steps 4–6.

```json
{
  "id": "1b1e9b3a-0d6f-4f0e-9c8e-8b7e0b1c2d3e",
  "content": "Parking is behind the hall.",
  "attachments": [
    { "file_path": "e4a2…/1b1e9b3a…/8c1d….jpg", "media_type": "photo", "width": 1600, "height": 1200 },
    { "file_path": "e4a2…/1b1e9b3a…/77aa….mp4", "media_type": "video", "thumbnail_path": "e4a2…/1b1e9b3a…/52f0….jpg", "duration_seconds": 42, "width": 1080, "height": 1920 }
  ]
}
```

| Field | Rules |
| --- | --- |
| `id` | Required UUID v4, generated by the app before uploading attachments. It's also the message's folder in Storage. |
| `content` | ≤ 4000 characters. Required unless there are attachments. |
| `attachments` | ≤ 10 (UC-08 S-1, `too_big` issue on `attachments`). Each `file_path` must be under `{chat_room_id}/{id}/` in `chat-media` and exist (`400 INVALID_FILE_PATH`). |
| `attachments[].media_type` | `photo` \| `video` |
| `attachments[].thumbnail_path` | Required for videos, forbidden for photos. A `image/jpeg` object under the same folder, uploaded with its own `POST /uploads`. |
| `attachments[].duration_seconds` | Required for videos, 1–60 (design decision 16). |

| Check | Error |
| --- | --- |
| Caller is a member | `404 NOT_FOUND` |
| Room isn't archived | `409 CHAT_ARCHIVED` (UC-08 alternate flow 4a) |
| Direct room: no block either way, request not `declined` | `403 MESSAGE_NOT_ALLOWED`, `403 MESSAGE_REQUEST_DECLINED` |
| `id` is new, or belongs to an identical message from the caller in this room | `409 MESSAGE_ID_CONFLICT` |

**Effects**, one transaction:

1. Insert the message (`sent_at = now()`) and its attachments.
2. Set the sender's `chat_members.last_read_at = sent_at`.
3. If the sender is the recipient of a pending request, set `request_status = accepted`.
4. Queue push delivery to the other members ([notifications.md § Chat messages](../notifications.md#chat-messages)).

After commit, Realtime delivers the new row to members with the room open (UC-08 step 6).

**Responses:** `201` [Message](objects.md#message); `200` with the stored message for a retried `id`.

## `DELETE /chats/{id}/messages/{message_id}`

Unsend (Fungsi 8). Sender only, text messages only (`404 NOT_FOUND` otherwise). Not in archived rooms (`409 CHAT_ARCHIVED`).

**Effects:** `unsent_at = now()`, `content = null`, attachment rows deleted. After commit the Storage objects are deleted. The update reaches open chats through Realtime. Unsending is final. The app's undo snackbar delays this request instead of reverting it.

**Responses:** `204`, also when already unsent.

## `POST /chats/{id}/read`

Marks the room read up to now. No body.

**Effects:** `chat_members.last_read_at = now()` for the caller.

**Responses:** `204`.
