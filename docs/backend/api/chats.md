# Chats

Session chats, direct messages, group chats and message requests. Thesis: UC-08 (Mengirim pesan sesi), Fungsi 8. Screens: [app-structure.md § Social](../../frontend/app-structure.md#social) and [§ Chat](../../frontend/app-structure.md#chat). Response objects: [ChatRoom](objects.md#chatroom), [Message](objects.md#message).

Sending goes through the API. Receiving while the chat is open goes through Supabase Realtime ([realtime.md](../realtime.md)). Push for closed apps is sent by the API ([notifications.md](../notifications.md#chat-messages)).

**Implementation status.** Rooms, message requests, members, messages with attachments (the `chat_media` upload purpose, signed URLs, `last_message.media_types`), replies, reactions, Delete for me, edits, forwarding, mentions, the pinned message, shared locations, unsend with the deletion of its Storage objects, read, search in a chat, opening a message in place, the room's media, pinning and archiving chats, and push delivery (`chat-message-push`, [jobs.md](../jobs.md#chat-message-push)) are implemented in `api/src/chats/` ([architecture.md § Module layout](../architecture.md#module-layout)).

## Room types and membership

| Type | Created by | Members | Read-only when |
| --- | --- | --- | --- |
| `session` | Publishing a session (`POST /sessions`, publishing a draft, reschedule) | Host and `joined` participants. Join adds the member, leave removes them. | The session is cancelled or rescheduled |
| `direct` | `POST /chats` with `type: direct` | The two users | Never archived. Sending is blocked by a block or a declined request. |
| `group` | `POST /chats` with `type: group` | Creator plus friends; members can add their friends and can leave | Never archived |

Only members can read or write a room. Every `/chats/{id}…` route answers `404 NOT_FOUND` unless the caller has a `chat_members` row. Archived rooms stay readable. A member can also archive a room for themself ([§ Pin and archive chats](#pin-and-archive-chats)); that doesn't make it read-only.

Every room records who started it in `chat_rooms.created_by`: the host for a session chat, the caller of `POST /chats` otherwise.

## Message requests

A direct chat started by someone who isn't the recipient's friend is a message request. Tikum is for meeting strangers, so their messages are kept apart from friends' chats:

- `request_status = pending` from creation. The recipient, the member who isn't `created_by`, sees the room under Requests (`is_incoming_request = true`) and can open the sender's profile before answering.
- The sender sees the room in their normal list and can keep sending until the recipient decides.
- The recipient can accept (`PATCH request_status: accepted`), delete (`declined`) or block. Replying, reacting or pinning a message also accepts: the sender sees each of them. Unpinning doesn't.
- While `pending`, and after a decline, the recipient's `last_read_at` is hidden from the sender, so reading creates no pressure to reply.
- Between friends, `request_status` is `null`. When the two become friends, a `pending` or `declined` request turns `null` in the same transaction ([social.md § PATCH /friends/{id}](social.md#patch-friendsid)): it's a normal chat for both, with the messages it had.

Who may start a direct chat with a user is set by their `message_permission`:

| `message_permission` | Friends | Others |
| --- | --- | --- |
| `everyone` | Direct chat | Message request |
| `friends` | Direct chat | `403 MESSAGE_NOT_ALLOWED` |
| `nobody` | `403 MESSAGE_NOT_ALLOWED` | `403 MESSAGE_NOT_ALLOWED` |

Starting a direct chat across a block in either direction always answers `403 MESSAGE_NOT_ALLOWED`, the same answer as a `message_permission` refusal. This table is a proposal: which options exist besides Everyone, and whether they also limit message requests, is an [open item](../../README.md#open-items).

## Blocks

Blocking in chats follows WhatsApp: the blocker stops receiving anything from the blocked user, the blocked user is never told, and group and session chats are unaffected ([WhatsApp: About reporting and blocking](https://faq.whatsapp.com/414631957536067), [How to block and report someone](https://faq.whatsapp.com/1142481766359885), [Being blocked by someone](https://faq.whatsapp.com/666362298345682)). When A blocks B, their existing direct room stays listed and readable for both, and both can mark it read and mute it. The exception is a pending request from B: it leaves A's Requests and `message_request_count` while the block lasts. Its `request_status` stays `pending`, so B notices nothing, and an unblock lists it again. In the room:

| | A, the blocker | B, the blocked user |
| --- | --- | --- |
| Send, edit, react or pin, upload chat media | `403 MESSAGE_NOT_ALLOWED`; the app offers Unblock | Works as before. A message is stored hidden from A (below). A reaction set after the block isn't shown to A while the block lasts and touches no `chat_room_changes` row. A pin by B reaches A like any pin, unless it pins a message hidden from A ([§ Pinned message](#pinned-message)). An edit of a message from before the block does reach A; the 15 minutes of [§ Edits](#edits) keep that short. |
| See the other's `last_read_at` | `null` | `null`, so B's messages never show as read |
| See the other's `other_last_seen_at` | `null` | `null` ([me.md § Last seen](me.md#last-seen)) |
| Typing | Not sent | Not sent ([realtime.md § Typing](../realtime.md#typing)) |

A message from B is inserted with a `message_hides` row for A in the same transaction, the row "Delete for me" uses. A never sees it: not in `GET /chats/{id}/messages`, not as `last_message`, not in `unread_count` or Me's counts, not through Realtime (the `messages` policy leaves out hidden rows, [database.md § Row level security](../database.md#row-level-security)) and not as a push ([notifications.md § Chat messages](../notifications.md#chat-messages)). A request room whose only messages are hidden from its recipient isn't listed under their Requests. Unblocking doesn't deliver it: WhatsApp doesn't deliver what was sent during a block either. A later reply that quotes it reaches A with `reply_to` `null`. Reactions are the exception: they're state on a message, not messages, so B's reactions from the block show again after an unblock.

When both block each other, each is a blocker. A block also refuses starting a direct chat between the two ([§ Message requests](#message-requests)); it is otherwise silent ([social.md § Blocks apply everywhere](social.md#blocks-apply-everywhere)).

## `GET /chats`

| Param | Values | Contents |
| --- | --- | --- |
| `filter` | `active` (default) | Non-archived rooms, except incoming pending requests, declined requests and rooms the caller archived. Includes the caller's own outgoing requests. |
| | `archived` | The "Archived" section: archived session chats, and the rooms the caller archived that would otherwise be in `active` ([§ Pin and archive chats](#pin-and-archive-chats)). |
| | `requests` | Incoming pending message requests: `request_status = pending` and `created_by` is neither the caller nor someone the caller blocked ([§ Blocks](#blocks)). |
| `cursor`, `limit` | | [Cursor pagination](conventions.md#collections-and-pagination). |

Sorted by the last message's `sent_at` descending, falling back to `created_at` for rooms without messages, then by room id descending. In `active` only, the caller's pinned rooms come first, by `pinned_at` descending ([§ Pin and archive chats](#pin-and-archive-chats)). A direct room without any message is hidden from the member who didn't create it (a request only appears once it says something).

The cursor is a keyset on the caller's `pinned_at` (`active` only; an unpinned room sorts as pinned at `-infinity`), that sort key, both at their full microsecond precision, and the room id. It's only valid with the `filter` it came from (`400 VALIDATION_FAILED` on `cursor` otherwise). `limit`: default 20, maximum 50. One SQL statement per page.

The `active` and `requests` predicates are the ones Me's `unread_chat_count` and `message_request_count` count with ([objects.md § Me](objects.md#me)), and ChatRoom's `unread_count` is the same rule as `unread_chat_count`'s: one definition in `api/src/read-models/chat-list.ts` serves both.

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

A direct room names its two people, `created_by` and `recipient_id`, and a unique index allows one room per pair ([database.md § chat_rooms](../database.md#chat_rooms)). The pair lock makes a second request wait and find the first one's room, instead of failing on the index.

A direct chat is decided in this order, under the pair lock, which is taken first:

1. `user_id` is the caller: `400 VALIDATION_FAILED` on `user_id` (before the lock).
2. Unknown user, or a deleted profile (`profiles.deleted_at`): `404 NOT_FOUND`.
3. A block either way: `403 MESSAGE_NOT_ALLOWED`.
4. The pair already has a direct room: `200` with it, whatever `message_permission` says now.
5. The `message_permission` table: `403 MESSAGE_NOT_ALLOWED`.
6. `201` with the new room: `created_by` the caller, both members, `request_status = pending` when they aren't friends, else `null`.

A group's `member_ids` must not include the caller (`400 VALIDATION_FAILED` on `member_ids`). Every other id must be an accepted friend of the caller; the `403 NOT_FRIENDS` body adds `user_ids`, the ids that aren't. The room, its members and the `group_created` message are inserted in one transaction.

**Responses:** `200` / `201` [ChatRoom](objects.md#chatroom). `400 VALIDATION_FAILED`, `403 MESSAGE_NOT_ALLOWED`, `403 NOT_FRIENDS`, `404 NOT_FOUND`.

## `GET /chats/{id}`

Room header and member list, for opening a chat from a notification or a deep link without the list.

`members` are ordered by `joined_at`, then user id. `is_host` is `true` for the host of the room's session ([§ Pinned message](#pinned-message)).

**Responses:** `200` [ChatRoom](objects.md#chatroom) with `members` ([objects.md](objects.md#chatroom)).

## `PATCH /chats/{id}`

Any combination of:

| Field | Who | Rules |
| --- | --- | --- |
| `request_status` | The recipient of a pending request | `accepted` or `declined`. Delete on the Message requests screen is `declined`. After that the sender gets `403 MESSAGE_REQUEST_DECLINED` and the room leaves both members' lists ([§ GET /chats](#get-chats)), unless they become friends ([§ Message requests](#message-requests)). |
| `is_muted` | Any member, for themself | Muted rooms send no push unless the message mentions the member ([§ Mentions](#mentions)). They're still counted as unread. |
| `name` | Any member of a `group` | 1–50 characters. |
| `is_pinned` | Any member, for themself, in their Messages | `true` pins the room, `false` unpins it ([§ Pin and archive chats](#pin-and-archive-chats)). |
| `is_archived_for_me` | Any member, for themself, in their Messages | `true` archives the room for the caller, `false` unarchives it. `is_pinned` and `is_archived_for_me` both `true` is `400 VALIDATION_FAILED` on `is_archived_for_me`. |

The room row is locked (`FOR UPDATE`) before any change. Checked in this order:

| Check | Error |
| --- | --- |
| `request_status` on a room that never was a request, or by the request's sender | `400 VALIDATION_FAILED` on `request_status` |
| `request_status` on a request already accepted or declined | `409 REQUEST_NOT_PENDING` |
| `name` outside a group | `400 VALIDATION_FAILED` on `name` |
| `is_pinned` or `is_archived_for_me`, whatever its value, on a room outside the caller's Messages, read after the changes above | `400 VALIDATION_FAILED` on each of the two fields sent |
| `is_pinned: true` with 3 other pinned rooms in the caller's `active` list | `409 PIN_LIMIT` |

**Responses:** `200` [ChatRoom](objects.md#chatroom) without `members`. `409 REQUEST_NOT_PENDING`, `409 PIN_LIMIT`, `400 VALIDATION_FAILED` for a field that doesn't apply to the room.

## `POST /chats/{id}/members`

Adds people to a group chat: members can add their friends.

```json
{ "user_ids": ["…"] }
```

Group rooms only (`400 VALIDATION_FAILED` otherwise). `user_ids` are 1–49 distinct ids, not including the caller (`400 VALIDATION_FAILED`). Each id must be one of the caller's friends (`403 NOT_FRIENDS`, adding `user_ids`), existing members included. Existing members are skipped. The room row is locked first; then the total after adding must stay ≤ 50 (`400 VALIDATION_FAILED` on `user_ids`).

**Effects:** one `member_added` system message per added user, sender the caller, subject the added user.

**Responses:** `200` [ChatRoom](objects.md#chatroom) with `members`.

## `POST /chats/{id}/leave`

Added, not in the thesis: a member leaves a group chat. The room's creator can leave too, like any member.

**Body:** none.

Group rooms only (`400 VALIDATION_FAILED` on `id` otherwise): a session chat is left with its session ([`POST /sessions/{id}/leave`](participation.md#post-sessionsidleave)), and a direct chat can be archived or its user blocked.

**Effects:** under the room's row lock, the caller's `chat_members` row is deleted, with their mute, pin, archive and read position, and a `left_group` system message is inserted, sender the caller. Their messages and reactions stay. From then on every route of the room answers them `404 NOT_FOUND`, and they get no push from it. A member who is their friend can add them again ([`POST /chats/{id}/members`](#post-chatsidmembers)). A group whose last member left keeps its rows, which no one can read.

**Responses:** `204`. `404 NOT_FOUND` for a non-member, also when the call is repeated.

## System messages

Centred event lines in a chat ("Bima joined the session", "Bima added Sari to the group"). They are `messages` rows with `kind = system`, an `event`, no `content` and no attachments ([database.md § messages](../database.md#messages)). The API inserts them in the transaction of the operation that causes them. The app renders the line from `event`, `sender` and `subject`.

| `event` | Inserted by | Room | `sender` (actor) | `subject` | App line |
| --- | --- | --- | --- | --- | --- |
| `group_created` | [`POST /chats`](#post-chats) with `type: group` | The new group | Creator | — | Bima created the group |
| `member_added` | [`POST /chats/{id}/members`](#post-chatsidmembers), one per added user | The group | The member who added | The added user | Bima added Sari to the group |
| `left_group` | [`POST /chats/{id}/leave`](#post-chatsidleave) | The group | The member who left | — | Bima left the group |
| `joined_session` | Joining a session: [`POST /sessions/{id}/join`](participation.md#post-sessionsidjoin) (direct join or valid invitation), approval in [`PATCH /sessions/{id}/participants/{user_id}`](participation.md#patch-sessionsidparticipantsuser_id), acceptance in [`PATCH /invitations/{id}`](participation.md#patch-invitationsid) | The session chat | The new participant | — | Bima joined the session |
| `left_session` | [`POST /sessions/{id}/leave`](participation.md#post-sessionsidleave) by a `joined` participant, and [`DELETE /me`](me.md#delete-me) for the deleted user's joined sessions | The session chat | The participant who left | — | Bima left the session |
| `rescheduled` | [`POST /sessions/{id}/reschedule`](sessions.md#post-sessionsidreschedule) | The old session's chat (archived in the same transaction) | Host | — | Lina rescheduled the session to Sun 16 Nov (date from the session's `rescheduled_to`) |
| `cancelled` | [`POST /sessions/{id}/cancel`](sessions.md#post-sessionsidcancel), and [`DELETE /me`](me.md#delete-me) for the sessions the deleted user hosts (`cancel_reason = 'account_deleted'`) | The session chat (archived in the same transaction) | Host | — | Lina cancelled the session |
| `message_pinned` | [`PUT /chats/{id}/pinned-message`](#put-chatsidpinned-message) in group and session chats | The group or the session chat | The member who pinned | — | Bima pinned a message |

System cancellations by the deadline and start jobs (`cancel_reason = 'under_minimum'`) and removals by a report decision (`cancel_reason = 'removed'`, [social.md § Reviewing reports](social.md#reviewing-reports)) insert no system message: they have no actor, and `sender_id` is not null. The archived chat's header states the cancellation.

System messages don't count towards `unread_count` and send no push. They can't be unsent: `DELETE /chats/{id}/messages/{message_id}` answers `404 NOT_FOUND` for them.

## `GET /chats/{id}/messages`

UC-08 steps 1–3. Archived rooms are readable.

| Param | Notes |
| --- | --- |
| `before` | Message id. Returns older messages, newest first. Omit for the latest page. |
| `after` | Message id. Returns newer messages, oldest first: catch-up after a Realtime event or a reconnect. |
| `around` | Message id. Returns the messages around it, oldest first ([§ Open a message in place](#open-a-message-in-place)). |
| `q` | 2–100 characters after trimming. Returns only the matches ([§ Search in a chat](#search-in-a-chat)). |
| `limit` | Default 30, maximum 100. With `q`: default 20, maximum 50. |

`before` and `after` are mutually exclusive (`400 VALIDATION_FAILED` on `after`). Order key: `(sent_at, id)`. Every message, system ones included, is inserted under the room's row lock with `sent_at` taken at the insert, so a message committed after the one passed as `after` always sorts after it. A cursor id (`before`, `after` or `around`) that isn't a message of this room is `400 VALIDATION_FAILED` on its parameter. Unsent and system messages are included.

**Responses:** `200 { "items": Message[], "next_cursor": string | null }`. `next_cursor` is the message id to pass to the same parameter for the next page. `502 UPSTREAM_UNAVAILABLE` when Storage times out or can't be reached while signing the attachments' URLs.

### Search in a chat

Added, not in the thesis, like replies and reactions: finding an earlier message ("what time did we say?") is part of the messaging apps people already use. With `q`, the page holds only the room's text messages whose `content` contains `q`, case-insensitive (`ILIKE`, with `%`, `_` and `\` matching themselves). Unsent and system messages have no `content`, so they never match. Messages hidden from the caller are left out, as everywhere. Newest first; `q` pages with `before` (the matches older than that message), and `next_cursor` is the last item's id, as without `q`. `q` with `after` or `around` is `400 VALIDATION_FAILED` on `q`, and a `limit` over 50 with `q` is `400 VALIDATION_FAILED` on `limit`.

There is no `pg_trgm` index on `messages.content`. A 2-character pattern has no trigrams, and "a pattern with no extractable trigrams will degenerate to a full-index scan" ([PostgreSQL: pg_trgm § Index Support](https://www.postgresql.org/docs/current/pgtrgm.html#PGTRGM-INDEX)); a GIN index also costs every insert and edit. The search reads the room through the `(chat_room_id, sent_at desc, id desc)` index, newest first, and stops after `limit + 1` matches.

### Open a message in place

Added, not in the thesis, with search: tapping a search result or a reply's quote opens the chat at that message. With `around`, the page holds up to `limit / 2` (rounded down) messages before it, the message, and up to `limit / 2` messages after it, oldest first, with the `limit` rules of the history. System and unsent messages are included and hidden ones left out, as in the history; when the message itself is hidden from the caller, it isn't in the page. `next_cursor` is `null`: the app pages on with `before` (the first item's id) and `after` (the last item's id). `around` with `before` or `after` is `400 VALIDATION_FAILED` on `around`. One SQL statement reads both sides.

## `GET /chats/{id}/media`

Added, not in the thesis, with search: chat info lists the room's photos and videos, as messaging apps do. Archived rooms are included.

| Param | Notes |
| --- | --- |
| `cursor` | Opaque keyset over the last item's message `sent_at` (at its full microsecond precision), message id and attachment `position`. |
| `limit` | Default 30, maximum 60. |

Each item is one attachment: the newest message first (`sent_at` descending, then message id descending), and within a message the attachments in the order they were sent (`position` ascending). Unsent messages have no attachments left. Messages hidden from the caller are left out, which also covers a blocked sender's messages in a direct room ([§ Blocks](#blocks)). The page's URLs are signed in one batch, as in the history. `404 NOT_FOUND` for a non-member.

```json
{
  "items": [
    {
      "message_id": "b7d0…",
      "sent_at": "2026-11-14T10:05:00.000Z",
      "sender": { "id": "…", "username": "kevin", "name": "Kevin", "photo_path": null, "photo_url": null, "relationship": "none", "is_friend": false },
      "attachment": { "id": "0f3e…", "media_type": "photo", "file_path": "e4a2…/b7d0…/8c1d….jpg", "url": "…", "url_expires_at": "2026-11-14T11:05:00.000Z", "thumbnail_path": null, "thumbnail_url": null, "duration_seconds": null, "width": 1600, "height": 1200 }
    }
  ],
  "next_cursor": "…"
}
```

`attachment` is the object of [Message](objects.md#message) `attachments`, with its signed URLs.

**Responses:** `200 { "items": { "message_id": uuid, "sent_at": timestamp, "sender": ProfileSummary, "attachment": Attachment }[], "next_cursor": string | null }`. `400 VALIDATION_FAILED`, `404 NOT_FOUND`, `502 UPSTREAM_UNAVAILABLE` (signing the URLs, as for messages).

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
| `content` | ≤ 4000 characters after trimming. Required unless there are attachments or a location. |
| `reply_to_id` | Optional. The message this one replies to ([Replies](#replies)): a text message of this room that isn't unsent, else `400 VALIDATION_FAILED` on `reply_to_id`. |
| `is_forwarded` | Optional boolean, default `false`. The "Forwarded" label ([Forwarding](#forwarding)). |
| `mentions` | Optional. Up to 20 distinct user ids ([Mentions](#mentions)): other members of a group or session chat, else `400 VALIDATION_FAILED` on `mentions`. |
| `mention_ranges` | Optional. Up to 50 places in `content` that name them, `{ "user_id", "start", "length" }` ([Mentions](#mentions)), else `400 VALIDATION_FAILED` on `mention_ranges`. |
| `location` | Optional. A shared point, `{ "lat", "lng", "name"?, "address"? }` ([Share a location](#share-a-location)). |
| `attachments` | ≤ 10 (UC-08 S-1, `too_big` issue on `attachments`). Absent or empty with `location` (`400 VALIDATION_FAILED` on `attachments`). Each `file_path` must be under `{chat_room_id}/{id}/` in `chat-media` and exist (`400 INVALID_FILE_PATH`). |
| `attachments[].media_type` | `photo` \| `video`. A photo's `file_path` is a `jpg`, `png` or `webp` object, a video's an `mp4` (`400 INVALID_FILE_PATH`). |
| `attachments[].thumbnail_path` | Required for videos, forbidden for photos. A `image/jpeg` object under the same folder, uploaded with its own `POST /uploads`. |
| `attachments[].duration_seconds` | Required for videos, 1–60. |

Checked in this order, after the body:

| Check | Error |
| --- | --- |
| Caller is a member | `404 NOT_FOUND` |
| Room isn't archived, checked under the room's row lock | `409 CHAT_ARCHIVED` (UC-08 alternate flow 4a) |
| Direct room: the caller didn't block the other member, request not `declined` | `403 MESSAGE_NOT_ALLOWED`, `403 MESSAGE_REQUEST_DECLINED` |
| `id` is new, or belongs to an identical message from the caller in this room, `reply_to_id`, `is_forwarded`, `mentions`, `mention_ranges` and `location` included (then `200` with it) | `409 MESSAGE_ID_CONFLICT` |
| `reply_to_id`, then `mentions`, for a new message | `400 VALIDATION_FAILED` |

Sends to a room wait on its row lock, so of two concurrent identical sends the second finds the stored row: one row, two 2xx responses. The insert also does nothing on an `id` taken in another room, and the stored row is then compared (`409`). The sender of a pending request can keep sending.

**Effects**, one transaction:

1. Insert the message (`sent_at` taken at the insert, under the room's row lock), its attachments and its mentions. In a direct room whose other member blocked the sender, also a `message_hides` row for that member ([§ Blocks](#blocks)).
2. Set the sender's `chat_members.last_read_at = sent_at`.
3. If the sender is the recipient of a pending request, set `request_status = accepted`.
4. Queue push delivery to the other members ([notifications.md § Chat messages](../notifications.md#chat-messages)).

After commit, Realtime delivers the new row to members with the room open who don't have it hidden (UC-08 step 6).

**Responses:** `201` [Message](objects.md#message); `200` with the stored message for a retried `id`. `502 UPSTREAM_UNAVAILABLE` when Storage times out or can't be reached: checking the attachments before the transaction, when nothing is stored, or signing their URLs after the commit, when the message is stored and a retry with the same `id` answers it.

## `DELETE /chats/{id}/messages/{message_id}`

Unsend (Fungsi 8). Sender only, text messages of this room only (`404 NOT_FOUND` otherwise, checked first). Not in archived rooms (`409 CHAT_ARCHIVED`). The room row is locked first.

**Effects:** `unsent_at = now()`, and nothing the sender wrote stays: `content`, the location, the quoted message (`reply_to_id`), the mentions with their places, `edited_at` and `is_forwarded` are cleared, and the attachment, mention and reaction rows deleted. The row keeps its place in the chat. Unsending the pinned message clears the pin ([§ Pinned message](#pinned-message)). After commit the Storage objects are deleted. The update reaches open chats through Realtime. Unsending is final. The app's undo snackbar delays this request instead of reverting it. A message Tikum removes after a report ends the same way, with `is_removed` set ([social.md § Reviewing reports](social.md#reviewing-reports)).

**Responses:** `204`, also when already unsent.

## Replies

A message can quote an earlier one: swipe it in the app, then send. `POST /chats/{id}/messages` takes its id as `reply_to_id` (`messages.reply_to_id`), and the [Message](objects.md#message) carries the quote as `reply_to`, read when the message is: if the quoted message is unsent later, the quote keeps its place with `content` and `location` `null` and `unsent_at` set ("Message unsent" in the app, or "Message removed by Tikum" with `is_removed`). Only text messages of the same room that aren't unsent can be quoted. A message deleted for the caller (below) can still be quoted, and its quote stays readable to them. A message a block kept from the caller doesn't: `reply_to` is `null` for them ([§ Blocks](#blocks)).

## Reactions

Added, not in the thesis: replies, reactions and Delete for me make a chat work like the messaging apps people already use. Each member can put one reaction on a text message: 👍 ❤️ 😂 😮 😢 🙏 (`message_reactions.emoji` checks the same six). A new emoji replaces the member's earlier one. The [Message](objects.md#message) lists them by emoji in `reactions`.

### `PUT /chats/{id}/messages/{message_id}/reaction`

```json
{ "emoji": "👍" }
```

Checked in this order, under the room's row lock:

| Check | Error |
| --- | --- |
| `emoji` is one of the six | `400 VALIDATION_FAILED` |
| Caller is a member | `404 NOT_FOUND` |
| A text message of this room, not unsent | `404 NOT_FOUND` |
| As for sending: not archived, and in a direct room the caller didn't block the other member and the request isn't `declined` | `409 CHAT_ARCHIVED`, `403 MESSAGE_NOT_ALLOWED`, `403 MESSAGE_REQUEST_DECLINED` |

**Effects:** the caller's row in `message_reactions` (inserted, or its emoji replaced). From the recipient of a `pending` request it also sets `request_status = accepted`, as a reply does ([§ Message requests](#message-requests)). A change touches the room's `chat_room_changes` row, which Realtime passes to open chats ([realtime.md](../realtime.md)), unless the other member of a direct room blocked the caller ([§ Blocks](#blocks)). No push.

**Responses:** `204`, also when it was already that emoji.

### `DELETE /chats/{id}/messages/{message_id}/reaction`

Removes the caller's reaction. `404 NOT_FOUND` for a non-member or a message not in this room, `409 CHAT_ARCHIVED` in an archived room. A removal touches `chat_room_changes` like a change.

**Responses:** `204`, also without a reaction.

## `POST /chats/{id}/messages/{message_id}/hide`

Delete for me: the message disappears for the caller only, from `GET /chats/{id}/messages` and as the room's `last_message`. Others keep it, and it isn't unsent. Any text message of the room, the caller's or someone else's, unsent ones included; archived rooms too. `404 NOT_FOUND` for a non-member, a system message or a message not in this room. No body.

**Effects:** a `message_hides` row for the caller. Final: there's no way to show it again. The app's Undo delays this request, as for unsend.

**Responses:** `204`, also when it was already hidden.

## Edits

Added, not in the thesis, like replies and reactions. The sender can correct a text message for 15 minutes after sending it, as on WhatsApp, where an edit also sends no new notification ([WhatsApp: How to edit messages](https://faq.whatsapp.com/6614640168569481)). The [Message](objects.md#message) carries `edited_at`, which the app shows as "Edited".

### `PATCH /chats/{id}/messages/{message_id}`

```json
{
  "content": "@Bima parking is in front of the hall.",
  "mention_ranges": [{ "user_id": "…", "start": 0, "length": 5 }]
}
```

Checked in this order, under the room's row lock:

| Check | Error |
| --- | --- |
| Caller is a member | `404 NOT_FOUND` |
| The caller's own text message of this room, not unsent | `404 NOT_FOUND` |
| As for sending: not archived, and in a direct room the caller didn't block the other member and the request isn't `declined` | `409 CHAT_ARCHIVED`, `403 MESSAGE_NOT_ALLOWED`, `403 MESSAGE_REQUEST_DECLINED` |
| Within 15 minutes of `sent_at` | `409 EDIT_WINDOW_CLOSED` |
| `content` as for sending: up to 4000 characters after trimming, required unless the message has attachments or a location, where an empty one removes the caption | `400 VALIDATION_FAILED` |
| `mention_ranges` as for sending, of members the message already mentions | `400 VALIDATION_FAILED` |

**Effects:** `content`, `mention_ranges` and `edited_at`. The same text as stored changes nothing, and `edited_at` keeps its value. Who is mentioned and the location stay as sent. Without `mention_ranges` the message has none, since the old places don't fit the new text. The `UPDATE` reaches open chats through Realtime ([realtime.md](../realtime.md)). A reply's quote and the room's `last_message` read the message as it is now. No push.

**Responses:** `200` [Message](objects.md#message). `502 UPSTREAM_UNAVAILABLE` when Storage times out or can't be reached while signing the attachments' URLs after the commit; the edit is stored.

## Forwarding

The app forwards a text message by sending its text as a new message to each chat the user picks, up to 5: one [`POST /chats/{id}/messages`](#post-chatsidmessages) each, with its own `id` and `is_forwarded: true`. Each send follows the rules of its own room. The [Message](objects.md#message) carries `is_forwarded`, which the app shows as "Forwarded". Nothing links the new message to the one it came from, so that room and its sender stay private. The label is the app's statement, not checked against an original; it gives a user nothing they couldn't type. Photos and videos aren't forwarded: that would need copies of the Storage objects in the new message's folder ([storage.md](../storage.md)).

## Share a location

Added, not in the thesis, like replies and reactions: a member can send a single point on the map, such as where to meet. It isn't live: the point stays where it was sent. [`POST /chats/{id}/messages`](#post-chatsidmessages) takes it as `location`:

```json
{
  "id": "1b1e9b3a-0d6f-4f0e-9c8e-8b7e0b1c2d3e",
  "content": "Meet at the north gate.",
  "location": {
    "lat": -6.2722,
    "lng": 106.7183,
    "name": "GOR Bintaro",
    "address": "Jl. Bintaro Utama 3A, Pondok Karya, Kec. Pondok Aren, Kota Tangerang Selatan, Banten 15225"
  }
}
```

| Field | Rules |
| --- | --- |
| `location.lat` | Required, −90 to 90. |
| `location.lng` | Required, −180 to 180. |
| `location.name` | Optional, ≤ 100 characters after trimming; an empty one is `null`. |
| `location.address` | Optional, ≤ 200 characters after trimming; an empty one is `null`. |

A field outside its rule is `400 VALIDATION_FAILED` on that field. A location takes no attachments: `attachments` must be absent or empty (`400 VALIDATION_FAILED` on `attachments`). `content` is an optional caption, ≤ 4000 characters. A retried `id` compares the location too ([§ POST /chats/{id}/messages](#post-chatsidmessages)).

A location message is a text message (`kind: text`): it can be quoted, reacted to, unsent, deleted for me and pinned, and can mention members, as text can. Editing changes the caption only, and an empty caption removes it, as for media ([§ Edits](#edits)); the location itself can't be edited. Unsending clears it with `content` ([§ DELETE](#delete-chatsidmessagesmessage_id)). Search matches the caption only ([§ Search in a chat](#search-in-a-chat)). The [Message](objects.md#message) carries it as `location`, and so do ChatRoom's `last_message` and `pinned_message` and a reply's `reply_to`, so the app can show "📍 GOR Bintaro", or "📍 Location" without a name. The push reads the same way ([notifications.md § Chat messages](../notifications.md#chat-messages)).

The app takes the point from the device's location or a dragged pin and fills `address` from [`GET /places/reverse-geocode`](reference-data.md#get-placesreverse-geocode), billed as Geocoding. Chat doesn't use place search: picking a suggestion bills Place Details Enterprise + Atmosphere, whose 1,000 free calls a month are shared with creating sessions ([reference-data.md § Google usage and cost](reference-data.md#google-usage-and-cost)). `name` stays optional, typed by the user where the app offers it.

The stored `address` is Google content kept as the user sent it, under the same caveat as a session's address: Tikum runs for testing only, and a real launch would have to check how a user-confirmed address counts under Google's terms ([reference-data.md § GET /places/{place_id}](reference-data.md#get-placesplace_id), the paragraph on pre-filled `name` and `address`).

## Mentions

In group and session chats a message can mention members. The app puts "@Bima" in the text and Bima's user id in `mentions` ([`POST /chats/{id}/messages`](#post-chatsidmessages)): up to 20 distinct ids, each a member of the room other than the sender, checked under the room's row lock. A direct room takes none. Anything else is `400 VALIDATION_FAILED` on `mentions`. They're stored in `message_mentions` ([database.md](../database.md#message_mentions)), and the [Message](objects.md#message) lists them in `mentions`, so the app can highlight "@Bima" and open Bima's profile on a tap. An edit keeps the mentions as sent.

`mention_ranges` says where the text names them, so a mention still works after the member changes their name or deletes their account; the text keeps the name as it was written. Each range is the "@" and the name after it: `start` and `length` count UTF-16 code units, as JavaScript and Dart strings do, in `content` as stored (trimmed). It names a member in `mentions`, lies inside the text and doesn't overlap another. The API doesn't compare the text with the member's name, which may have changed since it was typed. A member can have several, or none. They're stored next to the text, in `messages.mention_ranges` ([database.md](../database.md#messages)), and the Message lists them by `start`. A message sent or edited without them has none: the app then looks for the members' current names in the text.

A mention lets the push through a muted room, and through a room the member archived ([notifications.md § Chat messages](../notifications.md#chat-messages)). The other push rules still apply: nothing with `messages` push off, to a member who blocked the sender, or to one who has read the room.

## Pinned message

Each room has at most one pinned message, shown above the chat. WhatsApp keeps up to four pins, each for 24 hours, 7 days or always ([WhatsApp: How to pin a message](https://faq.whatsapp.com/294619079641794)); Tikum keeps one until it's unpinned or replaced. Any member pins in direct and group chats; in a session chat only the host does, and the app offers Pin and Unpin there only when ChatRoom's `is_host` is `true` ([objects.md § ChatRoom](objects.md#chatroom)). ChatRoom's `pinned_message` carries it on [`GET /chats/{id}`](#get-chatsid) only, where the chat opens; the list doesn't show it ([objects.md § ChatRoom](objects.md#chatroom)). It is `null` for a member the message is hidden from: they deleted it for themselves, or it came from someone they blocked ([§ Blocks](#blocks)). A block doesn't change pins otherwise, as it doesn't in group chats: in a direct room the blocked member's pin of an earlier message shows to the blocker. A pin of a message hidden from the blocker still replaces the earlier pin, so the blocker then sees none, also after unblocking. Unsending the pinned message clears the pin.

### `PUT /chats/{id}/pinned-message`

```json
{ "message_id": "…" }
```

Checked in this order, under the room's row lock:

| Check | Error |
| --- | --- |
| Caller is a member | `404 NOT_FOUND` |
| In a session chat, the caller is the host | `403 NOT_HOST` |
| A text message of this room, not unsent | `404 NOT_FOUND` |
| As for sending: not archived, and in a direct room the caller didn't block the other member and the request isn't `declined` | `409 CHAT_ARCHIVED`, `403 MESSAGE_NOT_ALLOWED`, `403 MESSAGE_REQUEST_DECLINED` |

**Effects:** `chat_rooms.pinned_message_id`, replacing an earlier pin. From the recipient of a `pending` request it also sets `request_status = accepted` ([§ Message requests](#message-requests)). In group and session chats a `message_pinned` line from the caller ([§ System messages](#system-messages)), which Realtime passes to open chats. In a direct room the room's `chat_room_changes` row is touched instead. Pinning the pinned message changes nothing.

**Responses:** `204`.

### `DELETE /chats/{id}/pinned-message`

Removes the pin. `404 NOT_FOUND` for a non-member, `403 NOT_HOST` for a session chat member who isn't the host, `409 CHAT_ARCHIVED` in an archived room. A removal touches `chat_room_changes`. No system message.

**Responses:** `204`, also without a pin.

## Pin and archive chats

Added, not in the thesis, like replies and reactions: each member keeps their own Messages in order, as on WhatsApp ([WhatsApp: How to archive or unarchive individual or group chats](https://faq.whatsapp.com/1426887324388733)). Both are per member (`chat_members.pinned_at`, `chat_members.archived_at`), set through [`PATCH /chats/{id}`](#patch-chatsid) with `is_pinned` and `is_archived_for_me`. `is_archived_for_me` is named apart from `is_archived`, the read-only state of a cancelled or rescheduled session's chat.

Only the rooms of the caller's Messages take them, archived by the caller or not: the rooms of `filter=active` regardless of the caller's own archive. Incoming pending requests, declined requests, archived session chats and a direct room hidden from the caller for having no message answer `400 VALIDATION_FAILED` on the field sent, for either value.

- **Pin:** `is_pinned: true` sets `pinned_at = now()`, or keeps the time of an earlier pin, and unarchives the room. `false` clears it. Pinned rooms sit on top of `GET /chats?filter=active`, the latest pin first. At most 3 rooms are pinned, counting only the caller's other pinned rooms that are in their `active` list now (`409 PIN_LIMIT`). A pinned room that leaves the list (its session is cancelled or rescheduled, the request is declined) can't be unpinned from the list, so it doesn't keep a slot; ChatRoom's `is_pinned` is `false` for it ([objects.md § ChatRoom](objects.md#chatroom)).
- **Archive:** `is_archived_for_me: true` sets `archived_at = now()`, or keeps an earlier one, and unpins the room. `false` clears it. The room moves from `active` to `archived` for the caller only, and leaves Me's `unread_chat_count`. A new message leaves it archived, as WhatsApp's default does. An archived room is treated like a muted one: no push unless the message mentions the member ([notifications.md § Chat messages](../notifications.md#chat-messages)). WhatsApp also lets a reply to the member's message through; muting has no such exception here, so archiving has none either.

`check (pinned_at is null or archived_at is null)` keeps a room from being both ([database.md § chat_members](../database.md#chat_members)). The room lock doesn't serialise pins of two different rooms by the same member, so pinning also takes a transaction-level advisory lock on the caller (`pg_advisory_xact_lock(hashtextextended('chat_pins:' || user_id, 0))`) after the room lock and before counting the pins: two concurrent pins can't both take the third slot.

## `POST /chats/{id}/read`

Marks the room read up to now. No body.

**Effects:** `chat_members.last_read_at = now()` for the caller. The room's row is locked first (`FOR KEY SHARE`), as in every chat write, so a send waits for the read instead of deadlocking with it. When others' text messages that aren't hidden from the caller were unread until now, the room's `chat_room_changes` row is touched, so the senders' chats update their read receipts through Realtime. Not for the recipient of a `pending` or `declined` request: their reading stays hidden unless they accept ([§ Message requests](#message-requests)). A read with nothing new touches nothing, so a chat screen that marks the room read on opening or reconnecting doesn't wake the others' chats.

**Responses:** `204`.
