# Realtime

New chat messages reach open chat screens through Supabase Realtime **Postgres Changes** on `public.messages` (thesis §3.3.4a after Tabel 3.36, UC-08 step 6). Nothing else is realtime in v1. Lists (Inbox, Notifications, Sessions) refresh on open, on pull-to-refresh and when a push arrives.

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

([Supabase: Postgres Changes](https://supabase.com/docs/guides/realtime/postgres-changes), [Realtime authorization](https://supabase.com/docs/guides/realtime/authorization))

## Subscribing from the app

One channel per open chat screen, removed when the screen closes:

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
      callback: (payload) => onChange(payload.eventType, payload.newRecord),
    )
    .subscribe();

// on dispose
await supabase.removeChannel(channel);
```

([supabase_flutter: onPostgresChanges](https://supabase.com/docs/reference/dart/subscribe))

`supabase_flutter` sends the user's access token when it joins the channel and refreshes it with the session, so RLS sees the current user.

### Handling events

| Event | App action |
| --- | --- |
| `INSERT`, `sender_id` = me | Already shown from the `POST` response (matched by the client-generated `id`). Ignore. |
| `INSERT`, plain text, sender known | Insert into the list from the payload. |
| `INSERT`, `kind = system`, sender and `subject_id` known | Insert the event line from `event` ([chats.md § System messages](api/chats.md#system-messages)). |
| `INSERT` with attachments, or unknown sender or subject | `GET /v1/chats/{room}/messages?after={last_known_id}` and merge by `id`. Attachments are inserted in the same transaction as the message, so they're present when the event arrives. |
| `UPDATE` with `unsent_at` set | Replace the bubble with "Message unsent". `content` is `null` in the payload. |

Then `POST /v1/chats/{room}/read` while the screen is in the foreground.

### Reconnects and gaps

Postgres Changes doesn't replay missed events. When the channel status returns to `subscribed` after `channelError`, `timedOut` or the app returning from the background, the app fetches `GET /v1/chats/{room}/messages?after={last_known_id}` and merges by `id`. The same call runs when the screen opens, after the initial page.

## Limits

| Limit | Value | Effect |
| --- | --- | --- |
| Concurrent connections | 200 on the free plan | One socket per app, shared by its channels. Only open chat screens hold a channel. |
| Messages per second | 100 on the free plan | Each insert to a watched room counts once per subscriber. |
| RLS checks | One per change per subscriber | Postgres Changes runs on a single thread and checks each row for each subscriber. Supabase advises Broadcast at large scale. |

([Supabase: Realtime limits](https://supabase.com/docs/guides/realtime/limits), [Postgres Changes: limitations](https://supabase.com/docs/guides/realtime/postgres-changes#limitations))

## Future option: Broadcast

If Postgres Changes becomes the bottleneck, the API can publish to a private Broadcast channel per room after commit (or a trigger can call `realtime.broadcast_changes`), with authorization in RLS policies on `realtime.messages` ([Supabase: Broadcast](https://supabase.com/docs/guides/realtime/broadcast), [Subscribing to database changes](https://supabase.com/docs/guides/realtime/subscribing-to-database-changes)). The event handling above stays the same. Typing indicators and presence would use the same channels. Neither is in v1.
