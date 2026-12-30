# QA testing guide

A starting point for someone joining to test Tikum by hand. It explains what the app does, how the code is organised, how to get the app running, what to test, and how to report what you find. You don't need to read the code to test. The code map is there so a bug report can point at the right place.

The rules each screen must follow live in [frontend/app-structure.md](frontend/app-structure.md). This guide links to it instead of repeating it: when a checklist item links there, that page is the expected result.

## Tikum in one minute

Tikum is an Android app for finding people to do things with. A **host** creates a **session** (a badminton game, a karaoke night, a study group) with a time, a place, a fee and a minimum and maximum number of participants. Other users find it on Home or Discover and join it. Every session has a group chat. Before the **confirmation deadline** the host can approve requests and people can join; at the deadline the minimum is checked, and a session under its minimum can cancel itself (auto-cancel) or be rescheduled. Participants can leave until the start, giving a reason.

The terms you'll see in the app and in the code are listed in the [glossary](README.md#glossary).

## How the pieces fit

```text
Flutter app (app/)  ──HTTP──▶  NestJS API (api/)  ──▶  Postgres (Supabase)
     │                                  │
     ├── sign-in ─────▶ Supabase Auth   └── jobs: reminders, deadlines, push (FCM)
     ├── live chat ◀── Supabase Realtime
     └── photos/videos ─▶ Supabase Storage (upload URLs from the API)
```

What this means for testing:

- The **app** draws the screens and checks simple input (empty fields, password length). A layout problem, a wrong label, a wrong colour or a button that does nothing is an app bug.
- The **API** owns every business rule: who may join, the deadline, fees, capacity, who can see what. A wrong result after you press a button (joined a full session, could edit someone else's session) is usually an API bug.
- **Timed things** (reminders, the confirmation deadline, auto-cancel) are run by background jobs in the API, so they happen a little after the exact minute, not instantly.

If you can't tell which side is wrong, report it anyway. The developers can find out from the API logs.

### Live API or sample data

Every request goes through `TikumApi` (`app/lib/core/api/tikum_api.dart`). Which backend answers depends on `app/env.json`:

- **Live.** With `API_URL`, `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` all set, sign-in uses Supabase Auth and every documented route (the `liveRoutes` list) goes to the real API. Test builds from option A below run this way. Test in this mode: data is shared between devices, so two-person flows (host and joiner, friend requests, chat across phones) work end to end.
- **Sample.** With any of the three missing, the app runs on an in-memory sample backend (`app/lib/core/api/sample_*.dart`) that answers in the same shapes. Data lives on one device and resets when the app restarts, and any valid email with a strong password signs in. It's only for checking layouts and wording without a backend, so don't report missing two-person behaviour there as a bug.

Known gaps in live mode. Note these as "known gap", not as bugs:

- In a build without `GOOGLE_WEB_CLIENT_ID`, Sign in with Google shows an "isn't available yet" message.
- Rejecting a request, unblocking, unfriending and declining a message request have no Undo, because the API can't reverse them. Unsending a message still has Undo.

## Get the app running

There are two ways. Ask the team which one to use.

**A. Install a test build (easiest).** A developer builds an APK that points at the deployed backend and sends it to you. Install it on an Android phone (allow "install unknown apps" for your file manager) and skip to [Test accounts](#test-accounts).

**B. Run everything on your computer.** Follow the root [README](../README.md): Prerequisites, Local setup, then Running → API and Running → App. Things that trip people up:

| Problem | Fix |
| --- | --- |
| The app can't reach the API on the emulator | The emulator reaches your computer at `10.0.2.2`, not `localhost` ([README § Local setup](../README.md#local-setup)). |
| The app can't reach the API on a real phone | Use your computer's LAN IP in `app/env.json`, or run `adb reverse tcp:3000 tcp:3000` and `adb reverse tcp:54321 tcp:54321`. |
| Location search shows nothing | Place search needs a real `GOOGLE_MAPS_API_KEY` in `api/.env`. Without one, `/places/*` fails on purpose. Ask for the key or note it as "not testable". |
| The location picker shows a drawing instead of a map | The map needs `MAPS_API_KEY`: in `app/env.json` for web, in `app/android/local.properties` for Android. Without it the drawing is expected. |
| No push notifications | Push works on Android only, and the API needs `FIREBASE_SERVICE_ACCOUNT`. Allow notifications when Android 13+ asks. Without it, check the in-app Notifications screen instead. |
| Sign-up code never arrives | Local email confirmation is off, so Create a password signs you in straight away, with no code page. On the deployed backend the code comes from the team's Gmail account, so check spam; Resend code works once a minute. |
| Password reset email | Locally it lands in the mail testing UI (`http://127.0.0.1:54324`), not in a real inbox. The link has to open on the phone that asked for it: run `adb reverse tcp:54321 tcp:54321` and `adb reverse tcp:54324 tcp:54324`, then open `http://127.0.0.1:54324` in the phone's browser and tap the link there. On the deployed backend the email comes from the team's Gmail account, so check spam. |
| The reset link opens a web page instead of the app | The local stack reads the allowed redirect (`tikum://auth-callback`) when it starts. Run `pnpm exec supabase stop`, then `pnpm supabase:start`, and send a new link. |
| You want a clean start | `pnpm exec supabase db reset` wipes the local database and reapplies the migrations and seed data. |

### Test accounts

The local database starts with places (kecamatan and kelurahan) and categories, but **no users and no sessions**. Create them through the app:

1. Sign up three accounts, e.g. `host@test.local`, `joiner@test.local`, `friend@test.local` (any email works locally; passwords need at least 8 characters with a letter and a number).
2. Use two devices, or one emulator and log out and in between accounts. Many flows need two people: a host and a participant, or two friends. This only works in live mode ([Live API or sample data](#live-api-or-sample-data)).
3. Write down which account did what. Every bug report needs it.

### Debug tools

In a debug build (`flutter run`), your own **Profile** page has two extra buttons:

- **Component gallery** (`/dev/components`): every shared widget (buttons, inputs, cards, rows) in all its states. Good for checking light and dark colours and text size quickly.
- **Figma frames** (`/dev/frames`): screens rebuilt from the Figma mockup with sample data, to compare with the design.

They don't exist in release builds, so test builds from option A won't have them.

## Where things live in the code

```text
app/lib/
├── main.dart              App start: theme, router, Supabase init
├── core/                  Shared by all features
│   ├── router.dart        Every screen's route (URL) and the bottom tab bar
│   ├── theme.dart         Colours (dark and light), text styles, fonts
│   ├── api/               HTTP client for the API, error messages
│   ├── models/            Data shapes received from the API (Session, Profile, …)
│   ├── format.dart        Dates, money (Rp), distances
│   └── widgets/           Shared widgets: buttons, inputs, cards, rows, chat bubbles, icons
└── features/              One folder per area of the app
    ├── auth/              Sign in (email first), reset password, onboarding
    ├── home/              Home tab
    ├── discover/          Discover tab, category pages, the filter sheet
    ├── sessions/          Create, edit, drafts, location picker, session page, Sessions tab
    ├── participants/      Who's going, invite friends, mark attendance
    ├── chats/             Social tab, message requests, chat screen, media viewer, new message and group
    ├── notifications/     Notifications screen
    └── users/             Profiles, friends, settings, blocked users, report sheet
```

Screens by route, so a bug report can name the file:

| Route | Screen | File |
| --- | --- | --- |
| `/login`, `/reset-password`, `/set-password` | Sign in (email, then password, Create a password or the code), Reset password, Set new password | `features/auth/*_screen.dart` |
| `/onboarding` | Onboarding: name and username, interests, location, notifications, display | `features/auth/onboarding_screen.dart` |
| `/home` | Home tab | `features/home/home_screen.dart` |
| `/discover`, `/discover/category/:slug` | Discover, category list | `features/discover/discover_screen.dart`, `category_screen.dart` |
| `/create`, `/create/new`, `/create/location…` | Create session, drafts sheet, location picker | `features/sessions/create_session_screen.dart`, `drafts_sheet.dart`, `location_screens.dart` |
| `/session/:id` | Session page (participant and host view) | `features/sessions/session_detail_screen.dart`, `host_session_view.dart` |
| `/sessions` | Sessions tab | `features/sessions/my_sessions_screen.dart` |
| `/inbox`, `/message-requests`, `/chat/:id`, `/new-message` | Social, message requests, chat, new message | `features/chats/*` |
| `/notifications` | Notifications | `features/notifications/notifications_screen.dart` |
| `/profile`, `/profile/edit`, `/user/:id` | Own profile, edit profile, someone else's profile | `features/users/profile_screen.dart`, `edit_profile_screen.dart`, `other_profile_screen.dart` |
| `/friends`, `/friends/add` | Friends (from Profile), add friends | `features/users/friends_screen.dart`, `add_friends_screen.dart` |
| `/settings/…` | Settings, change password, blocked users, help, terms | `features/users/settings_screen.dart` and its neighbours |

**Finding the code for something on screen:** search the repository for the exact text you see (VS Code: Ctrl+Shift+F, e.g. `Show sessions`). The screen's file is almost always the first hit.

The API mirrors the same areas in `api/src/<module>/` (`sessions`, `participants`, `chats`, `friends`, `notifications`, `safety`, …). Each endpoint is documented in [backend/api](backend/api/README.md).

## What to test

Work through the areas in order: later areas need the sessions and friends created in earlier ones. Tick each box when the result matches; anything else is a bug report. Run the whole list once in **dark** theme (the default) and spot-check in **light** theme and the largest text size (Settings → Display).

### 1. Sign-in and onboarding

- [ ] Type a new email and Continue: Create a password opens. Create one; on the deployed backend, Check your email takes the 6-digit code from the email. Onboarding follows: name and username, interests, location, notifications (Android 13+ only), display.
- [ ] On the name page, the username follows what you type as the name until you edit it. A username someone has comes back with a free one filled in.
- [ ] No permission dialog appears until you tap Allow location access or Turn on notifications. Deny location: the kecamatan search appears, and Continue waits for a pick. Deny notifications: a warning line and Continue. The picked kecamatan shows as Home area in Settings. On display, tapping a theme, text size or accent colour changes the app at once.
- [ ] Close the app on the interests page after the name page and open it again: onboarding opens again, without the name page.
- [ ] A wrong password, a malformed email, a weak password (under 8 characters, or without a letter and a number), two different passwords and a wrong code each show a clear message, not a crash. An email that signed up with Google says "This account signs in with Google."
- [ ] Log out (Settings), log back in: you land on Home with your data.
- [ ] Your email → Continue → Forgot password? (the email is filled in) → Send reset link: the password page shows "Reset link sent. Check your email." Open the email on the same phone ([Get the app running](#get-the-app-running), Password reset email) and tap the link: the app opens Set new password. A weak password is refused. A good one signs you in on Home, and it works after logging out and in again ([app-structure § Sign-in and onboarding](frontend/app-structure.md#sign-in-and-onboarding)).
- [ ] Log out and tap the same reset link again: the app opens Reset password with "That link expired or was already used", and a new link can be sent from there.
- [ ] Sign in with Google opens the account picker and signs you in. Closing the picker does nothing. A first Google sign-in opens onboarding with the Google name filled in.
- [ ] Turn off Wi-Fi and data, then try to log in: a connection error appears, and the button works again afterwards.

### 2. Home and Discover

- [ ] The first time Home opens, Android asks for your location. Allow it: distances are measured from where you are. Deny it: Home still loads, and distances are measured from your Home area.
- [ ] Home shows the sections of [app-structure § Home](frontend/app-structure.md#home) in that order, and hides those without sessions. An account without tickets, interests or friends gets a card with a button for each.
- [ ] While a session you host or joined is on, it's the first row of Your tickets, with Ongoing on the stub.
- [ ] Discover lists the categories with image, name and example activities. A category opens its page, with no filter on.
- [ ] A category and a search show the same filter chips. Each filter changes the results as described in [app-structure § Discover](frontend/app-structure.md#discover): date, time range, distance, area, fee, spots available.
- [ ] Search finds a session by part of its name.
- [ ] Session cards show the cover (or the category image), start, fee, category, spots taken with reserved spots, and the venue, then the kecamatan and the distance ([app-structure § Cards and rows](frontend/app-structure.md#cards-and-rows)).

### 3. Create a session (as the host account)

- [ ] Every field follows [app-structure § Create session](frontend/app-structure.md#create-session). Try the edges: a start less than 1 hour away, a minimum above the maximum, a Split total with reserved spots, an Others session without an activity.
- [ ] The Split total preview matches the example (Rp500k for 5–10 participants shows "Rp50k–100k / person").
- [ ] Location picker: search a venue, drag the pin, change the area (only the 6 nearest), edit the venue details, save.
- [ ] Use current location (the button on the map, and the row in the search) moves the pin to where you are. With location off or denied, it says "Couldn't get your location".
- [ ] Drafts: change a field, press X, choose Save as draft. + on the bottom bar now opens the drafts sheet. Delete a draft and Undo it.
- [ ] Create one session of each privacy: Open, Request and Friends only. Keep them for the next steps.

### 4. Find and join (as the joiner account)

- [ ] Join the Open session: the slot count goes up, the session appears in the Sessions tab and its chat appears in Social.
- [ ] Request to join the Request session: its row in the Sessions tab shows REQUESTED, and on Home when it is one of the next two. As the host, approve it in Who's going.
- [ ] The Friends only session doesn't show on Home or in search, and can't be joined, until the two accounts are friends (step 6).
- [ ] Join and Request to join open a confirmation popup first, on free and paid sessions. Cancel joins nothing.
- [ ] Leave asks for a reason and works until the session starts, after the deadline too. The host sees the reason in the notification. Once joined, Chat is always the main button, after the end too ([app-structure § Session page](frontend/app-structure.md#session-page)).
- [ ] Add to calendar and Share or Copy link work. Friends only sessions have no invite link, here or on Invite friends.
- [ ] Tapping an invite link (`<API_URL>/s/<id>`) opens the invite page in the browser, and its Open in Tikum button opens the session in the app. Signed out, it opens after logging in.
- [ ] Open an invite link while logged out: you're sent to log in first, then land on the session.

### 5. Host tools (as the host account)

- [ ] The host's session page keeps the same parts in every state, with the description and with Chat always in the bar ([app-structure § The host's page](frontend/app-structure.md#the-hosts-page)).
- [ ] Who's going: approve and decline requests, invite friends, see reserved spots in the spots taken count. On a full session Approve is off and Invite friends is gone, until the maximum is raised in Edit session. At the confirmation deadline the requests and Invite friends go, also while the page is open, and the list of who joined stays.
- [ ] Edit session: a small change (the description) saves in place. The form itself never warns. Saving an important change (venue, time, a higher fee) asks "Move Futsal Night to a new session?" and names what changed. On confirm, the old session says "Moved to a new session" with what changed, and the new one links back to it ([app-structure § Moved to a new session](frontend/app-structure.md#moved-to-a-new-session)).
- [ ] Cancel session (from the options of any upcoming session you host, or the under-minimum notice): a reason is required, participants see it, and the chat becomes read-only.
- [ ] Reschedule appears only for a session under its minimum after the deadline. It creates a new session and invites the old participants.
- [ ] After a session ends: Host again opens Create pre-filled ([app-structure § Host again](frontend/app-structure.md#host-again)), and Mark attendance (A–Z, Check all, uncheck no-shows) sits under Who's going from the start until 48 hours after the end.

### 6. Friends, profiles and safety

- [ ] Add friend → Requested → the other account accepts (from the profile, Notifications → Friends or Social → Friends) → both show Friends. Cancelling, declining and unfriending aren't announced to the other person.
- [ ] Tapping the friend count on your profile opens the Friends page with the same list as Social → Friends, and Back returns to your profile.
- [ ] Another user's profile shows attendance ("12 of 13" attended), the friend button, and Share profile, Report and Block under ⋯.
- [ ] Each count on a profile opens its list, also on the profile of someone you blocked. With "Who can see my friends" on Only me, another account that taps your friend count reads "This friends list is private".
- [ ] The friend button says and does the same on a profile, in the people search and under Sent requests: tapping Requested asks before it cancels, and tapping Friends asks before it unfriends.
- [ ] The share icon on your own profile, and Share profile under ⋯ on someone else's, open the Android share sheet with a link (`<API_URL>/u/<id>`). The link opens a page that doesn't name the person, and its Open in Tikum button opens the profile in the app. Back then goes Home. Sent in a Tikum chat, the link opens the profile directly.
- [ ] Block a user: they disappear from search and can't message you. Unblock in Settings → Blocked people.
- [ ] Report a session, a host, a message and a user: each sends without an error.

### 7. Chat and Social

- [ ] Session chat: with the chat open on both devices, messages arrive on the other one without refreshing.
- [ ] Send several messages quickly: each shows at once as Sending… and they arrive on the other device in the order written. With mobile data and Wi-Fi off, a message shows Not sent. Turn them back on, tap it and Send again: it arrives once.
- [ ] Links: send a session's invite link (Share or Copy link on the session page) and a web address. Both are underlined. The invite link has the session card under it, and tapping the link or the card opens the session in the app. The web address opens in the browser ([app-structure § Chat](frontend/app-structure.md#chat)).
- [ ] A message from a non-friend shows up under the Message requests row at the top of Social, with Accept, Delete and Block.
- [ ] Photos and videos: up to 10 items per message, a caption under the media, and the full-screen viewer with Save ([app-structure § Chat](frontend/app-structure.md#chat)).
- [ ] Send a video of up to 1 minute, recorded or chosen. A longer one is refused. The tray shows a spinner while it's compressed, then its poster and length. In the chat, tapping it opens the viewer, which plays it.
- [ ] In the viewer, the share button saves or shares the photo or video. Someone else's also has Report under ⋯.
- [ ] New group chat with several friends. Members can add their own friends, and leave with ⋯ → Leave group: the chat goes from their Messages, and the others see "Bima left the group".
- [ ] A cancelled or rescheduled session's chat moves to Archived and is read-only: a bar in place of the message field opens the session page. When the host cancelled or moved it, the last line is "Bima cancelled the session" or "Bima moved this to a new session" in the chat and in Social alike; the host reads "You".
- [ ] In a direct chat, block the other person under ⋯: a bar in place of the message field unblocks them, and ⋯ no longer offers Block.

### 8. Notifications and settings

- [ ] Notifications has Sessions, Friends and System tabs. Unread ones, and invitations and requests that still need an answer, sit under "New"; the rest sit under "Earlier", faded. Every card on Sessions opens its session, and answering there moves it to "Earlier". The Home icon shows a dot while anything is unread.
- [ ] Chat messages never appear in Notifications, and notifications never appear in Social.
- [ ] Settings → Display: Text size, Theme and Accent colour change the whole app at once and stay after restarting the app. Each accent colour shows in both dark and light theme and in the photo viewer; avatars and the map pin stay violet.
- [ ] Home area, the push notification toggles, Who can message me and Change password all save.
- [ ] Android Settings → Apps → tikum → Notifications lists five notification channels (Android may call them categories): Session updates, Reminders, Invitations, Messages, Recommendations.
- [ ] Settings → Help & feedback → Contact us opens your mail app addressed to the team. Without a mail app, a message shows the address instead. A build without `CONTACT_EMAIL` has no Contact us row.

### Checks on every screen

- [ ] Back (system back and the arrow) returns to the previous screen and never exits the app by surprise.
- [ ] Nothing is cut off or overlapping on a small phone or at the largest text size.
- [ ] Text is readable in both themes.
- [ ] Loading shows a spinner or skeleton, empty lists say why they're empty, and errors say what to do.
- [ ] With TalkBack on, buttons and icons read a meaningful label.
- [ ] The app is in English everywhere, except Indonesian place names.

## Automated tests

These run in CI on every pull request. You don't have to run them, but they show what's already covered, so you can focus manual testing elsewhere.

```bash
cd app && flutter analyze && tool/test-shard.sh  # app: static checks and all tests
pnpm --filter api test                           # API unit tests
pnpm --filter api test:e2e                       # API end-to-end tests (local Supabase running)
```

App tests sit in `app/test/`, named by area (`browse_test.dart`, `create_test.dart`, `chat_test.dart`, `light_mode_test.dart`, …). API end-to-end tests sit in `api/test/` (`sessions.e2e-spec.ts`, `reschedule.e2e-spec.ts`, `safety.e2e-spec.ts`, …). A bug you find by hand is a good candidate for a new test: say in the report that no test caught it.

## Reporting a bug

Open a GitHub issue on the repository, one bug per issue, with this template:

```markdown
**Title:** <screen>: <what goes wrong>   e.g. "Create session: Split total shows Rp0 with reserved spots"

**Steps**
1. Log in as host@test.local
2. Create → Fee type Split total, Rp500.000, 5–10 participants, 2 reserved spots
3. Look at the per-person range

**Expected:** Rp50k–100k / person (docs/frontend/app-structure.md § Create session)
**Actual:** Rp0 / person
**Severity:** High
**Build:** test APK from <date> / local main at <commit>
**Device:** Pixel 7 emulator, Android 15, dark theme, default text size
**Screen file (if known):** app/lib/features/sessions/create_session_screen.dart
**Screenshot / screen recording:** attached
```

| Severity | Meaning |
| --- | --- |
| Critical | A crash, lost data, someone sees or changes data they shouldn't, or you can't log in |
| High | A main flow (create, join, chat) can't be completed |
| Medium | A wrong result or wrong text, with a way around it |
| Low | A visual detail, typo or spacing |

Always include the expected result and where it comes from (a doc section or the Figma screen). "It feels wrong" is still worth reporting; say so, so the team can decide whether it's a bug or a design question.
