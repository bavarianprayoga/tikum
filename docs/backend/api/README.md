# API v1: endpoint index

Base URL `{API_URL}/v1`. Read [conventions.md](conventions.md) first; shared response objects are in [objects.md](objects.md). [openapi.json](openapi.json) is the OpenAPI document generated from the implemented routes: request shapes, status codes and success response bodies, with the shared objects under `components.schemas` ([architecture.md § OpenAPI](../architecture.md#openapi)).

**Source** column: `3.38` = listed in thesis Tabel 3.38; `added` = not in the thesis, with the reason on the endpoint's page. **Serves** names the use case (Tabel 3.6) or function (Tabel 3.3).

## Account (`me.md`)

| Method | Path | Purpose | Source | Serves |
| --- | --- | --- | --- | --- |
| `POST` | [`/accounts/lookup`](me.md#post-accountslookup) | What an email signs in with, before sign-in; no auth | added | Fungsi 1 |
| `POST` | [`/me`](me.md#post-me) | Create the profile after sign-up (onboarding) | 3.38 | Fungsi 1 |
| `GET` | [`/me`](me.md#get-me) | Own profile, settings, badges | 3.38 | Fungsi 1 |
| `PATCH` | [`/me`](me.md#patch-me) | Edit profile, interests, home area, settings | 3.38 | Fungsi 1 |
| `DELETE` | [`/me`](me.md#delete-me) | Delete the account | 3.38 | Fungsi 1 |
| `PUT` | [`/me/device-token`](me.md#put-medevice-token) | Register an FCM token | 3.38 | Fungsi 1, 9 |
| `DELETE` | [`/me/device-token/{token}`](me.md#delete-medevice-tokentoken) | Unregister an FCM token on sign-out | 3.38 | Fungsi 9 |
| `POST` | [`/me/password-changed`](me.md#post-mepassword-changed) | Record a password change as a System notice and stop push on the other devices | added | Fungsi 9 |
| `GET` | [`/me/notification-settings`](me.md#get-menotification-settings) | Notification toggles | 3.38 | Fungsi 9 |
| `PUT` | [`/me/notification-settings`](me.md#put-menotification-settings) | Update toggles | 3.38 | Fungsi 9 |
| `GET` | [`/me/sessions`](me.md#get-mesessions) | Sessions tab (hosted and joined), drafts | 3.38 | Fungsi 11 |

## Reference data (`reference-data.md`)

| Method | Path | Purpose | Source | Serves |
| --- | --- | --- | --- | --- |
| `GET` | [`/categories`](reference-data.md#get-categories) | Category list | 3.38 | UC-01, UC-04 |
| `GET` | [`/areas/districts`](reference-data.md#get-areasdistricts) | Kecamatan list for the area filter | 3.38 | UC-01 |
| `GET` | [`/areas/nearby`](reference-data.md#get-areasnearby) | The 6 areas nearest a point | 3.38 | UC-04 |
| `GET` | [`/places/autocomplete`](reference-data.md#get-placesautocomplete) | Venue search suggestions | 3.38 | UC-04 |
| `GET` | [`/places/{place_id}`](reference-data.md#get-placesplace_id) | Venue details plus area match | 3.38 | UC-04 |
| `GET` | [`/places/reverse-geocode`](reference-data.md#get-placesreverse-geocode) | Address and area for a dropped pin | 3.38 | UC-04 |

## Sessions (`sessions.md`)

| Method | Path | Purpose | Source | Serves |
| --- | --- | --- | --- | --- |
| `GET` | [`/home`](sessions.md#get-home) | Home feed | 3.38 | UC-01 |
| `GET` | [`/sessions`](sessions.md#get-sessions) | Search with keyword, category and filters | 3.38 | UC-01 |
| `GET` | [`/sessions/{id}`](sessions.md#get-sessionsid) | Session detail | 3.38 | UC-01 |
| `POST` | [`/sessions`](sessions.md#post-sessions) | Create a session or save a draft | 3.38 | UC-04 |
| `PATCH` | [`/sessions/{id}`](sessions.md#patch-sessionsid) | Edit a session or complete a draft | 3.38 | UC-04, UC-06 |
| `DELETE` | [`/sessions/{id}`](sessions.md#delete-sessionsid) | Delete a draft | 3.38 | UC-04 |
| `POST` | [`/sessions/{id}/cancel`](sessions.md#post-sessionsidcancel) | Cancel with a reason | 3.38 | UC-06 |
| `POST` | [`/sessions/{id}/reschedule`](sessions.md#post-sessionsidreschedule) | Replace with a new session and invite participants | 3.38 | UC-07 |

## Participation and invitations (`participation.md`)

| Method | Path | Purpose | Source | Serves |
| --- | --- | --- | --- | --- |
| `POST` | [`/sessions/{id}/join`](participation.md#post-sessionsidjoin) | Join or request to join | 3.38 | UC-02 |
| `POST` | [`/sessions/{id}/leave`](participation.md#post-sessionsidleave) | Leave, or withdraw a request | 3.38 | Fungsi 4 |
| `GET` | [`/sessions/{id}/participants`](participation.md#get-sessionsidparticipants) | Participants, requests, invitations | 3.38 | UC-05 |
| `PATCH` | [`/sessions/{id}/participants/{user_id}`](participation.md#patch-sessionsidparticipantsuser_id) | Approve or reject a request | 3.38 | UC-05 |
| `PUT` | [`/sessions/{id}/attendance`](participation.md#put-sessionsidattendance) | Record attendance | 3.38 | Fungsi 11 |
| `POST` | [`/sessions/{id}/invitations`](participation.md#post-sessionsidinvitations) | Invite friends | 3.38 | Fungsi 12 |
| `PATCH` | [`/invitations/{id}`](participation.md#patch-invitationsid) | Accept or decline an invitation | 3.38 | UC-03 |

## Chats (`chats.md`)

| Method | Path | Purpose | Source | Serves |
| --- | --- | --- | --- | --- |
| `GET` | [`/chats`](chats.md#get-chats) | Social → Messages: messages, archived, requests | 3.38 | UC-08, Fungsi 8 |
| `POST` | [`/chats`](chats.md#post-chats) | Start a direct message or group chat | 3.38 | Fungsi 8 |
| `GET` | [`/chats/{id}`](chats.md#get-chatsid) | Room detail with members | 3.38 | UC-08, Fungsi 8 |
| `PATCH` | [`/chats/{id}`](chats.md#patch-chatsid) | Accept or decline a request, mute, rename, pin, archive | 3.38 | Fungsi 8 |
| `POST` | [`/chats/{id}/members`](chats.md#post-chatsidmembers) | Add people to a group chat | 3.38 | Fungsi 8 |
| `POST` | [`/chats/{id}/leave`](chats.md#post-chatsidleave) | Leave a group chat | added | Fungsi 8 |
| `GET` | [`/chats/{id}/messages`](chats.md#get-chatsidmessages) | Message history, search in a chat, a message in place | 3.38 | UC-08 |
| `GET` | [`/chats/{id}/media`](chats.md#get-chatsidmedia) | Photos and videos of a chat | added | Fungsi 8 |
| `POST` | [`/chats/{id}/messages`](chats.md#post-chatsidmessages) | Send a message | 3.38 | UC-08 |
| `PATCH` | [`/chats/{id}/messages/{message_id}`](chats.md#patch-chatsidmessagesmessage_id) | Edit a message | added | Fungsi 8 |
| `DELETE` | [`/chats/{id}/messages/{message_id}`](chats.md#delete-chatsidmessagesmessage_id) | Unsend a message | 3.38 | Fungsi 8 |
| `PUT` | [`/chats/{id}/messages/{message_id}/reaction`](chats.md#put-chatsidmessagesmessage_idreaction) | React to a message | added | Fungsi 8 |
| `DELETE` | [`/chats/{id}/messages/{message_id}/reaction`](chats.md#delete-chatsidmessagesmessage_idreaction) | Remove a reaction | added | Fungsi 8 |
| `POST` | [`/chats/{id}/messages/{message_id}/hide`](chats.md#post-chatsidmessagesmessage_idhide) | Delete a message for me | added | Fungsi 8 |
| `PUT` | [`/chats/{id}/pinned-message`](chats.md#put-chatsidpinned-message) | Pin a message | added | Fungsi 8 |
| `DELETE` | [`/chats/{id}/pinned-message`](chats.md#delete-chatsidpinned-message) | Unpin the message | added | Fungsi 8 |
| `POST` | [`/chats/{id}/read`](chats.md#post-chatsidread) | Mark as read | 3.38 | UC-08 |

## People and safety (`social.md`)

| Method | Path | Purpose | Source | Serves |
| --- | --- | --- | --- | --- |
| `GET` | [`/users`](social.md#get-users) | Search by name or username | 3.38 | Fungsi 12 |
| `GET` | [`/users/suggestions`](social.md#get-userssuggestions) | People from your sessions | 3.38 | Fungsi 12 |
| `GET` | [`/users/{id}`](social.md#get-usersid) | Profile with attendance record | 3.38 | Fungsi 12 |
| `GET` | [`/users/{id}/friends`](social.md#get-usersidfriends) | A user's friends list, if `friends_visibility` allows | added | Fungsi 12 |
| `GET` | [`/users/{id}/sessions`](social.md#get-usersidsessions) | Sessions behind a user's attended and hosted counts | added | Fungsi 12 |
| `GET` | [`/friends`](social.md#get-friends) | Friends and friend requests | 3.38 | Fungsi 12 |
| `POST` | [`/friends`](social.md#post-friends) | Send a friend request | 3.38 | Fungsi 12 |
| `PATCH` | [`/friends/{id}`](social.md#patch-friendsid) | Accept a friend request | 3.38 | Fungsi 12 |
| `DELETE` | [`/friends/{id}`](social.md#delete-friendsid) | Decline, cancel or unfriend | 3.38 | Fungsi 12 |
| `GET` | [`/blocks`](social.md#get-blocks) | Blocked users | 3.38 | Fungsi 8 |
| `POST` | [`/blocks`](social.md#post-blocks) | Block a user | 3.38 | Fungsi 8 |
| `DELETE` | [`/blocks/{user_id}`](social.md#delete-blocksuser_id) | Unblock | 3.38 | Fungsi 8 |
| `POST` | [`/reports`](social.md#post-reports) | Report a message, session or user | 3.38 | Fungsi 8 |

## Notifications (`notifications.md`)

| Method | Path | Purpose | Source | Serves |
| --- | --- | --- | --- | --- |
| `GET` | [`/notifications`](notifications.md#get-notifications) | Notification feed by tab | 3.38 | Fungsi 9 |
| `PATCH` | [`/notifications/{id}`](notifications.md#patch-notificationsid) | Mark one read or unread | 3.38 | Fungsi 9 |
| `POST` | [`/notifications/read`](notifications.md#post-notificationsread) | Mark a tab read | 3.38 | Fungsi 9 |

## Uploads and operations

| Method | Path | Purpose | Source | Serves |
| --- | --- | --- | --- | --- |
| `POST` | [`/uploads`](uploads.md#post-uploads) | Signed upload URL for a photo or video | 3.38 | UC-04, UC-08, Fungsi 1, 8 |
| `GET` | [`/health`](conventions.md#health-check) | Liveness and database check, no auth | added | — |

Outside `/v1`, without auth: `GET /s/{id}`, the [invite link page](conventions.md#invite-link-page) an invite link opens, `GET /s/category/{file}`, the category photos of its link preview, and `GET /u/{id}`, the page a profile link opens.

## Not served by the API

| Function | Where it happens |
| --- | --- |
| Sign-up, sign-in, Sign in with Google, password change and reset | Supabase Auth from the app ([frontend/architecture.md](../../frontend/architecture.md#authentication)) |
| Receiving new chat messages live | Supabase Realtime ([realtime.md](../realtime.md)) |
| Typing indicator | Supabase Realtime Broadcast from app to app ([realtime.md § Typing](../realtime.md#typing)) |
| Uploading file bytes | Supabase Storage with a signed URL ([storage.md](../storage.md)) |
| Export to calendar (Fungsi 10), share invite link (Fungsi 6) | On the device, from data already loaded (thesis §3.3.4c) |
