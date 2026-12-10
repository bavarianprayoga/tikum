# Realtime

New chat messages reach open chat screens through Supabase Realtime **Postgres Changes** on `public.messages` (thesis §3.3.4a after Tabel 3.36, UC-08 step 6). Reactions and read receipts, which change no `messages` row, arrive the same way through `public.chat_room_changes` ([Reactions and reads](#reactions-and-reads)). Nothing else is realtime in v1. Lists (Social, Notifications, Sessions) refresh on open, on pull-to-refresh and when a push arrives.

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

- The app never writes through Realtime. Sending always goes through the API, which enforces blocks, message requests, archive state and attachment rules ([chats.md](api/chats.md#post-chatsidmessages)).
- Realtime reads the write-ahead log and checks the subscriber's access to each row with the `messages` select policy, `using (private.is_chat_member(chat_room_id))`. The membership lookup is a `security definer` function because `chat_members` has RLS with no policy, and a plain subquery in the policy would see no rows ([database.md § Row level security](database.md#row-level-security)). A user who isn't a member of the room receives nothing, even with a forged filter.
- The payload is the raw row (`id`, `chat_room_id`, `sender_id`, `kind`, `event`, `subject_id`, `content`, `sent_at`, `unsent_at`), not the API's [Message](api/objects.md#message) object. It has no sender profile and no attachments.

## Database setup

In the migration that creates `messages` (`create_chats`), together with the policy, its function and `grant select on public.messages to authenticated`:

```sql
alter publication supabase_realtime add table public.messages;
```

The default replica identity (primary key) is enough: Tikum subscribes to `INSERT` and `UPDATE`, and `UPDATE` payloads carry the full new row. `DELETE` isn't used (unsend is an `UPDATE`).

### Reactions and reads

A reaction lives in `message_reactions` and a read in `chat_members.last_read_at`, so neither changes a `messages` row. Publishing those tables would show members data they shouldn't see (who muted the room, or a request's recipient reading before they reply), and Postgres Changes can't filter `DELETE` events by room. Instead the API upserts one row per room in `chat_room_changes` (`chat_room_id`, `changed_at`) in the same transaction, when a reaction is set, changed or removed, and when `POST /chats/{id}/read` reads others' new messages ([chats.md § POST /chats/{id}/read](api/chats.md#post-chatsidread)). The migration `add_message_replies_reactions_hides` publishes the table with a members-only select policy like the one on `messages`:

```sql
alter publication supabase_realtime add table public.chat_room_changes;
```

The row says only that something in the room changed. A read that finds nothing new touches nothing, so two open chats marking the room read don't keep waking each other.

([Supabase: Postgres Changes](https://supabase.com/docs/guides/realtime/postgres-changes), [Realtime authorization](https://supabase.com/docs/guides/realtime/authorization))

## Subscribing from the app

One channel per open chat screen, removed when the screen closes (`app/lib/core/api/chat_live.dart`):

```dart
final channel = supabase
    .channel('chat:$roomId')
    .onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'messages',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'chat_room_id',
        value: roomId,
      ),
      callback: (_) => onChange(),
    )
    // Reactions and reads (same filter).
    .onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'chat_room_changes',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'chat_room_id',
        value: roomId,
      ),
      callback: (_) => onChange(),
    )
    .subscribe((status, _) {
      if (status == RealtimeSubscribeStatus.subscribed) onChange();
    });

// on dispose
supabase.removeChannel(channel);
```

([supabase_flutter: onPostgresChanges](https://supabase.com/docs/reference/dart/subscribe))

`supabase_flutter` sends the user's access token when it joins the channel and refreshes it with the session, so RLS sees the current user.

### Handling events

In v1 the payload is only a signal, and every event is handled the same way. On each `INSERT` or `UPDATE` in the room, of `messages` or `chat_room_changes`, the chat screen marks the room read and reloads it:

1. `POST /v1/chats/{room}/read`.
2. `GET /v1/chats/{room}`, for the members and read receipts.
3. `GET /v1/chats/{room}/messages`, every page, as [Message](api/objects.md#message) objects with sender profiles and attachments.

The Social tab's lists are refreshed too. New messages, system messages, attachments and unsends all appear through that reload. Attachments are inserted in the same transaction as the message, so they're present when the event arrives. An unsent message drops out of the list. The sender's own message comes back as an event too, so its app reloads once after the `POST` and once more on the event.

The API's `after={last_known_id}` parameter ([chats.md § GET /chats/{id}/messages](api/chats.md#get-chatsidmessages)) would fetch only the newer messages. v1 doesn't use it.

### Reconnects and gaps

Postgres Changes doesn't replay missed events. The chat screen runs the same reload when it opens, and again each time the channel status becomes `subscribed`: on the first join, after `channelError` or `timedOut`, and when the app returns from the background. `supabase_flutter` disconnects the socket when the app is paused and rejoins the channels when it resumes.

## Limits

| Limit | Value | Effect |
| --- | --- | --- |
| Concurrent connections | 200 on the free plan | One socket per app, shared by its channels. Only open chat screens hold a channel. |
| Messages per second | 100 on the free plan | Each insert to a watched room counts once per subscriber. |
| RLS checks | One per change per subscriber | Postgres Changes runs on a single thread and checks each row for each subscriber. Supabase advises Broadcast at large scale. |

([Supabase: Realtime limits](https://supabase.com/docs/guides/realtime/limits), [Postgres Changes: limitations](https://supabase.com/docs/guides/realtime/postgres-changes#limitations))

## Future option: Broadcast

If Postgres Changes becomes the bottleneck, the API can publish to a private Broadcast channel per room after commit (or a trigger can call `realtime.broadcast_changes`), with authorization in RLS policies on `realtime.messages` ([Supabase: Broadcast](https://supabase.com/docs/guides/realtime/broadcast), [Subscribing to database changes](https://supabase.com/docs/guides/realtime/subscribing-to-database-changes)). The event handling above stays the same. Typing indicators and presence would use the same channels. Neither is in v1.
