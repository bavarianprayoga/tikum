# Notifications

What creates a notification, who receives it, and how push is delivered. Thesis: Fungsi 9 (notifikasi), Tabel 3.31 (`notifications`), Tabel 3.39 (jobs). The feed endpoints are in [api/notifications.md](api/notifications.md).

## Channels

| Channel | What it carries | Controlled by |
| --- | --- | --- |
| In-app feed | Every notification, always | Nothing. Rows are always created. |
| Push (FCM) | Notifications and chat messages | `notification_settings` (settings type) |

Tikum sends no email notifications: Firebase Cloud Messaging only sends push, and email would need a mail provider, a verified sender and an unsubscribe link, while push and the feed already carry every notification. The account's email address is for signing in only. Chat messages never create notification rows ([Chat messages](#chat-messages)).

## How a notification is created

In the same transaction as the change that causes it:

1. Insert the `notifications` row with `content` rendered from a template for the type.
2. Enqueue `notification-delivery` with `{ notification_id }` in the same transaction ([jobs.md](jobs.md#notification-delivery)), for a type that is pushed ("Push: yes" in [Types](#types)). A feed-only type gets no job.

A rolled-back change therefore creates neither the row nor the push, and a retried request that changes nothing creates neither again ([conventions.md § Idempotency](api/conventions.md#idempotency-and-retries)).

In the code, `NotificationsService.notify(trx, notice, userIds)` drops the actor, reads the recipients and the actor's display name in one query, renders the rows with `NotificationFactory` (`src/notifications/domain/notification-factory.ts`) and inserts them through `NotificationRepository.insert`, the only insert path. It does this per 500 recipients: a multi-row insert takes a bind parameter per column and row, and Postgres allows at most 65,535 per statement ([PostgreSQL: protocol message formats, Bind](https://www.postgresql.org/docs/current/protocol-message-formats.html)), which a single insert would pass at about 13,000 recipients, for `session_recommended` or `terms_updated`. Each chunk's `notification-delivery` jobs are queued with its insert, so their insert is bounded too.

**Implementation status.** Step 1 is implemented for the types the session and participation endpoints and the session jobs create: `session_updated`, `session_cancelled`, `request_expired`, `under_minimum`, `session_reminder`, `session_recommended`, `join_request`, `participant_joined`, `participant_left`, `request_approved`, `request_rejected`, `price_changed` and `invitation` (friend and reschedule invitations), for `friend_request` and `friend_accepted`, which the friendship endpoints create ([api/social.md](api/social.md#post-friends)) without a session (`session_id` is `null`), and for the System types `password_changed`, `report_reviewed`, `account_warning` and `terms_updated`, without a session or an actor. Step 2 is implemented in `NotificationRepository.insert`, so every caller gets it: the insert returns the new ids and types, and `JobScheduler.deliverNotifications` queues one `notification-delivery` job per row whose type `pushSettingsType` (`src/notifications/domain/push.ts`) maps to a settings type, on the same transaction. It isn't called when no row is pushed. The feed endpoints ([api/notifications.md](api/notifications.md)) are implemented in `NotificationsController`, with `NotificationQuery` (`src/notifications/data/notification.query.ts`) computing `needs_action` and `refs` in SQL on every read.

The caller never notifies themselves. When the actor is also a recipient (a host cancelling their own session), the actor is skipped.

## Types

Settings types are the push toggles in [Settings](../frontend/app-structure.md#settings). Tabs are the Notifications screen tabs ([app-structure.md § Navigation](../frontend/app-structure.md#navigation)). "Needs action" is computed when the feed is read ([Notification](api/objects.md#notification)).

| `type` | Tab | Settings type | Recipient | Created when | Push | Needs action |
| --- | --- | --- | --- | --- | --- | --- |
| `join_request` | sessions | `session_updates` | Host | Someone requests to join a `request` session | yes | While the request is `pending` and before the deadline |
| `participant_joined` | sessions | `session_updates` | Host | Someone joins directly or accepts an invitation | no | — |
| `participant_left` | sessions | `session_updates` | Host | A participant leaves, also by deleting their account | no | — |
| `request_approved` | sessions | `session_updates` | Requester | The host approves | yes | — |
| `request_rejected` | sessions | `session_updates` | Requester | The host rejects | yes | — |
| `request_expired` | sessions | `session_updates` | Requester | Still pending at the deadline | yes | — |
| `session_updated` | sessions | `session_updates` | Joined participants and pending requesters; at confirmation, the host too, unless the host's edit confirmed it | A regular edit that changes a field; the session is confirmed | yes | — |
| `price_changed` | sessions | `session_updates` | Remaining joined participants, the host included | Someone leaves a `split_total` session and `fee_per_person.current` rises | yes | — |
| `session_cancelled` | sessions | `session_updates` | Joined participants, pending requesters and pending invitees; on a system cancellation, the host too; on a removal, not the host | The host cancels or deletes their account; auto-cancel at the deadline; cancellation at start; a removal by a report decision (`cli.ts review-report`, [api/social.md § Reviewing reports](api/social.md#reviewing-reports)) | yes | — |
| `under_minimum` | sessions | `session_updates` | Host | Deadline passed below the minimum, `auto_cancel` off | yes | Until the host reschedules or cancels, or the session starts |
| `invitation` | sessions | `invitations` | Invitee | The host invites a friend; a reschedule invites old participants and pending invitees | yes | While the invitation is `pending` and valid |
| `session_reminder` | sessions | `reminders` | Host and joined participants; the deadline and attendance reminders the host only | [Reminder jobs](jobs.md#session-reminder) | yes | — |
| `session_recommended` | sessions | `recommendations` | Users it suits ([§ Recommendations](#recommendations)) | A session is published: created open, a draft published, or a reschedule's replacement | yes | — |
| `friend_request` | friends | `invitations` | Addressee | A friend request is sent, unless the same requester's last one is under 24 hours old ([api/social.md § POST /friends](api/social.md#post-friends)) | yes | While the request is `pending` |
| `friend_accepted` | friends | `invitations` | Requester | The request is accepted | yes | — |
| `report_reviewed` | system | — | Each reporter of the closed reports, unless their account is deleted | A developer reviews a report: `cli.ts review-report` closes every pending report on its target ([api/social.md § Reviewing reports](api/social.md#reviewing-reports)) | no | — |
| `account_warning` | system | — | The offender, unless their account is deleted | A developer reviews a report with `warn`: `cli.ts review-report` | no | — |
| `password_changed` | system | — | The user | [`POST /me/password-changed`](api/me.md#post-mepassword-changed), which the app calls after changing the password in Supabase Auth | no | — |
| `message_request_removed` | system | — | Sender | *Reserved.* Not specified yet | — | — |
| `terms_updated` | system | — | Every user whose account isn't deleted | A developer runs the broadcast: `cli.ts notify-terms-updated` | no | — |

The System tab types come from the Notifications screen ([app-structure.md § Navigation](../frontend/app-structure.md#navigation)) and the app's mock data, and `account_warning` from report moderation. They are account notices: `session_id` and `actor_id` are `null`, and none is pushed. Tikum has no moderation panel, so the development team reviews reports and announces terms changes with the commands of `src/cli.ts`, not with endpoints ([README.md § Developer commands](../../README.md#developer-commands)):

| Command | Effects |
| --- | --- |
| `review-report <report_id> <decision>` | One transaction: every `pending` report on the report's target is closed with the `decision`, and each reporter whose profile isn't deleted gets `report_reviewed`. `warn` also sends the offender `account_warning`; a removed session sends `session_cancelled` to its participants (below). Prints `reviewed` with the number of reports closed, `already_reviewed` (no second notice) or `not_found` (exit code 1). A deleted reporter's report is still closed: account deletion deleted their notifications, and a new row would never be read. The decisions: [api/social.md § Reviewing reports](api/social.md#reviewing-reports). |
| `notify-terms-updated` | One transaction: `terms_updated` to every profile with `deleted_at is null`, through `NotificationsService.notify`. A failed run creates nothing and can be rerun. Prints the number of users notified. |

`message_request_removed` is in the `type` check constraint so the feed can show it, but nothing creates it. Removing a message request would need someone to find the ones that break the rules: Tikum has no automated message filtering, and the development team doesn't read message requests one by one. What removal would do to the room isn't specified either.

"Push" is a proposal: every type the recipient has to act on or would want to know about away from the app, such as request approved, session cancelled and price changed. Joins and leaves only appear in the feed, because a host of a 20-person session would otherwise get 20 pushes. Whether these defaults hold is an [open item](../README.md#open-items).

### Recommendations

`session_recommended` tells a user about a new session they'd likely join, in the same transaction that publishes it (`SessionsService.publish`, so a reschedule's replacement counts too). A user gets it when all of these hold:

| Rule | Why |
| --- | --- |
| The session's category is one of their interests | The Home `recommended` rule ([sessions.md § GET /home](api/sessions.md#get-home)). |
| The centre of their home district is within 10 km of the venue | A server-side notification has no live location; the home district is Home's fallback origin. Users without a home district get none. 10 km is the top of the most common answer (5–10 km) in the requirements questionnaire to how far people would travel for an activity. |
| They got fewer than 2 in the last 24 hours | At most 2 a day, an [open item](../README.md#open-items). The count isn't locked, so two publishes committing at the same moment can both pass it. |
| Not the host, not deleted, not blocked either way with the host, a friend of the host for a `friend_only` session | As for Home's feed candidates ([sessions.md § GET /home](api/sessions.md#get-home)), which add the `friend_only` rule to the session's [visibility](api/sessions.md#visibility). |
| Not joined in the session a reschedule replaces | They get the reschedule `invitation` instead. |

The actor is the host. The row opens the session (`session_id`). As for every type, the feed row is created whatever the settings, and the `recommendations` toggle (off by default, [me.md § Notification settings](api/me.md#notification-settings)) decides only the push.

### Content templates

`content` is a complete English sentence, written when the row is created. Examples:

| `type` | Example |
| --- | --- |
| `join_request` | Kevin asked to join Padel for Beginners. |
| `request_approved` | Your request to join Padel for Beginners was approved. |
| `price_changed` | Padel for Beginners now costs Rp62.5k per person. |
| `under_minimum` | Morning Run 5K has 3 of 4 minimum participants. Reschedule or cancel it. |

The implemented templates (`{when}` is "Sun 15 Nov at 19:00", `{time}` the time alone; the counts include reserved spots; `{actor}` is the actor's `profiles.name`, `{fee}` the rupiah format below):

| `type` | Case | Template |
| --- | --- | --- |
| `session_updated` | Regular edit | The host updated {name}. |
| `session_updated` | Confirmed | {name} is confirmed for {when}. |
| `session_cancelled` | By the host, `account_deleted` included | The host cancelled {name}. |
| `session_cancelled` | `under_minimum` (deadline or start) | {name} was cancelled because it didn't reach {min} participants. |
| `session_cancelled` | `removed` (a report decision) | Tikum removed {name}. |
| `request_expired` | | Your request to join {name} expired. |
| `under_minimum` | | {name} has {filled} of {min} minimum participants. Reschedule or cancel it. |
| `session_reminder` | `deadline_3h` | {name} has {filled} of {min} minimum participants. The deadline is {when}. |
| `session_reminder` | `start_72h`, `start_24h` | {name} starts {when}. |
| `session_reminder` | `start_1h` | {name} starts at {time} at {place}. |
| `session_reminder` | `attendance` | Mark who came to {name}. |
| `session_recommended` | | New near you: {name}, {when} at {place}. |
| `join_request` | | {actor} asked to join {name}. |
| `participant_joined` | Direct join, accepted invitation | {actor} joined {name}. |
| `participant_left` | Leave | {actor} left {name}. Reason: {reason} |
| `participant_left` | Account deleted | Deleted user left {name}. |
| `request_approved` | | Your request to join {name} was approved. |
| `request_rejected` | | Your request to join {name} was declined. |
| `price_changed` | | {name} now costs {fee} per person. |
| `invitation` | `source = friend` | {actor} invited you to {name}. |
| `invitation` | `source = reschedule`, start time changed | {actor} rescheduled {old name} to {when}. |
| `invitation` | `source = reschedule`, start time unchanged | {actor} replaced {old name} with a new session. |
| `friend_request` | | {actor} sent you a friend request. |
| `friend_accepted` | `PATCH /friends/{id}`, or a request back to the requester | {actor} accepted your friend request. |
| `password_changed` | | You're signed out on your other devices. |
| `report_reviewed` | | We've reviewed your report. |
| `account_warning` | A message | We removed your message for {reason}. |
| `account_warning` | A session | We removed {name} for {reason}. |
| `account_warning` | A user | You were reported for {reason}. |
| `terms_updated` | | Tap to read what changed. |

Supabase Auth revokes the user's other sessions when the password changes ([`User.UpdatePassword`](https://github.com/supabase/auth/blob/master/internal/models/user.go)). Their access tokens stay valid until they expire, then those devices are signed out, so `password_changed` is in practice read on the device that made the change. Push to the other devices stops when the app sends its own token with the call ([`POST /me/password-changed`](api/me.md#post-mepassword-changed)).

`{reason}` of `account_warning` is the phrase for the given report's `reason` code ([api/social.md § Reviewing reports](api/social.md#reviewing-reports)).

A reschedule invitation names the old session, which the invitee joined, and `{when}` is the new session's start; "rescheduled" is used only when the start moved ([app-structure.md § Rescheduled or replaced](../frontend/app-structure.md#rescheduled-or-replaced)). Its `session_id` is the new session.

`{fee}` is the new `fee_per_person.current` in rupiah, written short. `actor_id` of `price_changed` is the participant who left.

| Amount | Rule | Example |
| --- | --- | --- |
| below 1,000 | As is | Rp500 |
| 1,000 to 999,900 | Thousands with at most one decimal, rounded up to the next 100 | Rp62.5k (62,500), Rp41.7k (41,667), Rp50k |
| from 999,901 | Millions (`jt`, juta, as the app writes them) with at most one decimal, rounded up to the next 100,000 | Rp1jt (999,901), Rp1.3jt (1,250,000) |

Rounding up follows the shares themselves, which are rounded up to the next rupiah ([conventions.md § Money and numbers](api/conventions.md#money-and-numbers)): the text never shows less than a participant pays. The app's `formatRupiahShort` (`core/format.dart`) writes amounts the same way. A trailing `.0` is dropped. The numbers use `Intl.NumberFormat` (`en-GB`, `maximumFractionDigits: 1`).

Dates carry no "today" or "tomorrow": the text isn't re-rendered, and a feed read days later would be wrong. The one later change is a deleted account's `{actor}`, which becomes `Deleted user` ([me.md § DELETE /me](api/me.md#delete-me)). A new template that starts with `{actor}` needs its next words in `AFTER_ACTOR` (`notification-factory.ts`).

Times in `content` are formatted in Asia/Jakarta with `Intl.DateTimeFormat` (`en-GB`, `timeZone: 'Asia/Jakarta'`) ([conventions.md § Time](api/conventions.md#time)). Final copy follows the UI wording in Figma and the helper-text rules, not this table.

## Push (FCM)

Firebase Cloud Messaging through the [Firebase Admin SDK](https://firebase.google.com/docs/cloud-messaging/send/admin-sdk) (`firebase-admin`), HTTP v1 API.

### Delivery

`notification-delivery` loads the notification, the recipient's settings and their `device_tokens`, then:

1. Skips push when `push` is off for the type's settings type, the type has "Push: no", the user has no tokens, or the notification's actor and the user blocked each other in either direction. The feed hides that notification ([api/notifications.md § GET /notifications](api/notifications.md#get-notifications)), and the block is checked when the job runs, so a notification created just before a block isn't pushed after it. A notification without an actor is pushed as before.
2. Sends one message per token with `getMessaging().sendEach(messages)` (up to 500 per call).
3. Deletes tokens that answer `messaging/registration-token-not-registered` or `messaging/invalid-registration-token` ([FCM: error codes](https://firebase.google.com/docs/cloud-messaging/error-codes), [manage tokens](https://firebase.google.com/docs/cloud-messaging/manage-tokens)).
4. Throws on `messaging/internal-error`, `messaging/server-unavailable`, quota errors, and `app/network-error` or `app/network-timeout` (the Admin SDK's codes for a message whose request got no response), so pg-boss retries.

Feed-only types get no job ([How a notification is created](#how-a-notification-is-created)); step 1 still checks the type, for jobs queued before that rule. Any other per-message error code is left alone: the token stays and the job succeeds. When step 4 throws, the tokens of step 3 are already deleted, and the retry sends to every remaining token again.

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
| `data` | String values only (FCM requirement). `type`, `notification_id`, and whichever of `session_id`, `chat_room_id`, `message_id`, `user_id` the app needs to open the right screen. The host's attendance reminder also has `session_end_time`, the session's `end_time` in ISO 8601: until 48 hours after it, a tap opens Mark attendance ([frontend/architecture.md § Push notifications](../frontend/architecture.md#push-notifications)). |
| `android.notification.channelId` | The settings type. The app creates one Android notification channel per settings type, so users can also tune them in Android settings. |
| `android.notification.tag` | Groups related notifications so a newer one replaces the older in the tray: `session:{id}` for session types, `chat:{room}` for messages. |
| `android.priority` | `high` for every type the user has to act on, and for chat messages. `normal` otherwise. |

A message with a `notification` block is shown by Android when the app is in the background or killed. In the foreground, `firebase_messaging` hands it to the app, which shows an in-app banner or nothing when the user is already on that screen ([frontend/architecture.md](../frontend/architecture.md#push-notifications)). ([FCM: message types](https://firebase.google.com/docs/cloud-messaging/customize-messages/set-message-type), [Android message options](https://firebase.google.com/docs/reference/fcm/rest/v1/projects.messages#androidnotification))

## Chat messages

Social is the only place for messages ([app-structure.md § Navigation](../frontend/app-structure.md#navigation)). A message therefore creates no notification row, only push, through `chat-message-push` ([jobs.md](jobs.md#chat-message-push)).

| Recipient | Push |
| --- | --- |
| Members of the room except the sender | Yes, when `messages` push is on and the room is neither muted (`chat_members.is_muted`) nor archived by them (`chat_members.archived_at`, [chats.md § Pin and archive chats](api/chats.md#pin-and-archive-chats)), or the message mentions them ([chats.md § Mentions](api/chats.md#mentions)). A reply to their message is no exception. The rows below still apply to a mentioned member. |
| A member who blocked the sender | No. In session and group chats they still read the message; in a direct room it's hidden from them for good, so an unblock before the job runs doesn't push it either ([chats.md § Blocks](api/chats.md#blocks)) |
| Recipient of a pending message request | One push for the first message ("Kevin wants to send you a message"), none for further messages in the same request |
| Recipient of a declined message request | No, also for a message sent before they declined whose push hadn't gone out yet: the room has left their lists ([chats.md § GET /chats](api/chats.md#get-chats)) |
| Sender of a pending message request | Never learns the request was read ([chats.md § Message requests](api/chats.md#message-requests)), and gets no push about it |

Format: title is the room name (session name, group name, or the sender's name for direct messages), body is "Kevin: Parking is behind the hall." in groups and session chats, or the text alone in direct messages. Media without a caption reads "Photo", "Video", "3 photos", "2 videos" or, for a mix, "3 items", as in Social. A location without a caption reads "📍 GOR Bintaro", its `name`, or "📍 Location" without one ([chats.md § Share a location](api/chats.md#share-a-location)); with a caption, the caption. A body over 1,000 bytes is cut between characters and ends with "…": FCM rejects a message over 4,096 bytes, and `content` holds up to 4,000 characters. `data` = `{ type: "message", chat_room_id, message_id }`. `tag` = `chat:{chat_room_id}`, so a room has one entry in the tray. `channelId` = `messages`.

A mention changes only who gets the push, not its format. Editing or pinning a message sends no push.

Push is skipped for members who have the room open, as far as the API can know: when `chat_members.last_read_at ≥ sent_at` by the time the job runs (the app marks the room read while it's on screen).

## References

- [Firebase Admin SDK: send messages](https://firebase.google.com/docs/cloud-messaging/send/admin-sdk)
- [FCM HTTP v1: Message resource](https://firebase.google.com/docs/reference/fcm/rest/v1/projects.messages)
- [FCM: best practices for registration token management](https://firebase.google.com/docs/cloud-messaging/manage-tokens)
- [Android: notification channels](https://developer.android.com/develop/ui/views/notifications/channels)
- [FlutterFire: Cloud Messaging](https://firebase.google.com/docs/cloud-messaging/flutter/client)
