# App integration

How the Flutter app (Android only) connects to Supabase, the Tikum API, FCM and the device. This is the app's side of the contracts in [backend/](../backend/api/README.md).

**Scope.** The screens, navigation and state management were built in PRs #3–#9 on a sample backend, with `go_router`, `flutter_riverpod`, `share_plus` and `add_2_calendar`, and are wired to the API as described here. What each screen contains is in [app-structure.md](app-structure.md). This page covers what the app has to do to talk to the backend correctly.

## Layout

```text
app/lib/
  main.dart            bootstrap: Supabase.initialize, Firebase.initializeApp, ProviderScope (new after each sign-out), router
  router.dart          every route and deep link
  dev/                 debug-only screens: the component gallery and the frame list
  core/                config, clock, formatting, theme, shared widgets
    auth/              the sign-in state, the Supabase Auth gateway and the sign-in redirects
    api/               TikumApi and ApiClient, the sample backends, uploads, chat Realtime, push
    models/            JSON models with hand-written fromJson/toJson (json.dart helpers)
    local_store.dart   the signed-in user's last API answers and photos, kept on the device
    providers.dart     Riverpod providers and the actions that call the API
    pending.dart       what the user changed that the loaded answers don't show yet
  features/<feature>/  screens and their widgets: auth, home, discover, sessions, participants,
                       chats, notifications, users
```

Imports go one way: `main.dart`, `router.dart` and `dev/` may import everything, features may import `core/` and each other, and `core/` imports no feature. CI checks it (`app-analyze` in `.github/workflows/ci.yml`). Something in `core/` that needs a feature belongs in that feature, or the part it needs belongs in `core/`.

The UI says "session" everywhere ([app-structure.md § Language](app-structure.md#language)), and so do the code's folders: `features/sessions`, the Sessions tab.

## Buttons

- Put a screen's final action in a sticky `TikumActionBar` in the scaffold's `bottomNavigationBar` or a bottom slot outside the scroll view. Do the same for sheets. Short auth forms can keep the button inline above the keyboard.
- Put the secondary action on the left and the primary on the right. Stack only when the labels cannot fit side by side at 360 dp, with the primary on top.
- Keep destructive actions out of the primary slot. Use alert text, a separate alert row or an outlined alert secondary on the left. A dialog may put a destructive confirmation on the right in the destructive style. Delete account requires a 1.2 s hold with `TikumHoldButton`.
- A button keeps its place when its state changes. On a profile, Message stays on the left, always outlined, and the friend button on the right. The friend button is filled only when it asks for a tap (Add friend, Accept). Requested and Friends say where things stand, so they are outlined in the normal ink, not the alert colour, here and on Add friends.

## Configuration

Build-time values come from `app/env.json` through `flutter run --dart-define-from-file=env.json` (template: `app/env.example.json`, gitignored). They're read with `String.fromEnvironment` ([Flutter: dart-define](https://docs.flutter.dev/deployment/flavors#using-dart-define)).

| Key | Value |
| --- | --- |
| `API_URL` | API origin without `/v1`. Emulator: `http://10.0.2.2:3000`. |
| `SUPABASE_URL` | Supabase API URL. Emulator: `http://10.0.2.2:54321`. |
| `SUPABASE_PUBLISHABLE_KEY` | Publishable key. Safe in the app: every table has RLS with no policies, except reading `messages` as a member ([database.md § RLS](../backend/database.md#row-level-security)). |
| `GOOGLE_WEB_CLIENT_ID` | The Google Cloud **Web** OAuth client id (the one in Supabase's Google provider), passed as `serverClientId` so Google returns an ID token Supabase accepts. Empty: "Sign in with Google" says it isn't available. |
| `CONTACT_EMAIL` | Optional. The address behind Help → Contact us. Empty: the row is hidden. |

Firebase is configured with `flutterfire configure`, which writes `android/app/google-services.json` and `lib/firebase_options.dart` ([FlutterFire: setup](https://firebase.google.com/docs/flutter/setup)). Those files identify the Firebase project and aren't secrets. The Admin SDK service account (`*firebase-adminsdk*.json`) belongs to the API and is gitignored.

The debug and profile manifests set `android:usesCleartextTraffic` for the local `http://` URLs. Dart's HTTP client doesn't check it, but `video_player` refuses `http://` videos without it. The main manifest, which release builds use, doesn't set it.

## Packages

| Concern | Package | Notes |
| --- | --- | --- |
| Auth, Realtime, Storage | [`supabase_flutter`](https://pub.dev/packages/supabase_flutter) | Persists and refreshes the session. Never used for table queries. |
| Google sign-in | [`google_sign_in`](https://pub.dev/packages/google_sign_in) | Native account picker, then `signInWithIdToken`. |
| HTTP | [`dio`](https://pub.dev/packages/dio) | Interceptors for the token and the retry on `401`. `http` works too, with a wrapper. |
| JSON models | None: hand-written `fromJson` and `toJson` in `core/models/` | They read the API's snake_case names directly, with the helpers in `core/models/json.dart` (`asJson`, `asItems`, `parseTime`). No code generation step. |
| Push | [`firebase_messaging`](https://pub.dev/packages/firebase_messaging) | FCM token, foreground messages and taps. The notification channels are created natively in `MainActivity.kt`, with no package. `flutter_local_notifications` isn't used. |
| Location | [`geolocator`](https://pub.dev/packages/geolocator) | The current location for distances, never tracked. The location permission is asked only where the user chooses it: Allow location access on onboarding's Location step, and Use current location in the location picker. The first time Home opens in an app run, it reads the position once without asking, so only when the permission is already granted: the last known position, or one medium-accuracy fix within 10 s. It keeps it in `currentLocationProvider` (`core/location.dart`) for the rest of the run; a position read on the onboarding step is the one Home uses. The manifest lists coarse and fine, so Android 12+ lets the user pick approximate. Home waits for the last known position, a quick lookup on the device, so a launch loads it once; without one it loads at once and reloads when the fix arrives. `GET /home`, `GET /sessions`, `GET /sessions/{id}` and `GET /places/autocomplete` send it as `lat` and `lng`. Without it (denied, location off, no fix) they send neither, and the API uses the Home area's centre. Use current location in the location picker drops the pin at that position. When there's none, the tap reads it again and asks for the permission if Android still allows it, or says it couldn't get the location. Android shows one permission dialog at a time, so this request and the notification one wait for each other (`core/permission_turn.dart`). |
| Media | [`image_picker`](https://pub.dev/packages/image_picker), [`v_video_compressor`](https://pub.dev/packages/v_video_compressor), [`video_player`](https://pub.dev/packages/video_player) | `image_picker` opens the Android Photo Picker, so no storage permission (the manifest removes the two that `v_video_compressor`'s manifest adds), and the camera for a photo or a video of up to 60 s. It downscales photos to 2048 px wide at JPEG quality 85, and profile photos to 640 px: they are never shown larger than 88 logical px, and every list of people downloads them. `v_video_compressor` (MIT) reads a video's length, size and dimensions, takes its first frame as a JPEG poster and re-encodes it as a 720p H.264 MP4 with Android's Media3 Transformer. It bundles no FFmpeg, so it adds little to the APK and no GPL code. `video_player` plays videos in the full-screen viewer, from their signed URLs. |
| Calendar, share | `add_2_calendar`, `share_plus` | Calendar insert intent, which works with any calendar app and needs no calendar permission. |
| Display settings | [`shared_preferences`](https://pub.dev/packages/shared_preferences) | `SharedPreferencesWithCache` with the keys `text_size`, `theme` and `accent` (a `TikumAccent` name; missing or unknown reads as `violet`), opened in `main()` before the first frame so all three apply from the start. It also holds `password_pending` ([§ Authentication](#authentication)). The older `SharedPreferences` API is "a legacy API that will be deprecated in the future" ([usage](https://pub.dev/packages/shared_preferences#sharedpreferences-vs-sharedpreferencesasync-vs-sharedpreferenceswithcache)). |
| Client ids | [`uuid`](https://pub.dev/packages/uuid) | v4 ids for messages ([chats.md](../backend/api/chats.md#post-chatsidmessages)). |
| Device copy | [`path_provider`](https://pub.dev/packages/path_provider) | `getApplicationCacheDirectory()` for the folders of the kept answers and photos ([§ Data freshness](#data-freshness)): Android's cache directory, which the system may clear when storage runs low and which Settings → Clear cache empties ([Android: app-specific storage](https://developer.android.com/training/data-storage/app-specific#internal-remove-cache)). |

## Authentication

The app talks to Supabase Auth directly. The API never sees passwords ([conventions.md § Authentication](../backend/api/conventions.md#authentication)).

```dart
await Supabase.initialize(url: Env.supabaseUrl, anonKey: Env.supabasePublishableKey);
final auth = Supabase.instance.client.auth;
```

| Flow | Calls |
| --- | --- |
| Email first | `POST /v1/accounts/lookup {email}`, no token: `password` → Enter your password, `none` → Create a password, `google` → "This account signs in with Google." ([me.md](../backend/api/me.md#post-accountslookup)) |
| Sign up | `auth.signUp(email: …, password: …)`. With email confirmation on (hosted), it returns no session and Supabase emails a 6-digit code. Check your email calls `auth.verifyOTP(email: …, token: …, type: OtpType.email)`, which starts the session, then `auth.updateUser(UserAttributes(password: …))` with the password just typed: a repeated `signUp` for an unconfirmed address keeps the first password, which may be someone else's. `same_password` from that call is fine. A retry after `verifyOTP` worked skips it. The app keeps `password_pending` in its device settings from before `verifyOTP` until the password is saved, or until another sign-in. If it closes in between, for example after a lost connection, the next start opens Set new password instead of onboarding, where `same_password` is fine too. Resend code calls `auth.resend(type: OtpType.signup, email: …)`. With confirmation off (local), `signUp` returns the session at once. Either way onboarding follows. |
| Log in | `auth.signInWithPassword(email: …, password: …)` |
| Sign in with Google | `google_sign_in` 7: `GoogleSignIn.instance.initialize(serverClientId: GOOGLE_WEB_CLIENT_ID)` once → `authenticate()` (the account picker; closing it does nothing) → `authentication.idToken` → `auth.signInWithIdToken(provider: OAuthProvider.google, idToken: …)` ([Supabase: Google login, Flutter](https://supabase.com/docs/guides/auth/social-login/auth-google?platform=flutter)). Setup: a Web and an Android OAuth client in Google Cloud (the Android one with the package `com.tikum.tikum` and the SHA-1 of the key that signs the APK), and the Web client's id and secret in the hosted project's Google provider. |
| Forgot password | Enter your password → Forgot password? (1d, the email filled in) → `auth.resetPasswordForEmail(email, redirectTo: 'tikum://auth-callback')`, then the 1e toast. The email's link opens the app, and `supabase_flutter` exchanges it for a session and emits `passwordRecovery`. The app then opens Set new password, which calls `auth.updateUser(UserAttributes(password: …))` with the sign-up rule, then `POST /v1/me/password-changed` like Change password, and goes on to Home. |
| Change password | `auth.signInWithPassword` with the current password, then `auth.updateUser(UserAttributes(password: …, currentPassword: …))`, then `POST /v1/me/password-changed` with this phone's push token, which adds the `password_changed` notice to the System tab and stops push on the account's other devices ([me.md](../backend/api/me.md#post-mepassword-changed)). Supabase checks `currentPassword` only with its "require current password" setting on. The screen first asks `POST /v1/accounts/lookup` with my email: an account made with Google (`google`) has no current password, so it gets "Send link" instead, the Forgot password link, whose Set new password sets one. An account with a password has Forgot password? under the field, which sends the same link. |
| Log out | `DELETE /v1/me/device-token/{token}`, then `auth.signOut()`, which ends the session on the phone before it tells the server. If the server can't be told, nothing more is done: the next account may be signed in by then. |

`tikum://auth-callback` has an intent filter on the main activity in `AndroidManifest.xml`, and it's in `auth.additional_redirect_urls` in `supabase/config.jsonc` and the hosted project's URL configuration ([backend architecture.md § Hosting](../backend/architecture.md#hosting), [Supabase: deep linking](https://supabase.com/docs/guides/auth/native-mobile-deep-linking?platform=flutter)). Supabase sends the link with PKCE, so only the phone that asked for it can use it, and 1d says "Open the link on this phone." Android hands the link to `supabase_flutter` (through `app_links`) and to the router. The router sends a signed-out user to Log in until `passwordRecovery` arrives, and a signed-in one to Home. An expired or used link arrives as `tikum://auth-callback#error=access_denied&error_code=otp_expired`. `supabase_flutter` reports it as an error on `onAuthStateChange`, which the app ignores. The router reads the `error_code` from the link instead and opens 1d with "That link expired or was already used". Android passes the link to the plugins before the router, so a screen opened from the stream error would be replaced by the router's own navigation.

Email confirmation is on in the hosted project and off locally (`enable_confirmations: false`), where a sign-up starts a session at once ([backend architecture.md § Hosting](../backend/architecture.md#hosting)). Supabase links a Google sign-in to an existing user with the same email automatically ([Supabase: identity linking](https://supabase.com/docs/guides/auth/auth-identity-linking)), so the code also keeps anyone from creating an account on someone else's address before its owner arrives with Google.

### From session to profile

The app's sign-in state (`AuthState`) is one of `SignedOut`, `SettingPassword`, `NeedsProfile`, `Suspended` and `Ready`. All but the first carry the account's id, which the device copies and the API client follow, so a reset link for the same account leaves them as they are. `auth.onAuthStateChange` and the API's answers drive it, and it drives the router:

1. No session → Log in.
2. Session → `GET /v1/me`.
   - `200` → Home (or the pending deep link).
   - `403 ACCOUNT_SUSPENDED` → the suspension screen.
   - `404 PROFILE_NOT_FOUND` → onboarding. Its first page takes the name (pre-filled from the Google profile's `user_metadata.name`) and a username made from it, and Continue sends `POST /v1/me`. `409 USERNAME_TAKEN` keeps the user there with the API's `suggestion` filled in ([me.md](../backend/api/me.md#post-me)). Interests, location, notifications and display follow ([app-structure.md § Sign-in and onboarding](app-structure.md#sign-in-and-onboarding)).
3. `signedOut` → delete the device copies ([§ Data freshness](#data-freshness)) and go to Log in.

## API client

| Rule | Behaviour |
| --- | --- |
| Base URL | `${API_URL}/v1` |
| Token | `Authorization: Bearer ${auth.currentSession!.accessToken}` on every request. `supabase_flutter` refreshes it before expiry. |
| `401 UNAUTHENTICATED` | `auth.refreshSession()` once and repeat the request. A second `401` signs the user out. When the account that sent the request is no longer the one signed in, the request just fails: it isn't repeated with the next account's token, and doesn't sign them out. |
| `403 PROFILE_REQUIRED` | Go to onboarding. |
| `403 ACCOUNT_SUSPENDED` | From any request: show only the suspension screen, with `suspended_until`, until the user signs out ([app-structure.md § Sign-in and onboarding](app-structure.md#sign-in-and-onboarding)). |
| Errors | Parse the body into `TikumApiException(statusCode, message, code, detail, issues)`. `message` is the app's copy for `code` (`apiErrorCopy` in `core/api/api_client.dart`), so screens show `e.message` as they do on sample data. The API's own `message` is kept as `detail` for logs and never shown ([conventions.md § Errors](../backend/api/conventions.md#errors)). `VALIDATION_FAILED` maps `issues[].path` to form fields. Free-text fields stop at the API's length limit (`TikumTextField.maxLength`; the chat composer at 4000), so a length never comes back as `VALIDATION_FAILED`: session description 2000, location note 200, report details 500, group name 50, location caption 4000, and the searches (`TikumSearchField.maxLength`): sessions and chat messages 100. The fields whose limit has an error message check it before sending instead: session name 80, activity 30, profile name 50, location name 100. |
| Lists | Collection responses are `{ items, next_cursor }`. Infinite lists request `cursor=next_cursor` until it's `null` ([pagination](../backend/api/conventions.md#collections-and-pagination)). |
| Connections | Stay open for 60 s after the last request while the app is on screen, so the next one skips the TCP and TLS handshakes. Not longer: a request on a connection the network dropped silently hangs until its timeout. When the app is hidden, idle ones close at once, and one with a request on its way closes after the answer. On the web the browser decides. |
| Retries | Only idempotent requests are retried automatically: `GET`, the state transitions listed as idempotent, and `POST /chats/{id}/messages` with the same `id`. `POST /sessions` isn't; the Create button stays disabled while it's in flight ([conventions.md § Idempotency](../backend/api/conventions.md#idempotency-and-retries)). |

Responses always contain every documented field, with `null` where there's no value, so models don't need defaults for missing keys.

## Time and money

The API sends UTC instants. The app shows them in **Asia/Jakarta**, not in the device's zone ([conventions.md § Time](../backend/api/conventions.md#time)). Asia/Jakarta has been UTC+7 without daylight saving since 1964, so a fixed offset is exact and the `timezone` package isn't needed:

```dart
const wib = Duration(hours: 7);

/// Wall-clock time in Jakarta, for display with DateFormat.
DateTime toWib(DateTime instant) => instant.toUtc().add(wib);

/// A date and time picked in the UI (Jakarta wall clock) as the instant to send.
DateTime fromWib(int y, int m, int d, int h, int min) =>
    DateTime.utc(y, m, d, h, min).subtract(wib);
```

`toWib` returns a `DateTime` flagged UTC whose fields are the Jakarta wall time. Format it with `DateFormat` and never call `.toLocal()` on it. Date-only parameters (`date=2026-11-15`) are the Jakarta calendar date. "Today" in the Sessions tab is `toWib(DateTime.now())`'s date.

Money is integer rupiah. Formatting (`Rp500k`, `Rp62.5k`) follows the Figma copy. For `split_total`, show `fee_per_person` from the API instead of computing it.

## Realtime chat

One private channel per open chat screen with two `postgres_changes` listeners, on `messages` and `chat_room_changes` (reactions and reads), both filtered by `chat_room_id`, and the typing Broadcast (`lib/core/api/chat_live.dart`). Everything shares the one channel because a second channel on the same topic would collide with it on the socket. A new text message loads only what comes after the newest loaded one. Every other event reloads the room and the loaded messages, as does every time the channel subscribes, since missed events aren't replayed ([realtime.md § Handling events](../backend/realtime.md#handling-events)).

A chat opens with its latest 30 messages, or back to the first unread one (`ChatMessagesNotifier` in `lib/core/providers.dart`). Older ones load a page at a time as the list nears its top; when a page fails, the top of the list offers Try again. A jump to a quoted, pinned or found message first loads everything up to it. Reopening a chat starts from the latest page again. The media viewer loads its message on its own (`chatMessageProvider`), because the Media grid can open one the chat hasn't loaded.

Typing ([realtime.md § Typing](../backend/realtime.md#typing)): while the composer has text and focus, the screen sends `typing: true` at most every 3 s, also across stops, and `typing: false` once when a message is sent, the field is cleared or loses focus, or the chat closes. It sends nothing as the recipient of a pending message request or in a declined one, which the insert policy refuses; to someone who blocked me it still sends, and the block stays silent. Another member's `true` shows in the header for 5 s after the last one; their `false` removes it at once. Events from me or from someone who isn't a member are ignored. On sample data there is no channel, so nothing is sent or shown.

Online and last seen ([me.md § Last seen](../backend/api/me.md#last-seen)): the header shows `other_last_seen_at` from whichever came last, the room's own load or a refresh. An open direct chat refreshes it after a quiet minute: a minute after the room last loaded (a read, a reaction or a pin reloads it), and every minute after that, it refetches `GET /chats/{id}` through a small provider of its own (`chatLastSeenProvider`) and works the label out again, so "online" turns into "last seen …" by the clock. `chatProvider` isn't touched, because its reload works out every message's status again. Each of these requests counts as activity, so two people in a chat stay online to each other. The refresh is skipped while my own last seen is Nobody, when `other_last_seen_at` is always `null`, and stops while the app is in the background (hidden or paused), where it makes no request; it starts again on resume.

## Uploads

[uploads.md](../backend/api/uploads.md) has the contract. The app's side:

1. Pick with the system picker or the camera. Photos are compressed as they're picked. A video longer than 60 s is refused before anything is compressed or uploaded. Any other video is re-encoded as a 720p H.264 MP4, and refused if it's still over the `chat-media` bucket's 50 MB. The tray shows its poster frame and length. The chat's draft does this (`ChatDraft.addDevice` in `lib/core/providers.dart`), so it goes on when the chat is closed, and the video is in the tray when the chat is opened again. `v_video_compressor` writes to app files folders, which Android never clears, so the app deletes each poster file once read and each compressed file once its video is sent, removed, refused, or deleted with a message that wasn't sent, and on sign-out when it's still in a chat's draft or on its way there. It never deletes the picked original. When the uploader starts, it also empties the package's folders, for files left by a run that ended first.
2. `POST /v1/uploads` per file, then the upload to the signed URL. Photos and posters go up with `uploadBinaryToSignedUrl`, which reports no progress. A photo whose progress is on screen (a cover in Create, a profile photo, a photo in a chat) is first tried like a video, in parts of 32 kB with its own content type; if Storage answers that with an error, it goes up with the client. A video is streamed from its file as a raw `PUT` with a `video/mp4` body to the same signed URL. `uploadToSignedUrl` would send it as multipart and read the whole file into memory first. The `PUT` gives up after 30 s without a connection, 5 minutes of sending or a minute without an answer, and fails like any other upload.
3. Send the returned `path` to the endpoint that records it.

Create session works like chat below: the form makes the session's `id` once, uploads the cover for it, then sends one `POST /v1/sessions` with the `id` and the path. If the upload fails, nothing is saved and the form stays open. If the answer to the `POST` is lost, Create again sends the same `id` and gets the stored session; if the form changed since, the API answers `409 SESSION_ID_CONFLICT` and the app sends the form to that session with `PATCH`. When the session is published already, two things don't go to it: a form saved as a draft, and changes the API refuses (`409 IMPORTANT_CHANGE`). The app then opens the session and says it was already created. A cover the API no longer finds (`400 INVALID_FILE_PATH`) is uploaded again on the next try.

For chat, generate the message `id` first, because it's part of each attachment's path. Upload every item and each video's poster (`image/jpeg`, its own `POST /v1/uploads` into the same folder), then `POST /v1/chats/{room}/messages` with that `id`. Each video sends `thumbnail_path`, `duration_seconds`, `width` and `height`. `duration_seconds` is the picked original's, which passed the 60 s check, since re-encoding can nudge the length past it. If the send fails, retry with the same `id`: the files are already there and the API won't create a duplicate. The chat's outbox keeps the `id` and the uploaded paths until the send succeeds. If a lost response hid a stored first try that the retry doesn't match, the API answers `409 MESSAGE_ID_CONFLICT`, and Send again starts over with a new `id` and uploads again.

Sending is optimistic. Send hands the message to the chat's outbox (`chatOutboxProvider` in `lib/core/providers.dart`) and clears the field and the tray, so the next message can be written at once. The message shows after the stored ones with a clock, then a ✓, until the loaded messages include its `id`. The outbox uploads and posts one message at a time in the order written, because the API sets `sent_at` when it stores a message. It keeps going after the chat is closed, and signing out drops it. Once its queue is empty, not after each message, it loads what's new in the chat. Until a message is sent, the outbox also keeps it on the device with its `id`, its photos, a copy of its video and the paths already uploaded ([§ Data freshness](#data-freshness)). If the app closes first, the message comes back as not sent when the chat is opened, and goes out only when the user sends it again. An upload that Storage has deleted since (`storage-orphans` drops unused files after a day) is done again. If a photo's or video's file is gone from the phone too, sending fails with "This photo or video isn't on your phone anymore". While it uploads a message's photos and videos, a 2px bar along the composer's top shows how far it is (`chatUploadProvider`). A message that fails shows an alert icon, with an alert button beside it that sends it again, and the API's reason appears as a toast. Tapping the message offers Send again and Delete message.

## Push notifications

```mermaid
sequenceDiagram
    participant App
    participant FCM
    participant API
    App->>App: requestPermission() (Android 13+)
    App->>FCM: getToken()
    App->>API: PUT /v1/me/device-token
    FCM-->>App: onTokenRefresh
    App->>API: PUT /v1/me/device-token
    API->>FCM: send (notification + data)
    FCM-->>App: tray (background) / onMessage (foreground)
```

- **Permission.** Android 13+ needs `POST_NOTIFICATIONS` at runtime: `FirebaseMessaging.instance.requestPermission()`. Onboarding's Notifications step asks on Turn on notifications, and not on Skip; either way push doesn't ask again when it starts in that run. The step is left out when `getNotificationSettings()` already reports `authorized` (below Android 13, install grants the permission). An account that never saw that step (made before it, or an app closed mid-onboarding) is asked when push starts, as Android allows. The request waits while the location dialog is open ([Packages](#packages), Location).
- **Token.** Register after sign-in, on app start, and on `onTokenRefresh`. Unregister before sign-out ([me.md](../backend/api/me.md#put-medevice-token)). A start sends nothing when the same token was registered less than 24 hours ago: the account's `LocalStore` notes the token and the time once the API has it, and coming back to the app after those 24 hours sends it. The note is deleted when the token may be gone from the API: before unregistering, after a password change, and on `ACCOUNT_SUSPENDED`. When a suspension is lifted before the app made a request, the note stays, so pushes return only with the first start or return after the 24 hours.
- **Channels.** `MainActivity.kt` creates one channel per settings type at startup on Android 8+ (API 26), with no package: `session_updates` "Session updates", `reminders` "Reminders", `invitations` "Invitations", `messages` "Messages" and `recommendations` "Recommendations", all at default importance. Creating an existing channel again does nothing, so it runs on every start. The API sets `channelId` accordingly ([notifications.md § Push](../backend/notifications.md#push-fcm)). The manifest sets `session_updates` as the default channel (`com.google.firebase.messaging.default_notification_channel_id`), which FCM uses for a push with no `channelId` or one the app hasn't created.
- **Background and killed.** Messages carry a `notification` block, so Android shows them without app code.
- **Small icon.** `drawable/ic_notification.xml`, the mark in one colour, set as `com.google.firebase.messaging.default_notification_icon` in the manifest. Android uses only its alpha, so the app icon would show as a blank shape ([FCM: edit the app manifest](https://firebase.google.com/docs/cloud-messaging/android/get-started#edit-app-manifest)).
- **Foreground.** Android shows nothing in the tray. `FcmPushService` (`lib/core/api/push.dart`) listens to `FirebaseMessaging.onMessage` and passes the title, body and `data` to `main.dart`, which refreshes the Notifications list and badge (Me, with the tab dots) and the lists of the push's area: Messages and Message requests for a `message` push (a request's first message is one too), the friend lists and profiles for `friend_request` and `friend_accepted`, and for a push with a `session_id` Home, Sessions, and that session's page and participants. A `message` push for the chat on screen leaves the Notifications list and Me alone, since that chat marks its messages read as they come. Then it shows a banner at the top of the screen (`showTikumBanner` in `lib/core/widgets/feedback.dart`), with the title on one line and the body on up to two. Tapping it opens the push's location, a swipe up dismisses it, and it hides by itself after 4 s (10 s with a screen reader on). It shows nothing when the user is already on that chat or session, compared with the top-most route (`GoRouter.state.matchedLocation`), since chats are pushed over the shell.
- **Taps.** `FirebaseMessaging.instance.getInitialMessage()` (cold start) and `onMessageOpenedApp` (background) give the `data` map. The page opens as soon as Me shows a profile, its device copy included, and doesn't wait for the permission or the token. When Me fails (offline), the push waits for the next start; signing out drops it. Route by `data.type`: `message` → chat `chat_room_id`; `friend_request`/`friend_accepted` → Notifications, Friends tab; a `session_reminder` with a `session_end_time`, the host's attendance reminder → Mark attendance until 48 hours after that time; everything else with a `session_id` → that session. Then refresh the Notifications badge.

([FlutterFire: Cloud Messaging](https://firebase.google.com/docs/cloud-messaging/flutter/client), [receive messages](https://firebase.google.com/docs/cloud-messaging/flutter/receive))

## Invite links and deep links

An invite link opens the session page and follows the session's privacy ([participation.md § POST /sessions/{id}/join](../backend/api/participation.md#post-sessionsidjoin)). It needs an account, because joining, requesting and chatting need one anyway, so there is one session page for everyone. It opens the Play Store page when Tikum isn't installed.

| Piece | Status |
| --- | --- |
| Link format | `${API_URL}/s/{session_id}`: the API's own public address (the Tailscale Funnel host), so no separate domain is needed. |
| Android App Links | Not verified. Android checks a host by fetching `https://{host}/.well-known/assetlinks.json` on port 443, and the API is public only on the Funnel's port 10000 ([Android: verify App Links](https://developer.android.com/training/app-links/verify-applinks)). Verification would fail, so `AndroidManifest.xml` has no intent filter for `https` links, and the link opens in the browser. |
| Opening the app | The browser opens the API's `/s/{id}` page, with an "Open in Tikum" button (`intent://app/s/{id}#Intent;scheme=tikum;package=com.tikum.tikum;end`) that a second intent filter, `tikum://app/s/`, takes. Without the app, Chrome opens its Play Store listing. No deferred deep linking: after installing, the person taps the link again. |
| Link preview | Chat apps such as WhatsApp show a card with the session's cover (or category photo), name, start and venue, from the page's Open Graph tags ([conventions.md § Invite link page](../backend/api/conventions.md#invite-link-page)). A `friend_only` session gets no preview. |
| Logged out | Keep the pending link, run log in or sign-up and onboarding, then open it. |
| Routing | `go_router` route `/s/:id` redirects to `/session/:id`, which calls `GET /v1/sessions/{id}`. Back from a page a link opened goes Home. |
| In a chat | `inviteLinkSessionId` (`core/format.dart`) recognises a link with the same scheme, host and port as `inviteLink`, plus the path `/s/{id}`. Tapping it pushes `/session/{id}` without leaving the app. The card under the message comes from `sessionProvider`, the same `GET /v1/sessions/{id}`. Other addresses go to `url_launcher` (`LaunchMode.externalApplication`). |
| Profile links | `${API_URL}/u/{user_id}` (`profileLink`) works the same way: the API's `/u/{id}` page, `tikum://app/u/`, the route `/u/:id` to `/user/:id`, and `profileLinkUserId` in a chat, where the link gets no card. The page has no preview and doesn't name the person ([conventions.md § Invite link page](../backend/api/conventions.md#invite-link-page)). |

`/s/{id}`, its images and `/u/{id}` are the API's only routes outside the `/v1` prefix (`app.setup.ts`). Opening links straight in the app needs the page and `assetlinks.json` on a host that is public on port 443, such as a domain, which would also keep the Tailscale machine name out of shared links.

## Calendar and share

Both run on the device with data the app already has (thesis §3.3.4c). No API call.

- **Add to calendar** (Fungsi 10, sessions the user hosts or joined): `add_2_calendar` with name, start and end (instants, so the calendar app converts them correctly), venue name and address, and a description naming the host ("Tikum session hosted by Raka.") plus, for `open` and `request` sessions, the invite link. The user saves the event in the calendar app. On Android 11+ the app sees only the activities its manifest names under `<queries>`, so the manifest lists the calendar insert intent; with no calendar app to take it, a toast says "Couldn't open the calendar". Tikum has no calendar screen, and the event isn't updated afterwards; changes still arrive as notifications.
- **Share link** (Fungsi 6): `share_plus` with the name, date, time (formatted in WIB), venue, link, and the session photo as the preview. Copy link copies only the link. Anyone who can see the session can share it, so the Options sheet says "link", not "invite link": opening the link creates no invitation and follows the session's privacy like any other visit. Invite friends, where the host invites, keeps "Invite link". Not offered for `friend_only` sessions, and Invite friends shows no link box for them. Android 13+ shows its own copy confirmation, so the "Link copied" snackbar is shown only below API 33.
- **Share profile** (my profile and another user's): `share_plus` with the name, username and profile link ("Raka Pratama (@raka) on Tikum").

## Data freshness

The app keeps the signed-in user's last API answers on the device and opens on them while it loads the current ones, as WhatsApp does. `LocalStore` (`core/local_store.dart`) keeps each answer as the API's JSON, one file per key in `<cache>/local_store/<user id>/`, written to a new file that then replaces the old one. The kept answers are Me, Home, Your tickets, the categories, Sessions, the Social chats and message requests, each opened chat and its latest page of messages, the three Notifications tabs (needs your action and the first page), the friend lists, blocked users, each opened session and profile, and the districts. On a provider's first load in an app run, its copy shows while the request runs; the answer then replaces it and is kept. The state meanwhile is loading with the copy as its value, as Riverpod's own offline persistence restores a stored state ([offline](https://riverpod.dev/docs/concepts2/offline)), so a read of the provider's `.future` gets the answer, not the copy. Screens show the copy; what acts on the data waits for the answer (`KeepsCopy.showsCopy`): the unread divider in a chat, marking a Notifications tab read, loading more notifications, and the Edit profile and Edit session forms, which save against what they opened with. The districts (`districtsProvider`) are the exception: they are the app's largest answer and only a migration changes them, so a copy younger than a day is the answer, for `.future` too, and the API isn't asked. A copy that is a day old, dated in the future (the clock was changed) or unreadable counts as none. When the request fails, for example offline, the copy stays on screen. Signing out, or a reset link that signs in another account, starts the app's state again empty: `TikumRoot` (`main.dart`) gives the app a new `ProviderScope`, because a provider that loads again keeps its last value meanwhile, so the next account would see the last one's name, chats and sessions until its own answers came, and for good if they failed. The new scope starts in the sign-in state the last one ended in (`startingAuthProvider`), so another account's reset link still opens Set new password. Supabase hands each new listener every auth event since launch (`onAuthStateChange` is a `ReplaySubject`, [gotrue_client.dart](https://github.com/supabase/supabase-flutter/blob/gotrue-v2.27.3/packages/gotrue/lib/src/gotrue_client.dart)), so the new scope's `AuthNotifier` counts a sign-out only without a session and a reset link only with one: otherwise a reset link used earlier in the run would open Set new password after the sign-out. When a later load fails, the screens keep what they show, copy or answer; only a first load without a copy shows an error, with Try again. Riverpod's `persist` itself isn't used: it deletes the stored state whenever the provider's state is an error ([`persist`](https://pub.dev/documentation/riverpod/latest/experimental_persist/NotifierPersistX/persist.html)), so a load that fails offline would delete the copy. The copy's statuses for my messages come from the room's own copy. A load that another one replaced keeps nothing, so an answer that arrives after a sign-out isn't kept for the next user. Signing out deletes every copy once the writes under way finish; opening a user's store deletes any other user's folder and the copies not written for 30 days. The web build and sample data keep none. Actions still need the API: nothing is queued offline except the messages in a chat's outbox.

Session covers and profile photos have a `LocalStore` of their own (`photoStoreProvider`), in `<cache>/photos/<user id>/`, so an app start doesn't download them again. A public link names one file for good ([storage.md § Reading files](../backend/storage.md#reading-files)), so a kept photo never goes stale. `TikumNetworkImage` (`core/widgets/image.dart`) shows the kept file, or downloads the photo and keeps it. The folder is apart from the answers' because a store looks at every file it has before its first read. When it opens, it deletes the photos kept for more than 30 days, then the oldest ones over 100 MB. Signing out deletes them all, like the copies. Chat photos aren't kept: they're private, and unsending a message deletes them.

What the user wrote and hasn't sent has a `LocalStore` of its own (`unsentStoreProvider`), in `unsent/<user id>/` of the app's files folder: Android empties the cache folder when storage runs low, and so does Clear cache. It keeps the messages in the chats' outboxes, with their photos and videos, until they're sent ([§ Uploads](#uploads)), and each chat's draft: its text, reply and mentions, written when the chat is left or the app is hidden. Nothing in it gets too old, and signing out deletes it like the copies. A password reset link doesn't, unless it signs in another account. The photos and videos picked for a draft stay in memory, so they're there again until the app closes.

Lists (Home, Sessions, Social and the Friends page, Notifications) and profiles load on open, on pull-to-refresh, when the app returns to the foreground, and when a push for that area arrives. The user's own actions reload the lists they change: a session action (publishing, joining, leaving, approving, cancelling, rescheduling, editing) also reloads Social, whose session chat it changes, and a block or unblock also reloads the Discover search results, which leave out the sessions of people blocked either way. The Discover search results and category lists load on open, on pull-to-refresh, when the app returns to the foreground, and again each time one is reopened. A hosted session's participants load again each time Who's going or Mark attendance is opened. The open chat is the only live screen. Joining, leaving, cancelling a request and answering an invitation return the updated [Session](../backend/api/objects.md#session), so the session page shows that answer, and keeps it as the device copy, without a refetch. Only its `distance_km` stays the one on the page, because these requests send no location. After the host's actions the page refetches, except after an invitation: it changes only who is invited, which Invite friends shows by itself, so the participants load again once, when that page closes. When the API refuses the action (a `409` because the session filled, the deadline passed or the invitation expired), the page, its participants and the lists load again too, so the page shows what changed meanwhile.

## Changes before the API answers

A change shows as soon as it is tapped. Two kinds of stores in `core/pending.dart` hold it, and screens show the loaded data with them on top, so two pages with the same item agree and leaving a page loses nothing.

- **Removals** (`removedProvider`, `unsentProvider`) are ids: a deleted draft, a declined, cancelled or ended friendship, a message deleted for me or unsent. The item hides at once. Undo or a failed request brings it back. Once the API has removed it, its id stays in the store, because no id is used again.
- **Values** (`Pending`) are a reaction, a chat pinned or archived, a friend request sent or accepted, an unblock, and a push toggle. The new value shows while the request runs, then until each loaded answer that has it (the list, and the person's profile) has loaded again, also when their page is gone. If one fails to load, the new value stays, because the API has it and the old answer is wrong. A refusal takes it back at once.

Where the API can't reverse a removal, Undo delays the request (`UndoToasts`): it is sent when the toast closes, when its page closes, or when the app goes to the background. Declining a session invitation can be reversed ([participation.md](../backend/api/participation.md)), so it is sent at once and Undo sends a second request.

## References

- Supabase Flutter: [reference](https://supabase.com/docs/reference/dart/introduction), [Google sign-in](https://supabase.com/docs/guides/auth/social-login/auth-google?platform=flutter), [deep linking](https://supabase.com/docs/guides/auth/native-mobile-deep-linking?platform=flutter), [Realtime](https://supabase.com/docs/reference/dart/subscribe), [Storage uploadToSignedUrl](https://pub.dev/documentation/supabase_flutter/latest/supabase_flutter/StorageFileApi/uploadToSignedUrl.html)
- FlutterFire: [setup](https://firebase.google.com/docs/flutter/setup), [Cloud Messaging](https://firebase.google.com/docs/cloud-messaging/flutter/client)
- Android: [App Links](https://developer.android.com/training/app-links), [notification permission](https://developer.android.com/develop/ui/views/notifications/notification-permission), [notification channels](https://developer.android.com/develop/ui/views/notifications/channels), [photo picker](https://developer.android.com/training/data-storage/shared/photopicker)
- Flutter: [deep linking](https://docs.flutter.dev/ui/navigation/deep-linking), [go_router](https://pub.dev/packages/go_router), [Riverpod](https://riverpod.dev/)
