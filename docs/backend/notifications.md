# Notifications

What creates a notification, who receives it, and how push and email are delivered. Thesis: Fungsi 9 (notifikasi), Tabel 3.27 (`notifications`), Tabel 3.37 (jobs); design decisions 2 and 2.3. The feed endpoints are in [api/notifications.md](api/notifications.md).

## Channels

| Channel | What it carries | Controlled by |
| --- | --- | --- |
| In-app feed | Every notification, always (design decision 2.3) | Nothing. Rows are always created. |
| Push (FCM) | Notifications and chat messages | `notification_settings` (`push`, settings type) |
| Email | Notifications of the email-capable settings types | `notification_settings` (`email`, settings type). Provider TBD ([Email](#email)). |

Chat messages never create notification rows and never go by email ([Chat messages](#chat-messages)).

## How a notification is created

In the same transaction as the change that causes it:

1. Insert the `notifications` row with `content` rendered in the recipient's `profiles.language` (`en` or `id`) from a template for the type.
2. Enqueue `notification-delivery` with `{ notification_id }` in the same transaction ([jobs.md](jobs.md#notification-delivery)).

A rolled-back change therefore creates neither the row nor the push, and a retried request that changes nothing creates neither again ([conventions.md § Idempotency](api/conventions.md#idempotency-and-retries)).

In the code, `NotificationsService.notify(trx, notice, userIds)` drops the actor, reads the recipients' languages and the actor's display name in one query, renders the rows with `NotificationFactory` (`src/notifications/domain/notification-factory.ts`) and inserts them through `NotificationRepository.insert`, the only insert path.

**Implementation status.** Step 1 is implemented for the types the session and participation endpoints and the session jobs create: `session_updated`, `session_cancelled`, `request_expired`, `under_minimum`, `session_reminder`, `join_request`, `participant_joined`, `participant_left`, `request_approved`, `request_rejected`, `price_changed` and `invitation` (friend and reschedule invitations), and for `friend_request` and `friend_accepted`, which the friendship endpoints create ([api/social.md](api/social.md#post-friends)) without a session (`session_id` is `null`). Step 2 is implemented in `NotificationRepository.insert`, so every caller gets it: the insert returns the new ids and `JobScheduler.deliverNotifications` queues one `notification-delivery` job per row on the same transaction. The feed endpoints ([api/notifications.md](api/notifications.md)) are implemented in `NotificationsController`, with `NotificationQuery` (`src/notifications/data/notification.query.ts`) computing `needs_action` and `refs` in SQL on every read.

The caller never notifies themselves. When the actor is also a recipient (a host cancelling their own session), the actor is skipped.

## Types

Settings types are the Settings toggles (design decision 2.3). Tabs are the Notifications screen tabs (design decision 2). "Needs action" is computed when the feed is read ([Notification](api/objects.md#notification)).

| `type` | Tab | Settings type | Recipient | Created when | Push | Needs action |
| --- | --- | --- | --- | --- | --- | --- |
| `join_request` | sessions | `session_updates` | Host | Someone requests to join a `request` session | yes | While the request is `pending` and before the deadline |
| `participant_joined` | sessions | `session_updates` | Host | Someone joins directly or accepts an invitation | no | — |
| `participant_left` | sessions | `session_updates` | Host | A participant leaves | no | — |
| `request_approved` | sessions | `session_updates` | Requester | The host approves | yes | — |
| `request_rejected` | sessions | `session_updates` | Requester | The host rejects | yes | — |
| `request_expired` | sessions | `session_updates` | Requester | Still pending at the deadline | yes | — |
| `session_updated` | sessions | `session_updates` | Joined participants and pending requesters; at confirmation, the host too, unless the host's edit confirmed it | A regular edit that changes a field; the session is confirmed | yes | — |
| `price_changed` | sessions | `session_updates` | Remaining joined participants, the host included | Someone leaves a `split_total` session and `fee_per_person.current` rises (design decision 9) | yes | — |
| `session_cancelled` | sessions | `session_updates` | Joined participants and pending requesters; on a system cancellation, the host too | The host cancels; auto-cancel at the deadline; cancellation at start | yes | — |
| `under_minimum` | sessions | `session_updates` | Host | Deadline passed below the minimum, `auto_cancel` off (design decision 6) | yes | Until the host reschedules or cancels, or the session starts |
| `invitation` | sessions | `invitations` | Invitee | The host invites a friend; a reschedule invites old participants | yes | While the invitation is `pending` and valid |
| `session_reminder` | sessions | `reminders` | Host and joined participants | [Reminder jobs](jobs.md#session-reminder) | yes | — |
| `friend_request` | friends | `invitations` | Addressee | A friend request is sent | yes | While the request is `pending` |
| `friend_accepted` | friends | `invitations` | Requester | The request is accepted (design decision 17) | yes | — |
| `report_reviewed` | system | — | Reporter | *Reserved.* Needs the admin review tool (out of scope for v1) | — | — |
| `password_changed` | system | — | The user | *Reserved.* Password changes happen in Supabase Auth, not the API | — | — |
| `message_request_removed` | system | — | Sender | *Reserved.* Not specified yet | — | — |
| `terms_updated` | system | — | Everyone | *Reserved.* Needs an admin tool | — | — |

The System tab types come from design decision 2 and the app's mock data. They're in the `type` check constraint so the feed can show them, but no API code path creates them in v1.

"Push" is a proposal. Design decision 2 names request approved, session cancelled and price changed as the important ones that are also pushed. The table extends that to every type the recipient has to act on or would want to know about away from the app. Joins and leaves only appear in the feed, because a host of a 20-person session would otherwise get 20 pushes. Whether these defaults hold is part of design decision 18 ("which toggles are on by default").

The `recommendations` settings type has no notification type yet. The toggle exists in Settings (push only), but nothing in the design says what a recommendation notification is or when it's sent.

### Content templates

`content` is a complete sentence in the recipient's language, written when the row is created. It isn't re-rendered when the user changes language later. Examples (en / id):

| `type` | `en` | `id` |
| --- | --- | --- |
| `join_request` | Kevin asked to join Padel for Beginners. | Kevin ingin bergabung ke Padel for Beginners. |
| `request_approved` | Your request to join Padel for Beginners was approved. | Permintaanmu untuk bergabung ke Padel for Beginners disetujui. |
| `price_changed` | Padel for Beginners now costs Rp62.5k per person. | Padel for Beginners sekarang Rp62,5 rb per orang. |
| `under_minimum` | Morning Run 5K has 3 of 4 minimum participants. Reschedule or cancel it. | Morning Run 5K baru 3 dari minimal 4 peserta. Jadwalkan ulang atau batalkan. |

The implemented templates (`{when}` is "Sun 15 Nov at 19:00" / "Min, 15 Nov pukul 19.00", `{time}` the time alone; the counts include reserved spots; `{actor}` is the actor's `profiles.name`, `{fee}` the rupiah format below):

| `type` | Case | `en` | `id` |
| --- | --- | --- | --- |
| `session_updated` | Regular edit | The host updated {name}. | Host memperbarui {name}. |
| `session_updated` | Confirmed | {name} is confirmed for {when}. | {name} sudah dikonfirmasi untuk {when}. |
| `session_cancelled` | By the host | The host cancelled {name}. | Host membatalkan {name}. |
| `session_cancelled` | `under_minimum` (deadline or start) | {name} was cancelled because it didn't reach {min} participants. | {name} dibatalkan karena tidak mencapai minimal {min} peserta. |
| `request_expired` | | Your request to join {name} expired. | Permintaanmu untuk bergabung ke {name} kedaluwarsa. |
| `under_minimum` | | {name} has {filled} of {min} minimum participants. Reschedule or cancel it. | {name} baru {filled} dari minimal {min} peserta. Jadwalkan ulang atau batalkan. |
| `session_reminder` | `deadline_3h`, host | {name} has {filled} of {min} minimum participants. The deadline is {when}. | {name} sudah {filled} dari minimal {min} peserta. Batas konfirmasinya {when}. |
| `session_reminder` | `deadline_3h`, participant | You can leave {name} until {when}. | Kamu masih bisa keluar dari {name} sampai {when}. |
| `session_reminder` | `start_24h` | {name} starts {when}. | {name} dimulai {when}. |
| `session_reminder` | `start_1h` | {name} starts at {time} at {place}. | {name} dimulai pukul {time} di {place}. |
| `join_request` | | {actor} asked to join {name}. | {actor} ingin bergabung ke {name}. |
| `participant_joined` | Direct join, accepted invitation | {actor} joined {name}. | {actor} bergabung ke {name}. |
| `participant_left` | | {actor} left {name}. | {actor} keluar dari {name}. |
| `request_approved` | | Your request to join {name} was approved. | Permintaanmu untuk bergabung ke {name} disetujui. |
| `request_rejected` | | Your request to join {name} was declined. | Permintaanmu untuk bergabung ke {name} ditolak. |
| `price_changed` | | {name} now costs {fee} per person. | {name} sekarang {fee} per orang. |
| `invitation` | `source = friend` | {actor} invited you to {name}. | {actor} mengundangmu ke {name}. |
| `invitation` | `source = reschedule`, start time changed | {actor} rescheduled {old name} to {when}. | {actor} menjadwalkan ulang {old name} ke {when}. |
| `invitation` | `source = reschedule`, start time unchanged | {actor} replaced {old name} with a new session. | {actor} mengganti {old name} dengan sesi baru. |
| `friend_request` | | {actor} sent you a friend request. | {actor} ingin berteman denganmu. |
| `friend_accepted` | `PATCH /friends/{id}`, or a request back to the requester | {actor} accepted your friend request. | {actor} menerima permintaan pertemananmu. |

A reschedule invitation names the old session, which the invitee joined, and `{when}` is the new session's start; "rescheduled" is used only when the start moved (design decision 6.2). Its `session_id` is the new session.

`{fee}` is the new `fee_per_person.current` in rupiah, written short. `actor_id` of `price_changed` is the participant who left.

| Amount | Rule | `en` | `id` |
| --- | --- | --- | --- |
| below 1,000 | As is | Rp500 | Rp500 |
| 1,000 to 999,900 | Thousands with at most one decimal, rounded up to the next 100 | Rp62.5k (62,500), Rp41.7k (41,667), Rp50k | Rp62,5 rb, Rp41,7 rb, Rp50 rb |
| from 999,901 | Millions with at most one decimal, rounded up to the next 100,000 | Rp1M (999,901), Rp1.3M (1,250,000) | Rp1 jt, Rp1,3 jt |

Rounding up follows the shares themselves, which are rounded up to the next rupiah ([conventions.md § Money and numbers](api/conventions.md#money-and-numbers)): the text never shows less than a participant pays. A trailing `.0` is dropped. The numbers use `Intl.NumberFormat` (`en-GB` and `id-ID`, `maximumFractionDigits: 1`), so `id` has a decimal comma, and `rb` (*ribu*) and `jt` (*juta*) are the usual Indonesian abbreviations, written after a space as in the example above.

Dates carry no "today" or "tomorrow": the text isn't re-rendered, and a feed read days later would be wrong.

Times in `content` are formatted in Asia/Jakarta with `Intl.DateTimeFormat` (`en-GB` and `id-ID`, `timeZone: 'Asia/Jakarta'`) ([conventions.md § Time](api/conventions.md#time)). Final copy follows the UI wording in Figma and the helper-text rules, not this table.

## Push (FCM)

Firebase Cloud Messaging through the [Firebase Admin SDK](https://firebase.google.com/docs/cloud-messaging/send/admin-sdk) (`firebase-admin`), HTTP v1 API.

### Delivery

`notification-delivery` loads the notification, the recipient's settings and their `device_tokens`, then:

1. Skips push when `push` is off for the type's settings type, the type has "Push: no", or the user has no tokens.
2. Sends one message per token with `getMessaging().sendEach(messages)` (up to 500 per call).
3. Deletes tokens that answer `messaging/registration-token-not-registered` or `messaging/invalid-registration-token` ([FCM: error codes](https://firebase.google.com/docs/cloud-messaging/error-codes), [manage tokens](https://firebase.google.com/docs/cloud-messaging/manage-tokens)).
4. Throws on `messaging/internal-error`, `messaging/server-unavailable` and quota errors, so pg-boss retries.

Any other per-message error code is left alone: the token stays and the job succeeds. When step 4 throws, the tokens of step 3 are already deleted, and the retry sends to every remaining token again.

In the code, `NotificationsService.deliver` is the handler and `NotificationsService.push` does steps 2–4 for both delivery jobs. The messages are built in `src/notifications/domain/push.ts` and sent through the `PushSender` port, whose adapter `FirebasePushSender` (`src/notifications/infra/`) creates the Firebase app from `FIREBASE_SERVICE_ACCOUNT` on the first send, so the API starts with any non-empty value ([architecture.md § Configuration](architecture.md#configuration)). Tests replace the port with a fake. A recipient without a `notification_settings` row for the settings type gets no push.

FCM expires the tokens of devices that have been inactive for 270 days. The app re-registers its token on every start ([me.md](api/me.md#put-medevice-token)), so `updated_at` is the last time the device used Tikum.

### Message format

As passed to `sendEach` (Admin SDK field names; the HTTP v1 JSON uses `channel_id` and `HIGH`):

```ts
{
  token,
  notification: {
    title: 'Padel for Beginners',
    body: 'Your request to join Padel for Beginners was approved.',
  },
  data: {
    type: 'request_approved',
    notification_id: 'c2d9…',
    session_id: '5a1f…',
  },
  android: {
    priority: 'high',
    notification: {
      channelId: 'session_updates',
      tag: 'session:5a1f…',
    },
  },
}
```

| Field | Rule |
| --- | --- |
| `notification.title` | The session name, or "Tikum" for types without a session. |
| `notification.body` | The row's `content`. |
| `data` | String values only (FCM requirement). `type`, `notification_id`, and whichever of `session_id`, `chat_room_id`, `message_id`, `user_id` the app needs to open the right screen. |
| `android.notification.channelId` | The settings type. The app creates one Android notification channel per settings type, so users can also tune them in Android settings. |
| `android.notification.tag` | Groups related notifications so a newer one replaces the older in the tray: `session:{id}` for session types, `chat:{room}` for messages. |
| `android.priority` | `high` for every type the user has to act on, and for chat messages. `normal` otherwise. |

A message with a `notification` block is shown by Android when the app is in the background or killed. In the foreground, `firebase_messaging` hands it to the app, which shows an in-app banner or nothing when the user is already on that screen ([frontend/architecture.md](../frontend/architecture.md#push-notifications)). ([FCM: message types](https://firebase.google.com/docs/cloud-messaging/customize-messages/set-message-type), [Android message options](https://firebase.google.com/docs/reference/fcm/rest/v1/projects.messages#androidnotification))

## Chat messages

Design decision 2: the Inbox is the only place for messages. A message therefore creates no notification row and no email, only push, through `chat-message-push` ([jobs.md](jobs.md#chat-message-push)).

| Recipient | Push |
| --- | --- |
| Members of the room except the sender | Yes, when `messages` push is on and the room isn't muted (`chat_members.is_muted`) |
| A member who blocked the sender (session and group chats) | No |
| Recipient of a pending message request | One push for the first message ("Kevin wants to send you a message"), none for further messages in the same request |
| Sender of a pending message request | Never learns the request was read (design decision 2.2), and gets no push about it |

Format: title is the room name (session name, group name, or the sender's name for direct messages), body is "Kevin: Parking is behind the hall." in groups and session chats, or the text alone in direct messages. Media without a caption reads "Photo", "Video" or "3 items" (design decision 16). A body over 1,000 bytes is cut between characters and ends with "…": FCM rejects a message over 4,096 bytes, and `content` holds up to 4,000 characters. `data` = `{ type: "message", chat_room_id, message_id }`. `tag` = `chat:{chat_room_id}`, so a room has one entry in the tray. `channelId` = `messages`.

Push is skipped for members who have the room open, as far as the API can know: when `chat_members.last_read_at ≥ sent_at` by the time the job runs (the app marks the room read while it's on screen).

## Email

Design decision 2.3: email covers Session updates, Reminders, and Invitations & friend requests. Messages and Recommendations are push only. The `notification_settings` check constraint enforces that no email row exists for the other two ([database.md](database.md#notification_settings)).

Undecided:

- **Provider.** Supabase Auth's SMTP setting only sends Auth emails (confirmation, password reset, magic links). Notification email needs its own transactional provider, called from `notification-delivery` through an `EmailSender` port.
- **Defaults** of the email toggles, and the **unsubscribe link** in each email (design decision 18). One-click unsubscribe ([RFC 8058](https://www.rfc-editor.org/rfc/rfc8058)) is expected by Gmail and Yahoo for bulk senders.
- **Which types within a settings type** are emailed. Sending every `session_updated` by email would be noisy. A reasonable cut is `session_cancelled`, `invitation`, `friend_request`, the `start_24h` reminder, and confirmation.

Until a provider is chosen, the email settings are stored and returned, and nothing is sent.

## References

- [Firebase Admin SDK: send messages](https://firebase.google.com/docs/cloud-messaging/send/admin-sdk)
- [FCM HTTP v1: Message resource](https://firebase.google.com/docs/reference/fcm/rest/v1/projects.messages)
- [FCM: best practices for registration token management](https://firebase.google.com/docs/cloud-messaging/manage-tokens)
- [Android: notification channels](https://developer.android.com/develop/ui/views/notifications/channels)
- [FlutterFire: Cloud Messaging](https://firebase.google.com/docs/cloud-messaging/flutter/client)
