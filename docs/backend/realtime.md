# Realtime

New chat messages reach open chat screens through Supabase Realtime **Postgres Changes** on `public.messages` (thesis §3.3.4a after Tabel 3.36, UC-08 step 6). Reactions, read receipts and pins in direct rooms, which change no `messages` row, arrive the same way through `public.chat_room_changes` ([Reactions and reads](#reactions-and-reads)). The typing indicator is a **Broadcast** on the same channel ([Typing](#typing)). Nothing else is realtime in v1. Lists (Social, Notifications, Sessions) refresh on open, on pull-to-refresh and when a push arrives.

Push (FCM) covers closed apps only and can't carry chat on its own: it stores nothing, Android may delay or reorder deliveries, and a message is limited to 4 KB ([FCM: message options](https://firebase.google.com/docs/cloud-messaging/concept-options)). The database is the source of truth for messages, and a tapped push opens the chat, which loads from the API.

## How it works

```mermaid
sequenceDiagram
    participant A as Sender app
    participant API
    participant DB as Postgres
    participant RT as Supabase Realtime
    participant B as Member app (chat open)
    B->>RT: subscribe postgres_changes messages, chat_room_id=eq.{room}
    A->>API: POST /v1/chats/{room}/messages
    API->>DB: INSERT messages (+ attachments) in one transaction
    DB-->>RT: WAL change via publication supabase_realtime
    RT->>RT: check RLS for each subscriber
    RT-->>B: INSERT payload (the row)
    API-->>A: 201 Message
```

- The app never writes data through Realtime. Sending always goes through the API, which enforces blocks, message requests, archive state and attachment rules ([chats.md](api/chats.md#post-chatsidmessages)). The only thing the app sends through Realtime is typing, which stores nothing and is checked against the same rules in SQL ([Typing](#typing)).
- Realtime reads the write-ahead log and checks the subscriber's access to each row with the `messages` select policy, `using (private.is_chat_member(chat_room_id) and not private.is_message_hidden(id))`: a message hidden from a member (a blocked sender's, [chats.md § Blocks](api/chats.md#blocks), or one they deleted for themselves) never reaches their device. The hide row is written in the same transaction as the message, so it's there when Realtime checks. The membership lookup is a `security definer` function because `chat_members` has RLS with no policy, and a plain subquery in the policy would see no rows ([database.md § Row level security](database.md#row-level-security)). A user who isn't a member of the room receives nothing, even with a forged filter. Nor does a suspended or deleted account, whose token works until it expires: `is_chat_member` also needs a live profile that isn't suspended, as `ProfileGuard` does on the API ([database.md § Row level security](database.md#row-level-security)).
- The payload is the raw row (`id`, `chat_room_id`, `sender_id`, `kind`, `event`, `subject_id`, `content`, `mention_ranges`, `reply_to_id`, `is_forwarded`, `location_lat`, `location_lng`, `location_name`, `location_address`, `sent_at`, `edited_at`, `unsent_at`, `is_removed`), not the API's [Message](api/objects.md#message) object. It has no sender profile and no attachments.

## Database setup

In the migration that creates `messages` (`create_chats`), together with the policy, its function and `grant select on public.messages to authenticated`:

```sql
alter publication supabase_realtime add table public.messages;
```

The default replica identity (primary key) is enough: the app subscribes to every event, but only `INSERT` and `UPDATE` happen, and `UPDATE` payloads carry the full new row. `DELETE` isn't used (unsend and edits are `UPDATE`s).

### Reactions and reads

A reaction lives in `message_reactions` and a read in `chat_members.last_read_at`, so neither changes a `messages` row. Publishing those tables would show members data they shouldn't see (who muted the room, or a request's recipient reading before they reply), and Postgres Changes can't filter `DELETE` events by room. Instead the API upserts one row per room in `chat_room_changes` (`chat_room_id`, `changed_at`) in the same transaction, when a reaction is set, changed or removed, when a direct room's pin is set or any room's pin is removed ([chats.md § Pinned message](api/chats.md#pinned-message); a new pin in a group or session chat adds a `message_pinned` line instead), and when `POST /chats/{id}/read` reads others' new messages ([chats.md § POST /chats/{id}/read](api/chats.md#post-chatsidread)), except the read of a request's recipient who hasn't accepted it, which stays hidden. The migration `add_message_replies_reactions_hides` publishes the table with a members-only select policy like the one on `messages`:

```sql
alter publication supabase_realtime add table public.chat_room_changes;
```

The row says only that something in the room changed. A read that finds nothing new touches nothing, and the chat screen marks the room read only for new messages, not for a `chat_room_changes` event ([Handling events](#handling-events)), so one new message costs each open chat one read.

([Supabase: Postgres Changes](https://supabase.com/docs/guides/realtime/postgres-changes), [Realtime authorization](https://supabase.com/docs/guides/realtime/authorization))

## Subscribing from the app

One private channel per open chat screen, removed when the screen closes (`app/lib/core/api/chat_live.dart`). It carries the Postgres Changes and the typing Broadcast; a second channel on the same topic would collide with it on the socket:

```dart
final channel = supabase
    .channel('chat:$roomId', opts: const RealtimeChannelConfig(private: true))
    .onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'messages',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'chat_room_id',
        value: roomId,
      ),
      callback: (change) {
        final row = change.newRecord;
        if (change.eventType == PostgresChangeEvent.insert &&
            row['kind'] == 'text') {
          onMessage(row['id'] as String);
        } else {
          onRoomChange();
        }
      },
    )
    // Reactions, pins and reads (same filter).
    .onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'chat_room_changes',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'chat_room_id',
        value: roomId,
      ),
      callback: (change) => onRoomChange(
        DateTime.tryParse('${change.newRecord['changed_at']}'),
      ),
    )
    .onBroadcast(event: 'typing', callback: onTyping)
    .subscribe((status, _) {
      if (status == RealtimeSubscribeStatus.subscribed) onRoomChange();
    });

// while typing, at most every 3 s; typing: false on send, clear and close
channel.sendBroadcastMessage(
  event: 'typing',
  payload: {'user_id': meId, 'typing': true},
);

// on dispose
supabase.removeChannel(channel);
```

([supabase_flutter: onPostgresChanges](https://supabase.com/docs/reference/dart/subscribe), [Realtime Authorization](https://supabase.com/docs/guides/realtime/authorization))

`supabase_flutter` sends the user's access token when it joins the channel and refreshes it with the session, so RLS sees the current user. It skips the session a password reset link starts (`passwordRecovery`), so `SupabaseChatLive` passes that token on itself.

### Handling events

The payload is only a signal: the messages themselves come from the API, as [Message](api/objects.md#message) objects with sender profiles and attachments. An open chat holds the latest messages and the older pages the user scrolled to, never the whole history, and an event loads as little as it can:

| Event | The chat screen |
| --- | --- |
| `INSERT` of a text message | `GET /v1/chats/{room}/messages?after={newest loaded id}`, unless that message is loaded already. If it brings messages from others while the chat is in view, `POST /v1/chats/{room}/read`; otherwise once the chat is in view again. |
| `UPDATE` of a message (an edit or unsend), `INSERT` of a system message | A reload: `GET /v1/chats/{room}`, for the members, the pin and the read receipts, and as many of the latest messages as were loaded, up to 100 per page. |
| `chat_room_changes` | `GET /v1/chats/{room}`. If the change was a read, that's all; otherwise the messages too, as in a reload. |

- **`after` misses nothing.** Messages are inserted under the room's row lock, so one stored later always sorts later ([chats.md § GET /chats/{id}/messages](api/chats.md#get-chatsidmessages)). Attachments are inserted in the same transaction as the message, so they're present when the event arrives.
- **My own message** comes back as an event, often before its `POST` is answered. The event and the outbox share one request for it.
- **Bursts.** A chat has at most one reload running and one waiting, however many events come in.
- **Which change was a read.** A read stores its time in one transaction as the reader's `last_read_at` and as the row's `changed_at`, so the app looks for the event's `changed_at` among the room's `members`, to the millisecond, which is all the API answers. A read changes only the ticks, and those come from the room. Whenever the app can't be sure, the messages load too: no member has that time (a reaction, a pin, or a read that a newer one replaced), the event has none, or the room couldn't load. So they do when they were loaded over 50 minutes ago, as their signed URLs last an hour ([storage.md § Reading files](storage.md#reading-files)).
- **Reads.** A `chat_room_changes` event never marks the room read: a reaction, a pin or someone else's read brings no new message. Marking it read there would let one new message in a room with k open chats cause k reads, each touching the row and waking the k chats again: k² more reads and reloads.
- **Lists.** The Social tab's lists are refreshed too, once the chat has finished sliding in: until then they are on screen and would load behind it.

### Reconnects and gaps

Postgres Changes doesn't replay missed events. The chat screen runs the same reload each time the channel status becomes `subscribed`: on the first join, after `channelError` or `timedOut`, and when the app returns from the background. `supabase_flutter` disconnects the socket when the app is paused and rejoins the channels when it resumes.

## Typing

"typing…" in a direct chat, "Bima is typing…" in a group or session chat, as in WhatsApp, where "people online in a chat with you can see when you're typing" ([WhatsApp: About last seen and online](https://faq.whatsapp.com/419827870318306)). It goes from app to app as a Realtime **Broadcast** event on the chat's private channel: nothing passes through the API and nothing is stored ([Supabase: Broadcast](https://supabase.com/docs/guides/realtime/broadcast)).

| Step | |
| --- | --- |
| Send | Event `typing`, payload `{ "user_id": "<sender>", "typing": true }`, at most every 3 s while the composer has text and focus; `typing: false` on send, when the field is cleared, and when the chat closes. `self` stays off, so the sender doesn't get their own. |
| Show | For 5 s after the last `true` from another member, under the room's header. The name comes from the room's `members` ([objects.md § ChatRoom](api/objects.md#chatroom)); a `user_id` that isn't a member is ignored, since Broadcast passes on whatever payload a member sends. |

### Authorization

The channel is private, so Realtime checks RLS policies on `realtime.messages` for the topic before it lets a client join or send ([Supabase: Realtime Authorization](https://supabase.com/docs/guides/realtime/authorization)). The migration `add_chat_live_status` adds two, through `security definer` functions in the schema `private`, as for `messages`:

| Policy | Rule | Why |
| --- | --- | --- |
| select ("chat members receive typing") | `extension = 'broadcast'` and `private.can_read_chat_topic(realtime.topic())`: the topic is `chat:{uuid}` and the caller is a member of that room, with a live profile that isn't suspended. | Realtime refuses a private join without read access, and the same channel carries the Postgres Changes, so membership must be enough, also in archived rooms and across a block. |
| insert ("chat members who may send type") | `extension = 'broadcast'` and `private.can_type_in_chat_topic(realtime.topic())`: a member with a live profile that isn't suspended, of a room that isn't archived; in a direct room also no block either way, a request that isn't `declined`, and not the recipient of a `pending` request. | The send rules of [chats.md § POST /chats/{id}/messages](api/chats.md#post-chatsidmessages). The recipient of a pending request doesn't show typing, as their reading stays hidden until they reply ([chats.md § Message requests](api/chats.md#message-requests)). Blocks don't apply to group and session chats ([chats.md § Blocks](api/chats.md#blocks)). |

A send the insert policy refuses is dropped by Realtime without an error to the sender, so a blocked user can't tell from it ([§ Blocks](api/chats.md#blocks)). Both functions match the topic in a `case` before casting it to `uuid`, since PostgreSQL may evaluate the operands of `and` in any order ([PostgreSQL: expression evaluation rules](https://www.postgresql.org/docs/current/sql-expressions.html#SYNTAX-EXPRESS-EVAL)).

Realtime evaluates the policies once per join and caches the result for the connection, until the client sends a new access token ([Supabase: Realtime Authorization § Updating RLS policies](https://supabase.com/docs/guides/realtime/authorization#updating-rls-policies)). A block or a suspension made while the chat is open therefore stops typing when the channel rejoins or the token refreshes (`jwt_expiry` 3600 s), at the latest. The same goes for a member who leaves: until then, a channel they keep open still receives typing. New messages stop at once: Realtime checks the `messages` policy for each change.

The integration tests check both functions and both policies as `authenticated` with `request.jwt.claims` and `realtime.topic` set, the way Realtime evaluates them (`api/test/integration/messages-rls.integration-spec.ts`). CI starts Supabase without the Realtime service, but `supabase start` still runs Realtime's migrations, so `realtime.messages` exists there.

## Limits

| Limit | Value | Effect |
| --- | --- | --- |
| Concurrent connections | 200 on the free plan | One socket per app, shared by its channels. Only open chat screens hold a channel. |
| Messages per second | 100 on the free plan | Each insert or update in a watched room, of `messages` or `chat_room_changes`, counts once per subscriber, and so does each typing event. Typing is at most one event per 3 s per typing member. |
| RLS checks | One per change per subscriber | Postgres Changes runs on a single thread and checks each row for each subscriber. Supabase advises Broadcast at large scale. |

([Supabase: Realtime limits](https://supabase.com/docs/guides/realtime/limits), [Postgres Changes: limitations](https://supabase.com/docs/guides/realtime/postgres-changes#limitations))

## Future option: Broadcast for messages

If Postgres Changes becomes the bottleneck, the API can publish to the room's private channel after commit (or a trigger can call `realtime.broadcast_changes`), with authorization in the RLS policies on `realtime.messages` that typing already uses ([Supabase: Broadcast](https://supabase.com/docs/guides/realtime/broadcast), [Subscribing to database changes](https://supabase.com/docs/guides/realtime/subscribing-to-database-changes)). The event handling above stays the same. Presence isn't used: online status comes from the API ([me.md § Last seen](api/me.md#last-seen)).
