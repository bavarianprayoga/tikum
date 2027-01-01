# App structure

The app's screens, what each one contains, and the product rules that apply only on the device. The Figma page "Tikum Mockup 8 Golden Rules" is the visual reference ([root README](../../README.md#documentation)). The data and rules behind each screen are in the [API contract](../backend/api/README.md), and how the app talks to the backend is in [architecture.md](architecture.md).

## Language

Tikum is English only, app-wide: screens, notification text and push. Settings has no language option. Kecamatan and kelurahan names stay in Indonesian, as Kemendagri writes them. Google and the reverse geocoder are still asked for Indonesian results, so an address reads as it's written on site ([reference-data.md § GET /places/{place_id}](../backend/api/reference-data.md#get-placesplace_id)). That isn't the app's language.

The UI says "session" everywhere, including the Sessions tab. "Activity" names only what people do, as in the [category rules](../backend/api/reference-data.md#category-rules) and the activity of an Others session.

## Navigation

| Element | Contents |
| --- | --- |
| Bottom bar | Home, Discover, Create, Social, Sessions. While notifications are unread, the Home icon shows a dot, so they're noticed from the other tabs. The Social icon shows a count instead: the chats in Messages with an unread message (muted ones too, not the ones I archived) plus the waiting message requests. Both come from Me's badge counts ([objects.md § Me](../backend/api/objects.md#me)), loaded again on resume, on a push, and after opening a chat, answering a request, or pinning or archiving a chat. The open tab's icon is filled, the others are outlined with a light tint. |
| Top bar | Home only: Profile and Notifications (with the unread count). The other tabs and their sub-screens show their title and their own actions. |
| Shaking icons | The bell on Home and the Social icon shake once (700 ms, `TikumMotion.shake`) when their count goes up, and when the app opens with something unread. On the other tabs the Home icon shakes in the bell's place. Social doesn't shake while it's open, and switching tabs shakes nothing. What arrives while another page covers the bars only changes the count. With the phone's animations off nothing moves. |
| Notifications | Three tabs ([api/notifications.md](../backend/api/notifications.md)). **Sessions:** invitations, approvals, changes, cancellations and reminders, all as tickets with the session's cover photo and date, which open the session, where the user answers. Each type has one sentence ([notifications.md § Content templates](../backend/notifications.md#content-templates)). **Friends:** friend requests (Decline, Accept) and accepted requests. **System:** account and safety notices (report reviewed, password changed, message request removed, terms updated, account warnings). Every tab has two groups, newest first: "New" for the notifications that were unread when it opened, each with a dot, and those that still need the user's answer, and "Earlier", faded, for the rest. Opening a tab marks it read, but the groups stay until the user leaves the screen, except that an answered one moves to "Earlier". |
| Social | Messages and friends. Notifications never appear in Social, and chat messages never appear in Notifications ([notifications.md § Chat messages](../backend/notifications.md#chat-messages)). |

Each kind of information has exactly one place.

## Home

The title is "Home". Everyone gets the same sections in the same order. A section without sessions is hidden, but Your tickets, Recommended for you and Friends' sessions show a card until the user has tickets, interests and friends. The three cards look the same: "Sessions … show up here" and one button.

| Section | Contents | Card |
| --- | --- | --- |
| Your tickets | The next two sessions the user hosts, joined or asked to join that haven't ended, as ticket rows with the date on the stub: a preview of the Sessions tab. A session that is on now comes first, with Ongoing on the stub. | Find sessions, which opens Discover. |
| Browse categories | One small ticket per category; tapping one opens it in Discover. | |
| Recommended for you | Sessions in the user's interest categories. | Choose interests, which opens onboarding's Interests step. |
| Friends' sessions | Sessions a friend hosts or joined. | Find friends, which opens Add friends. |
| From hosts of sessions you've joined | New sessions by hosts whose sessions the user joined before, also when they aren't friends. | |
| Popular sessions | Last: popular sessions nearby (anywhere while there is no location and no Home area) as ticket rows, up to 5, leaving out Recommended's sessions, so Home is never empty. | |

Data: [`GET /home`](../backend/api/sessions.md#get-home), and [`GET /me/sessions`](../backend/api/me.md#get-mesessions) `scope=upcoming` for Your tickets, a page of 10 at a time until two sessions that haven't ended turn up. A session that began before midnight and is still on isn't in that list, so Your tickets takes it from `happening_now`.

## Discover

- A search field at the top.
- Below it, the categories in one column, or more on a [wide screen](#wide-screens). A category card shows the category's default image, its name and its example activities (the helper text of the [category rules](../backend/api/reference-data.md#category-rules), as in onboarding). Tapping it opens the category's page.
- A category and a search show the same page: the search field, the filter chips, the number of sessions and their cards. A category's field searches within that category. No filter is on until the user turns one on. Without results, "No sessions found" takes the place of the number and offers Browse categories, on both.

| Filter | Rule |
| --- | --- |
| Date | Choose Any date, Today, Tomorrow or Pick a date. The last chip shows the picked day. |
| Time range | Choose Any time, Morning (05:00 to 13:00), Afternoon (11:00 to 19:00), Evening (from 17:00) or Custom. The hours overlap because the whole session must fit. Custom shows Start and End; either can stay on Any, and the clear button puts it back. On Any the picker opens at 00:00 for Start and 23:59 for End, and OK there keeps Any. |
| Distance | Slider from under 1 km to over 20 km, the value shown while dragging. Measured from the current location, or from the Home area when location is off. |
| Area | One kecamatan. Default Any area. Applied together with distance. |
| Fee range | Per-person price. Two chips, Free and Rp200k+ (no maximum), and a slider with two thumbs from Rp1k to Rp200k in Rp1k steps for a paid range. A chip and the slider replace each other; the slider's whole width is any fee. |
| Spots available | Only sessions with a free spot. |

The Filters sheet shows them all in this order. Its apply button reads "Show sessions", without a result count: a count would need a request on every filter change. Data: [`GET /sessions`](../backend/api/sessions.md#get-sessions).

The chips show the filters in the same order, each with its current value or "Any …". Each chip edits only its own filter:

| Chip | Opens |
| --- | --- |
| Filters (with the number of filters on) | The sheet with every filter. Reset turns them all off and keeps the search term. |
| Date | A menu with Any date, Today, Tomorrow and Pick a date. |
| Time | A menu with the same time groups as the sheet. Custom opens Start and End directly. |
| Distance | The distance slider alone, applied with "Show sessions". |
| Area | The Area sheet: a search, Any area, and every kecamatan grouped by city. A tap applies it. |
| Fee | The fee slider alone, applied with "Show sessions". |
| Open spots | Nothing: a tap turns it on or off. |

A choice in a list applies at once and closes it.

## Create session

Create and Edit session are one form: the same fields, labels and help, and only the values differ (`SessionFormFields`). Create also has the cover photo.

One page: the top fields, When and where, People and cost, then More options, folded. Only the optional fields say so; an empty required field shows its error when the host taps Create session.

| Group | Field | Rule |
| --- | --- | --- |
| Top | Cover photo | A header that shows the cover as cards will: the chosen photo, else the category's default image. Its button, Cover photo, opens a sheet: Take photo (the camera), Choose from device, and Remove photo once one is set. Optional. |
| | Name | |
| | Category | Chips, one tap. |
| | Activity | Others only: a required short text (e.g. Camping), shown in place of "Others" (`custom_category`). |
| | Description (optional) | |
| When and where | Start time | A day, then a time, shown as "Sat 15 Nov, 19:00". At least 1 hour away. A new start moves the end with it, so the session stays as long. |
| | End time | Beside Start time, in the same form. Asks for a time only; one not after the start is on the next day. |
| | Location | [Location picker](#location-picker). |
| People and cost | Min people, Max people | Minimum and maximum, each a number with − and +. The host counts as one. |
| | Privacy | Open, Request, Friends only, with what the chosen one means under it. |
| | Fee type | Free; Per person (a fixed price, e.g. a ticket); Split total: the host enters the total cost, and the line under it shows the per-person range from the minimum and maximum participants (Rp500k for 5–10 participants is "Rp50k–100k / person"). |
| More options | Reserved spots | Default 0. Spots for people who come without the app. They count toward the minimum and maximum and take a Split total share. |
| | Auto-cancel if too few join | Toggle: "Cancel if the minimum isn't reached by the deadline". |
| | Confirmation deadline | Default: 24 hours before the start for a session at least 48 hours away, else 1 hour. Latest: 1 hour before the start. |

More options is folded, and its row shows the values ("1 hour before start · Auto-cancel off · 0 reserved"). It opens when one of its fields has an error.

Create session is the only button, fixed at the bottom. Validation: [`POST /sessions`](../backend/api/sessions.md#post-sessions).

### Drafts

- Close (X) or back after changing any field opens "Leave without creating?" with Save as draft and Discard. Save as draft first checks what the API also checks on a draft (the lengths, the numbers, the end after the start, the minimum within the maximum, the reserved spots); a field that fails is marked on the form, as on Create, and nothing is saved. Tapping outside the dialog returns to the form. With no changes, Close leaves directly.
- With saved drafts, + on the bottom bar opens a sheet: New session at the top, then the drafts, newest edited first. Each shows its name (or "Untitled session"), category, start time and when it was last edited, with a delete icon. Deleting closes the sheet and offers Undo. The draft is deleted once the toast closes without Undo, as unsending a message waits, so Undo keeps it as it was, cover included; a failed delete says so in a toast and the draft stays. Without drafts, + opens Create directly.
- A draft whose start time has passed opens with the date and time cleared. Creating the session removes the draft.

Data: [`GET /me/sessions`](../backend/api/me.md#get-mesessions) with `scope=drafts`, [`DELETE /sessions/{id}`](../backend/api/sessions.md#delete-sessionsid).

### Host again

On an ended session the user hosted, Host again is next to Chat. It opens Create pre-filled with everything except participants: name, category, activity, cover photo, location, description, fee, minimum and maximum, reserved spots, privacy, auto-cancel, and the confirmation deadline as the same time before the start, or the default when that time has already passed. The start moves to the same weekday and time in the first week that is at least 1 hour away. Nobody is invited. Weekly hosts use it in place of recurring sessions.

### Location picker

| Screen (Figma) | Behaviour |
| --- | --- |
| 6e Pin | A map with a pin the host can drag. A sheet shows the place name, the address and the area found for the pin. While the user moves the map, the search bar and the sheet step aside and the pin lifts; they come back when it stops, and the pin is looked up then ([`GET /places/reverse-geocode`](../backend/api/reference-data.md#get-placesreverse-geocode)). |
| 6f Search | Grows out of the map's search bar, which stays in place; Back folds it into the bar again. Google suggestions while the host types, from 3 characters and after a short pause, plus Use current location. "powered by Google" sits under the results. Picking one moves the pin ([`GET /places/autocomplete`](../backend/api/reference-data.md#get-placesautocomplete), [`GET /places/{place_id}`](../backend/api/reference-data.md#get-placesplace_id)). |
| 6g Change area | The 6 areas nearest the pin, the one it lies in first and preselected. A pin outside every area starts with the nearest one. |
| 6h Venue details | Venue name (pre-filled from the place and editable; typed by the host for a dropped pin), address (editable), area, optional note. Name and address are required. Save returns to Create; going back to move the pin keeps the typed name and note. |

Maps show the Google logo. The area can only be changed to one of the 6 nearest the pin, never searched country-wide, so a venue can't be saved in an area far from its pin ([sessions.md § POST /sessions](../backend/api/sessions.md#validation-for-status-open-uc-04-alternate-flow-2a)). On a published session, a new location is an important change ([sessions.md § PATCH /sessions/{id}](../backend/api/sessions.md#published-sessions)).

## Social

- Two tabs: Messages and Friends (with the number of pending friend requests). The search hint and the top-right button follow the tab: Search chats and New message, or Search by name or username and Add friends.
- **Messages:** a Message requests row on top while requests wait, with how many, then direct messages, group chats and session chats. Every chat has the same row: its name, the time and text of the last message, and the number of unread ones. A session chat's row is a ticket with the session's cover photo and date, as in Notifications. Archived session chats, and chats the user archived, sit in an Archived section at the bottom, with that same row.
- **Pin and archive:** a long press on a chat in Messages lifts its row, blurs the rest, and opens a menu under it, the view of a held message. It offers Pin chat (or Unpin chat) and Archive chat; in the Archived section, a chat the user archived offers Unarchive chat, and an archived session chat offers nothing. Up to 3 chats can be pinned on top of Messages, the latest pin first, each with a pin by its time; a fourth is refused with "You can pin up to 3 chats.". Archiving moves a chat into the Archived section for the user only: it stays there when new messages arrive, leaves the unread badge, and sends no notifications unless the user is mentioned. Pinning an archived chat brings it back; archiving a pinned chat unpins it. A pinned session chat that gets cancelled or rescheduled frees its pin.
- **New message:** search your friends by name or username (each row shows both), or New group chat with several friends at once, up to 49: a group has at most 50 members, so Add members stops at its free places with "A group chat can have up to 50 members.". Group chats don't belong to a session, and members can add their friends or leave.
- **Message requests** (opened from that row): messages from people who aren't friends, each with Accept, Delete and Block. The user can open the sender's profile before answering. The sender doesn't see that the message was read until the user accepts, by the button or with a reply.
- **Friends:** friend requests (Decline, Accept), sent requests, then all friends with their next session ("Futsal 5v5 · Sun 16 Nov") and a chat button. From two characters, the search also lists People: everyone else who matches by username or name (GET /users). Sent requests and People have the [friend button](#profile-and-friends), as on Add friends. The friend count on Profile opens the same list as a page of its own, so Back returns to Profile.
- A media message without a caption is previewed as "Photo", "Video", "N photos", "N videos" or, for a mix, "N items", and a location without one as "📍" with its name, or "📍 Location".
- A system message has one sentence per event, the same in the chat and as the preview in Messages: "Bima joined the session", or "You joined the session" for the user's own. The preview takes the first names from `last_message.sender_name` and `subject_name` ("Bima added Sari to the group"); "Someone" stands in when the profile is gone.

Data: [chats.md](../backend/api/chats.md).

## Sessions tab

- One list in one column, grouped by date, earliest first: Today, then the upcoming dates. A session that started yesterday and still runs is under Today. Past dates are hidden when the app opens. Past in the top bar shows them above Today, with a divider line in between, and tapping it again hides them.
- Only dates with sessions have a header. With no sessions today, there is no Today header and the list starts at the next upcoming date. With only past sessions, the tab shows "No upcoming sessions" until Past shows them.
- A row shows the status (start time, Ongoing or Ended), category · venue · kecamatan (the activity for Others), spots taken including reserved spots, and the fee. HOST beside the name marks the user's own sessions, REQUESTED those whose host hasn't answered their request yet, here and on Home. Rows show no distance.
- A past session that didn't take place keeps its start time, and the row gives the reason: "Moved to a new session", "Cancelled, too few people joined", "Cancelled, removed by Tikum".

Data and loading: [`GET /me/sessions`](../backend/api/me.md#get-mesessions).

## Session page

Every session page has the same parts in the same order: a notice, the ticket, the fee, who's going, about, and the buttons. The notice appears only when the session was cancelled or moved, or when the user can't join. The buttons are only what the user can do now. Once the user is in, the main one is always Chat.

| Element | Rule |
| --- | --- |
| Notice | At most one, above the ticket. "This session was cancelled" with the reason, or ["Moved to a new session"](#moved-to-a-new-session). Otherwise why the user can't join, from [`join_error`](../backend/api/objects.md#session): "This session is full", "The confirmation deadline has passed", "Only the host's friends can join this session" or "The host declined your request to join", the sentences a refused join gives. When the user's invitation expired, the title is "Your invitation expired" and the reason is below it. |
| Status tag | Where the session stands, in colour. Green: Open, Request to join or Friends only, while a spot is left before the deadline and the user is in or may take it (grey when they may not, e.g. Friends only for a non-friend). Violet: Ongoing. Red: Cancelled, and Expired for an invitation the user can no longer use. Confirmed, Ended and Moved have no colour. An upcoming session that is full or past its deadline has no tag. Before it, Host, Joined, Invited or Requested says where the user stands, on a cancelled or moved session too. Requested stands alone: it already says that the session takes requests. |
| Line under the date | Always "Deadline: Sat 15 Nov, 18:00". |
| Location | Venue, then the address up to its kecamatan, kecamatan, city · distance, and the host's location note. Tapping it opens Google Maps: at the place for a searched venue (`place_id`), at the coordinates for a dropped pin ([Maps URLs](https://developers.google.com/maps/documentation/urls/get-started)). |
| Spots | Taken of maximum, reserved spots included: "4/6 spots taken · incl. 1 reserved", then "min 4" on its own row. |
| Host | "Hosted by Raka" with the host's attendance and hosting record. Tapping it opens their profile. |
| Who's going | Avatars and a caption that names two people at most: the user, then their friends, then the host ("You, Raka and 6 others"). Tapping opens the list for anyone who can see the session: the joined people, host first with a Host tag, each with their attendance record, a Message button and their profile on tap, then the reserved spots. The host also answers requests and invites friends there ([below](#whos-going)). |
| Fee | One price with nothing below it: Free, the price per person, or for Split total what each person pays with the current participant count (`fee_per_person`). The Split total range is on the session card and the Sessions row. |
| About | The host's description. Report host is below it. |
| Join | Join and Request to join open a confirmation popup over the session page first, for free and paid sessions alike: "Join `<name>`?" (or "Request to join `<name>`?"), Cancel and a confirm button. The page behind it already shows the details, so the popup repeats none of them. The one exception is a Split total session above its minimum, where joining lowers the share: "Your share drops to Rp83.4k." After the host rejects a request, only an invitation from the host lets the user join. |
| Buttons | Join or Request to join; Cancel request while a request waits; Decline and Accept & join for an invitation. Once joined, Chat is the main button in every state, read-only on a cancelled or moved session. Leave is to its left until the start (5:8). There are no buttons when the user can't join. |
| Leave | Until the start, after the deadline too. Leave asks for a reason, which is required (up to 300 characters) and goes to the host; any reason works, "misclick" included. After the deadline the dialog warns that leaving counts as an absence on the attendance record. Cancel request needs none. |
| Link to the earlier session | "Moved from an earlier session ›", above the ticket of a session that replaced another one ([below](#moved-to-a-new-session)). |
| Invitation | An Invited tag, with Decline and Accept & join until the confirmation deadline. An expired invitation changes nothing while the session can still be joined. Otherwise the user gets the Expired tag and the notice above. |
| Host actions | On [the host's page](#the-hosts-page). Cancel session needs a reason (up to 300 characters), which everyone who joined sees, and closes the chat. |
| Options | A menu that grows out of ⋯ (as in a chat and in the photo viewer): Add to calendar (hosted or joined, until the session ends), Share link and Copy link (neither on Friends only sessions), Cancel session (host, until the start), Report session (not for the host; can also hide the session). |

Add to calendar and the invite link run on the device ([architecture.md § Calendar and share](architecture.md#calendar-and-share)).

**Reschedule sheet.** Only the new start and end time, the confirmation deadline and auto-cancel, with "This creates a new session and invites everyone who joined". Everything else is copied, and any other change goes through Edit session ([sessions.md § POST /sessions/{id}/reschedule](../backend/api/sessions.md#post-sessionsidreschedule)).

**Edit session.** The form of [Create session](#create-session), without the cover photo. Save changes sends every edit to `PATCH /sessions/{id}`, which saves them in place or answers `409 IMPORTANT_CHANGE`; the app keeps no list of its own. On that answer it asks once: "Move Futsal Night to a new session?", with [what changed](#moved-to-a-new-session) and the same three lines every time (this session shows as moved and its chat closes, everyone who joined gets an invite, new people can join). The form itself doesn't say which edits those are. On confirm, the new session is created from the edited details and the old participants are invited ([sessions.md § PATCH /sessions/{id}](../backend/api/sessions.md#published-sessions)). Closing Edit session with unsaved changes asks "Discard changes to Futsal Night?" with Keep editing and Discard.

### The host's page

The host's page has the same parts in the same order in every state: a notice (only in the three cases below), the ticket, the fee, the cards, About and the bar.

| Part | Rule |
| --- | --- |
| Notice | "This session was cancelled" with the reason, "Moved to a new session" with what changed and View new session, or "Not enough participants yet" with Cancel session and Reschedule. The last one shows on a session under its minimum from the confirmation deadline until the start, when Tikum cancels it. |
| Tags | HOST, then the status in its [colour](#session-page): CANCELLED, MOVED, ENDED, ONGOING or CONFIRMED. A session without one of these shows who can join: OPEN, REQUEST TO JOIN or FRIENDS ONLY. Once it is full or past its deadline nobody can, and HOST stands alone. |
| Line under the date | Always "Deadline: Sat 22 Nov, 09:00". |
| Who's going card | Always, with the number of people who joined. Until the deadline it also counts the requests waiting. Opens [Who's going](#whos-going). |
| Mark attendance card | Under Who's going while [attendance](#whos-going) is open, with the time it closes: "Until Mon 24 Nov, 12:00". |
| About | The description, as everyone sees it. |
| Bar | Chat is always the main button. To its left: Edit before the start, Host again after the end, nothing while the session is under way, cancelled or moved. |

After publishing, the toast "Session created" has Invite, which opens Invite friends. A session its reserved spots already fill has no Invite.

Cancel session asks for the reason under "We'll let everyone know and close the chat": the API tells the people who joined, asked to join or were invited.

### Moved to a new session

A reschedule and an important edit both replace the session with a new one and leave the old one with status `rescheduled`. The app says "Moved to a new session" for both, whatever the host changed: "rescheduled" would be false when only the venue or the fee changed.

| Place | Text |
| --- | --- |
| Sessions tab row | Moved to a new session |
| Old session: banner | Moved to a new session, with what changed and View new session |
| Old session: status tag | Moved |
| Archived chat: last line, and its row in Social | Lina moved this to a new session, or You moved this to a new session for the host |

What changed is one sentence that names the changed fields, without their values: "The venue changed", "The minimum and privacy changed" (`replacement_changes` on [Session](../backend/api/objects.md#session)). The new session shows the values. Participants still get Chat (read-only) on the old session, as on a cancelled one.

The new session is a normal session page. Everyone who opens it, the host included, also gets the link "Moved from an earlier session ›" above the ticket. The people it was moved for see the usual [invitation](#session-page).

## Who's going

Who's going, Attendance and Invite friends name the session and its start under the title: "Coffee Cupping · Sat 22 Nov, 10:00". People can join until the confirmation deadline, unless the session was cancelled or moved. The host has Requests and Invite friends exactly as long; after that, both are gone and the list of who joined stays. While the session is full, Approve is off, Invite friends is gone, and a notice says "Raise the maximum in Edit session to add more people".

- **Requests** (Request sessions): "Approve before Sat 22 Nov, 09:00", then Approve and Decline for each, with the requester's attendance record. Requests still pending at the deadline expire.
- **Invite friends**, with the invite link. The link follows the privacy: on Open sessions it joins, on Request sessions it sends a request ("People who open it still need your approval"), and Friends only sessions have no link.
- **Reserved spots** are listed after the people who joined ("1 reserved spot") and changed in Edit session.
- **Mark attendance** on a confirmed or finished session, from the start until 48 hours after the end: the people who joined A–Z with Check all, all checked as came by default, so the host unchecks the no-shows. The page says until when they can be changed. Each row shows the person's attendance record as it is now. The reminder at the end opens the page while that window lasts, and the session page once it has closed or the session was cancelled ([jobs.md § session-reminder](../backend/jobs.md#session-reminder)).

Data: [participation.md](../backend/api/participation.md).

## Chat

- One chat per session. A cancelled or rescheduled session's chat is archived: read-only, with its photos and videos still openable.
- **One layout for every chat and state:** the header, the pinned message, the messages, the message field. When the user can't write, one bar takes the field's place, says why, and leads on with a tap: "Chat archived. Tap to view session." or "You blocked Bima. Tap to unblock." The session page says why the session ended and links to the new one. A chat without messages says "No messages yet".
- **Layout** (WhatsApp-style): my bubbles are Accent, others' Surface muted, on a faint wallpaper of the app's icons. Messages from one person under 3 minutes apart form a run: tight spacing, a tail on the first bubble only, and in group and session chats one avatar and the sender's name (in their colour) on that first bubble; a direct chat shows no avatars. The time and status sit inside the bubble, bottom right. A message of 1–3 emoji alone shows large without a bubble. Each day has a chip, and while scrolling the current day floats at the top and fades out after 1.2 s. A chat with unread messages opens at an "N unread messages" divider. Older messages load as the list scrolls up, with Try again at the top when a page fails. What was typed or picked but not sent is there again when the chat is reopened. A round button at the bottom right jumps to the newest message once the list is half a screen up, with a count of messages that arrived meanwhile. An unsent message stays in place as "Message unsent".
- **Photos and videos** (direct, group and session chats): the attach button inside the message field opens a sheet with Take photo or video (then Take photo or Record video), Choose photos or videos (the system photo picker, so Tikum never reads the whole gallery) and Location. Picked items appear in a tray above the field, where each can be removed or more added, and the field becomes an optional caption. Up to 10 items per message, photos and videos mixed. Videos are MP4 of up to 1 minute: a longer one is refused, and the rest are compressed in the tray, which shows a spinner meanwhile. A video still over 50 MB is refused. In the chat, the media sits in the bubble with the caption below it; videos show their poster frame, a play button and their length. Tapping opens a full-screen viewer, which plays videos, with one button to save or share, and ⋯ with Report on other people's media.
- **Location:** Location in the attach sheet opens a map with a pin in the centre, starting at the current location. The user moves the map under the pin, or taps Use current location; the address under the map fills in once the map stops ("Couldn't find the address" when there is none, and the point can still be sent). Send location waits while the map moves and the address loads. There is no place search. An optional name (up to 100 characters) and caption, then Send location; an address over 200 characters is cut to 200. It's a single point, not live. The bubble shows a small map with the name and the address, and tapping it opens Google Maps. A location can be forwarded like a text message.
- **Sending:** the button right of the field is the camera while the field is empty and Send once there is text or an attachment. A message shows at once with a clock and the field clears, so the next one can be written right away; sending jumps to the newest message. Messages go out in the order written. One that fails shows an alert icon and an alert button beside the bubble: tap it to Send again, or long-press the bubble for Delete message.
- **Links:** web addresses in a message (`http://`, `https://`, `www.`) are underlined. Tapping one opens it outside Tikum, usually in the browser. A Tikum invite link opens the session page in the app instead, and a profile link opens the profile. Inside an invite link's bubble there is also a ticket stub of the session (date block, title, time and place, spots), which opens the session too. A shimmering stub of the same size shows while it loads. When the session can't be loaded, there is no card and only the link remains. A long press on a link opens the message options, as on the rest of the bubble.
- **Replies:** swipe a message to the right (or Reply in its options) to quote it: the quoted name and text show above the field, with an X to drop it. The reply carries the quote at the top of its bubble, and tapping the quote scrolls to the quoted message, whose bubble pulses. A quote whose message was unsent later says "Message unsent".
- **Reactions:** the long-press view shows 👍 ❤️ 😂 😮 😢 🙏 above the message. Each person has one reaction per message: another emoji replaces it, the same one removes it. The picked emoji flies onto the bubble. Reactions sit on the bubble's bottom edge as one chip with the total; tapping it lists who reacted, and my own row removes mine.
- **Edit:** for 15 minutes after sending, Edit in a text message's options puts its text in the field, focused, under an "Edit message" bar with the original text and an X. Send becomes a check that saves it; the same text only leaves edit mode, and an empty field can't be saved unless the message has photos or videos. What was typed in the field before waits, and comes back when edit mode ends: on save, on closing the bar, on starting a reply, or when the message is unsent elsewhere. An edited message shows "Edited" before its time. After 15 minutes the save is refused with "You can only edit a message for 15 minutes." and the text stays in the field.
- **Forward:** Forward in a text message's options (not for photos, videos or system lines) opens "Forward to": the chats the user can write in (not archived session chats, message requests to the user, or direct chats with someone the user blocked), with a search by name. Up to 5 can be ticked, and the bar at the bottom names them next to Send. Each picked chat gets the text as a new message labelled "Forwarded" at the top of its bubble. With one chat, that chat opens; with several, a toast says "Forwarded to 3 chats". A send that fails shows as not sent in its own chat.
- **Pinned message:** one message per chat can be pinned, from Pin in a text message's options (Unpin on the pinned one). In a session chat only the host pins and unpins: Pin, Unpin and the bar's X show only when the chat's `is_host` is true ([objects.md § ChatRoom](../backend/api/objects.md#chatroom)). In a direct chat with someone the user blocked, the pinned message can still be unpinned but nothing can be pinned. Pinning over another pin asks "Replace the pinned message?" first. The pinned message sits in a bar under the header with the sender's first name and one line of the text ("Photo" for a photo without a caption); tapping it scrolls to the message, and the bar's X unpins it. In group and session chats pinning adds the line "Bima pinned a message", or "You pinned a message" for the one who did.
- **Mentions** (group and session chats): typing "@" offers the chat's other members, matched by the start of the first name, full name or username, up to about four rows that scroll. Picking one writes "@Bima " in the field, or the full name ("@Bima Sakti ") when another member has the same first name, so each name stands for one member. The message mentions the members whose "@Name" is still in the text when it's sent, up to 20. In the bubble, "@Bima" is highlighted and opens Bima's profile, also after Bima changes their name; the text keeps the name as written. The message carries where each mention stands (`mention_ranges`, `lib/core/mentions.dart`): the longest matching name wins, so "@Bima Sakti" goes to Bima Sakti. A mention notifies the member even in a muted or archived chat ([notifications.md § Chat messages](../backend/notifications.md#chat-messages)). Edits don't change who is mentioned, only where.
- **Read receipts:** inside my bubbles, ✓ when sent and a gold ✓✓ once it's read: by the other person in a direct chat, by everyone else in group and session chats. Message info (in my messages' options) opens a page with the message, "Read by" and "Not read yet", each only when there is someone in it, and when it was sent. Reactions and reads update live in an open chat.
- **Search** (Chat options → Search): the chat's header opens into a search field, the results drop under it, and the chat stays in view behind; Back or a tap on the chat closes it. It searches the chat's text messages from two characters (the field stops at 100), a moment after typing stops, newest first, without unsent or deleted ones, with the match in bold. More results load as the list scrolls; when a later page fails, the end of the list says so with Try again. Tapping one returns to the chat at that message, whose bubble pulses. No match says "No messages found".
- **Media** (Chat options → Media): a grid of the chat's photos and videos, three to a row, newest first, archived chats included; videos show their length. More load as it scrolls, with Try again at the end when a later page fails. Tapping one opens the full-screen viewer at it. Without any, "No photos or videos yet".
- **Message options:** a long press dims and blurs the chat and lifts the message, with the emoji bar above it and a menu below: Reply, Copy text, Edit (mine, for 15 minutes), Forward, Pin or Unpin, Message info (mine), then Unsend for everyone (mine), Delete for me, and Report message on other people's messages. A message its sender unsent reads "Message unsent", and one Tikum removed after a report "Message removed by Tikum", in the chat, in quotes and in the chat list. Either offers only Delete for me. Back or a tap outside closes it. Delete for me hides the message from me only, with Undo on its toast, like unsend. With TalkBack each message is one item, with Reply, React, Edit, Forward, Pin or Unpin, Message info and Delete for me as actions, under the same conditions as the menu; its label says "Forwarded" and "edited" when they apply.
- **People:** tapping someone's avatar opens their profile. The header (avatar and title) opens the other person's profile in a direct chat, the session page in a session chat, and the member list in a group chat, where a tap opens a profile. Session chats list their members under Chat options → View members.
- **Second line of the header:** while someone types, "Bima is typing…" in the accent colour; when several do, the first of them in member order. Otherwise a group or session chat says how many people are in it ("5 people"), a session chat after the session's date and time. A direct chat says "Message request" until it's accepted, then "online" (accent) or "last seen Fri 14 Nov, 08:15", and "@bima" when the other person's last seen is hidden ([me.md § Last seen](../backend/api/me.md#last-seen)). A deleted account has no second line. It refreshes a minute after the chat last updated, and not while the app is in the background.
- **Blocked:** in a direct chat with someone I blocked, a bar "You blocked Bima. Tap to unblock." takes the composer's place; tapping it asks "Unblock Bima?". If a send, an edit, a reaction or a pin is refused because of a block made on another device, a toast says "You can't message this person", the bar appears, and a message stays as not sent, ready for Send again. Group and session chats aren't affected by blocks.
- **Chat options:** Search, Media and Mute chat in every chat. Direct messages also have View profile, Report and, unless the user already blocked them, Block; group and session chats have View members, groups Add members and Leave group, and session chats View session.
- **Leave group:** asks "Leave Sunmori Crew?", then returns to Messages without the chat. The others see "Bima left the group".

Data: [chats.md](../backend/api/chats.md).

## Profile and friends

- **Own profile** with Edit profile: name, username, photo (the same sheet as a [cover photo](#create-session): Take photo, Choose a photo, Remove photo), interests. The share icon beside it shares my profile link. The friend count opens the Friends page; the attended and hosted counts open my sessions page.
- **Other user's profile:** the same parts in the same order for everyone: photo, name and username, "Friends with Dimas, Tika and 3 others" when we have mutual friends, three counts, Message and the friend button, interests, and the sessions they host soon. The ⋯ menu has Share profile, Report and Block (Unblock is the friend button). Only the friend button changes with how the two are related. While the user blocks them, Message is off, because the API refuses it.
- **Mutual friends** are named two at most, with up to 3 avatars, whatever their "Who can see my friends" ([social.md § GET /users/{id}](../backend/api/social.md#get-usersid)).
- **Counts:** attended ("12 of 13") and hosted open their sessions page, friends opens their friends list, always. The page says when it has nothing to show or when the friends list is private.
- **Someone's sessions** (`/user/:id/sessions?tab=attended|hosted`): "Sessions" with the person's name under it, "24 attended" / "3 hosted" tabs, the tapped count picks the tab; past sessions as ticket rows under month headers, newest first ([social.md § GET /users/{id}/sessions](../backend/api/social.md#get-usersidsessions)). The list can leave out sessions the count includes, such as Friends only ones, so an empty one says "No sessions to show".
- **Someone's friends** (`/user/:id/friends`): "Friends" with the person's name under it, search, then one list: me first, then my friends, then the others, each by name, with the username and the number of mutual friends. A row opens that profile. When their "Who can see my friends" leaves the user out, the page says "This friends list is private" ([social.md § GET /users/{id}/friends](../backend/api/social.md#get-usersidfriends)).
- **Friend button:** one button (`FriendButton`) on profiles, in people search and suggestions, and under Sent requests, with one label and one action for each way the two are related:

  | Label | When | Tap |
  | --- | --- | --- |
  | Add friend | No friendship or request | Sends a request |
  | Requested | The user sent one | Asks "Cancel your friend request to Raka?" |
  | Accept | The other person sent one | Accepts it |
  | Friends | Friends | Asks "Unfriend Raka?" |
  | Unblock | The user blocked them (their profile only) | Unblocks |

  Cancelling and unfriending act as soon as they're confirmed, without Undo. Unfriending, declining and cancelling aren't announced to the other person.
- **Friends page** (from the friend count on Profile): search, then the same list as [Social → Friends](#social), People search included, with + for Add friends. Back returns to Profile.
- **Add friends** (from Social → Friends, the Friends page, or Find friends on Home): search by name or username, and People from your sessions ("2 sessions together", with the latest of them, "Coffee Cupping", on the line below), each with the friend button.
- **Report** opens the same sheet from a profile, a direct chat, a message and a session page: "Report" with what is reported (Raka, message or session), "They won't know it was you", the reasons for that target ([social.md § POST /reports](../backend/api/social.md#post-reports)), optional details, and one switch: Also block (not for someone already blocked), or Hide this session for a session.

Data: [social.md](../backend/api/social.md).

## Settings

A row with choices (Text size, Theme, Accent colour, Who can message me, Who can see my friends, Who can see my last seen) opens a sheet of options. Text size shows an "Aa" in each size at the right, on top of the phone's own font size. Theme shows a small preview of each theme beside its name, and Accent colour a dot of each colour in the current theme's tone. Tapping one closes the sheet and saves it: the row shows the new value at once and lights up, and goes back, with a toast, if the API refuses it. A swipe down or a tap outside keeps the current one. Changing between dark and light spreads the new look in a circle from the tapped option.

| Section | Contents |
| --- | --- |
| Account | Email, Change password |
| Home area | A kecamatan (e.g. Pondok Aren, South Tangerang). When location is off, its centre is the origin for distance and for popular sessions nearby. Picked on a map (`/settings/home-area`): the user moves the map under the pin, searches a place or uses the current location, and the kecamatan of the nearest area (`GET /areas/nearby`) is saved. The point itself isn't saved. |
| Push notifications | One row that says how many are on ("All on", "4 of 5 on", "Off") and opens their own page with a toggle each: Session updates, Reminders, Messages, Invitations & friend requests, Recommendations ([me.md § Notification settings](../backend/api/me.md#notification-settings)) |
| Display | Text size, Theme, Accent colour (Violet, Blue, Teal, Orange, Pink). Stored on the device, not in the profile, so each phone keeps its own. Defaults: Default size, Dark, Violet. Onboarding's Display step sets them too. Each accent preset has a deep tone (the light-mode accent) and a light tone (the dark-mode accent and the black media viewer); avatars, the map pin and the ongoing photo tint keep the fixed violet. |
| Privacy & safety | Who can message me; Who can see my friends (Everyone, Friends by default, Only me: who may open my friends list; everyone still sees the count and our mutual friends); Who can see my last seen (Everyone by default, Friends, Nobody; choosing Nobody also hides other people's last seen from you); Blocked people (Unblock) |
| About | Help & feedback, Terms & privacy policy |
| | Log out |
| Danger zone | The last box opens the Delete account dialog. It warns that deletion removes your profile and friends for good. See [me.md § DELETE /me](../backend/api/me.md#delete-me). |

## Sign-in and onboarding

- **Sign in (1a)** asks for the email first. The Tikum logo sits in the middle; at the bottom are Sign in with Google (white, with Google's G), an "or" divider, the email field and Continue. Continue asks [`POST /accounts/lookup`](../backend/api/me.md#post-accountslookup) what the address signs in with and opens the next page on the same `/login` route, so Back returns to the email:
  - `password` → **Enter your password**, with Log in and Forgot password?.
  - `none` → **Create a password**: Password and Confirm password with the sign-up rule (8+ characters with a letter and a number). Continue creates the account in Supabase Auth.
  - `google` → "This account signs in with Google." under the email field.
- **Check your email (1b)** follows Create a password when the project confirms emails (hosted): a 6-digit code field, Verify, and Resend code, which counts down from 60 s after each send. Back goes to the email, and Continue with the same address returns to the code. The code signs in. Locally, where confirmation is off, Create a password signs in at once ([architecture.md § Authentication](architecture.md#authentication)).
- **Forgot password?** on Enter your password opens Reset password (1d) with the email filled in: an email field and Send reset link, with the line "Open the link on this phone." Sending goes back with the toast "Reset link sent. Check your email." (1e).
- **Set new password** opens when the email's link opens the app, or when the app starts after it closed before a sign-up's password was saved: New password and Confirm new password, with the sign-up rule. Update password signs in and goes to Home. An expired or used link opens 1d instead, with "That link expired or was already used", to send a new one ([architecture.md § Authentication](architecture.md#authentication)).
- **Onboarding (1c)** follows sign-up, email or Google, one step per page with dots at the top. It opens whenever the signed-in account has no profile yet, so leaving halfway resumes it on the next launch. Everything can be changed later in Settings.
  1. **Name and username** ("What should we call you?"): Name, filled in from the Google profile on a Google sign-up, and Username, made from the name (its letters and digits in lowercase) until the user edits it. No Skip. Continue checks both rules, then creates the profile with `POST /me`. A taken username comes back with a free one filled in and the line "@name is taken so here is a free one." ([me.md § POST /me](../backend/api/me.md#post-me)). There is no Back to this step once the profile exists.
  2. **Choose interests** ("What are you into?"), with Skip. Continue saves them with `PATCH /me` when they changed.
  3. **Location** ("Where are you?"), without Skip: Allow location access asks for the location permission and reads the position. Granted, it goes on. Denied, or with location off, the kecamatan search appears ([`GET /areas/districts`](../backend/api/reference-data.md#get-areasdistricts)); Pick my area instead opens it without asking, and Use my location instead goes back. When the list doesn't load, Try again loads it again. The picked one shows with Change, and Continue saves it as the Home area (`PATCH /me`).
  4. **Notifications** ("Session updates and messages"): Turn on notifications asks for the notification permission. Granted, it goes on. Denied, it shows "You won't hear when a session changes" and Continue. Skip doesn't ask. The step is left out when Android already allows notifications (below Android 13, where install grants them). The per-type toggles stay in Settings.
  5. **Display** ("Display settings"): Theme (Dark, Light, Same as device), Text size (Small to Extra large) and Accent colour (one swatch per preset), applied as they're tapped. Get started (or Skip) goes to Home.

  Home's Choose interests opens step 2 alone, where Continue saves and goes back.
- **Suspended:** any API answer of `403 ACCOUNT_SUSPENDED`, `GET /me` at launch included, replaces the app with "Your account is suspended" and "You can use Tikum again on Fri 18 Dec 2026" (`suspended_until` as a date). There is no bottom bar, Back and links lead nowhere else, and the only button is Log out, which goes to Log in ([architecture.md § API client](architecture.md#api-client)).
- **Invite link while logged out:** sign in or sign up first (there is no guest view), then the session page. After a sign-up, onboarding comes first. Without Tikum installed, the link opens the Play Store, and the person taps the link again after installing ([architecture.md § Invite links and deep links](architecture.md#invite-links-and-deep-links)).

## Cards and rows

| Where | Location | Example |
| --- | --- | --- |
| Session card | Venue, then kecamatan and distance | Kedai Seduh Kemang<br>Mampang Prapatan, 9.3 km |
| Sessions tab row, Hosting lists on profiles | Category · venue · kecamatan, one line | Sports · GOR Bintaro · Pondok Aren |
| Session page | Venue, then kecamatan, city · distance | Seduh Lab<br>Kebayoran Lama, South Jakarta · 7.5 km |

- A session card also shows the cover photo (or the category's default image), the start and the fee ([Dates and fees](#dates-and-fees)), the category, and the slots with reserved spots ("7/20 · 2 reserved", reserved holes grey in the slot meter).
- An Others session shows its activity in place of the category ("Volunteering · Tebet Eco Park · Tebet"). It stays in Others for filters, the Others category page and its colour.
- The card gives the kecamatan and the distance their own line, so a long venue name doesn't cut them off.
- Places are shown by kecamatan: many kelurahan names are unknown even to locals, and a city is too wide. Where the kecamatan isn't what locals call the place, the venue name and the distance make up for it.
- Distance is a straight line from the current location, or from the centre of the Home area when location is off. Ended, cancelled and rescheduled sessions show none (`distance_km` on [Session](../backend/api/objects.md#session)).

## Dates and fees

Every screen writes them the same way (`core/format.dart`), and the API's texts follow ([notifications.md § Content templates](../backend/notifications.md#content-templates)).

| What | Written as |
| --- | --- |
| A date with a time | "Sat 15 Nov, 19:00", also in the last seen, the photo viewer, reminders and the invite page |
| A time next to its day (a day header or a date block) | "19:00"; a row in the Sessions tab adds "to 21:00", or "07:00–08:00" once ended |
| A session row without a day header (Home, profiles) | "19:00", with "Sat 15 Nov" under it |
| How long ago, in a list (chats, notifications, sent requests, search in a chat) | "now", "5m", "1h", "1d", then "8 Nov" from a week ago |
| A day header, in the Sessions tab and in a chat | "Today", "Tomorrow", "Yesterday", then "Sun 16 Nov". Besides the choices in the Date filter, no other text does |
| The fee in a list | "Free", "Rp40k", or the range of a Split total, "Rp50k–100k" |
| The fee on the session page, in the fee filter and under Total cost | The same with "/ person". For a Split total, the session page shows what each person pays now |

Amounts are rounded up to one decimal in thousands and two in millions ("Rp62.5k", "Rp1.25jt"), so a share never shows less than it is.

## Wide screens

On a tablet, an unfolded foldable or a phone in landscape, lists of sessions become a grid. The number of columns follows the width and the text size, and changes when the device is folded, unfolded or rotated; a phone held upright always has one.

| List | Column at least | 720 dp tablet |
| --- | --- | --- |
| Session cards: a category, search results | 272 dp | 2 columns |
| Category tiles in Discover; ticket rows on Home (Your tickets, Popular sessions) | 300 dp | 2 columns; a ticket row alone keeps the full width |

The Sessions tab and the session lists on profiles stay in one column, because they read by date. The carousels on Home already use the width: a session card takes about 62% of the page, from 208 to 260 dp, and two category stubs are as wide as one card, so every carousel cuts off at the same place (`TikumCarousel`).

## Loading

Every list and page shows a skeleton on its first load, not a spinner: grey shapes in the place of what's coming. `TikumHandoff` turns them into the content, the first five rows 40 ms apart. Cards cover their skeleton, so the page never flashes empty in between. Lists of people, chats, requests, notifications and tickets use `TikumRowsSkeleton`; the profiles, the session page and Settings have their own. A spinner stays for a later page of a list, a chat, the photo viewer, and the forms that load first (Create from a draft, Edit session, Edit profile).

Home, Discover, a category, search results and Sessions use `BrowseLoading`. Each has its own, with the margins, gaps and card sizes of the page it stands in for, also at larger text sizes, so nothing moves when the page arrives; on Home, with fewer than two tickets what follows moves up. A change to one of these layouts changes its skeleton too, which `test/loading_layout_test.dart` checks.

## Answers and motion

The app answers a tap at once, before the API does.

- **Buttons that wait for the API** show a spinner in place of their label, then a check, then the next screen. Create session fills up as the cover photo uploads and says how far it is.
- **Buttons that change first:** Add friend (and Accept, Unfriend) on a profile, Pin, Archive and Mute on a chat, the push toggles and the choices in Settings. If the API refuses, they change back and a toast says why.
- **Cards that ask for an answer** (message requests, friend requests): the tapped button works, the card says the answer ("Approved", "Declined"), then it folds away.
- **Copy link and Invite** on Invite friends turn into "Copied" and "Invited" on the button itself.
- **Delete account** has to be held for 1.2 s while its button fills. A tap or an early release does nothing and says "Keep holding". With TalkBack it is a normal button.
- **Menus** (`showTikumMenu`) grow out of what was tapped and are for a few short choices. Long lists and forms are sheets.
- **Tickets** grow into the session page. The surface, colour band, photo, name, category, time, venue and slot holes move together. The price lands in the fee box. Other details fade in after 150 ms. Back reverses the move.
- **Pull to refresh** uncovers a ring behind the list. Release after 110 px to refresh. The list closes when the request finishes. If it fails and the old content stays, a toast says why.
- **Sessions** waits 450 ms before printing a new ticket into the list over 450 ms. A new day heading comes in with it. This happens once.
- **Avatars and photos** grow into the profile or viewer. Drag a photo up or down far enough to close it.
- **After Create**, the new ticket prints out from under the header once, and the price and Who's going slide down with it.
- **Touch areas** are at least 48 px wide and tall around small buttons and chips (`TikumTouchTarget`), without changing their size. The search field's ✕ and the − and + of a number field are 48 px wide and as tall as their field. Held, − and + keep counting.

With the phone's animations off, nothing slides, grows, spreads or visibly fades. What needs its time keeps it: the hold on Delete account, the answer on a card before it folds away, the lit border of a field whose value changed, and the ring around a message jumped to, which stands still instead of pulsing.

## Launch screen

Opening the app from the launcher plays the logo: the dot appears, the three arrows slide in and meet it, and it bounces once (950 ms). It is Android's own splash screen (`values-v31/styles.xml`, `drawable-v31/launch_mark_animated.xml`), so it starts with the tap, before Flutter runs. `MainActivity` keeps it until the animation ends, then fades out the logo and after it the background, which reveals the app. Its colours follow the phone's light or dark mode, not the app's Theme setting, because Android draws it before the app runs. Android 11 and below can't animate it and show the finished logo.

## Empty screens

A screen without content yet shows an illustration above its text: My sessions, Chats, Notifications, Friends, and a Discover search or category without results. They are one set of isometric scenes, each a meeting spot that is ready before anyone has arrived, so they have no people. The SVGs in `app/assets/images/empty/` are drawn in the dark palette, and the app swaps each colour for the same role of the current mode and accent (`lib/core/widgets/illustration.dart`), so a new one may only use those colours. Errors, searches within a list without a match, and windows under 600 dp high (a phone in landscape) keep the icon.

When the screen opens, the spot sets itself up once over 800 ms (`TikumMotion.scene`), from the ground up to the last detail, like the parasol opening over the mugs. The text appears straight away, and with reduced motion so does the finished drawing.
