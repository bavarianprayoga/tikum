# Plan: milestone 3 (host)

Source PRD: docs/prds/tikum-frontend.prd.md (milestone 3, use cases UC-04 to UC-07). Built by Kiro CLI workers (claude-opus-5.5) in two phases (data + widgets, then create flow + host management) with Claude as orchestrator. The screen spec below is condensed from the Figma page Tikum Mockup 8 Golden Rules; the data routes extend docs/plans/tikum-frontend-m2-find-and-join.plan.md.


Notation as in m1/m2 specs. `<Comp[variant]> "texts | in | order"`. Reuse M1/M2 widgets (TikumTextField, TikumSegmentedControl, TikumSessionTicket, TikumFeeSummary, TikumNavCard, TikumUserRow, TikumApproveButtons, TikumNotice, TikumDialog, TikumSheet, TikumActionBar, TikumCallout, TikumToggle, TikumTag...).

## New components
- ToggleRow (fill width): row gap 12: column gap 2 (label PJS Medium 14 Ink; optional description PJS Regular 11 Ink muted) + TikumToggle.
- PlaceRow (fill width x 61, row gap 12 padding 12,0): 36px circle fill Surface muted with pin icon 18 Ink; column gap 2: title PJS Medium 15 Ink; subtitle PJS Regular 13 Ink muted. "Use current location" row uses the locate icon and no subtitle.
- AreaRow (fill width x 61, row gap 12 padding 12,0): column (name PJS Medium 15 Ink; detail PJS Regular 13 Ink muted "Kebayoran Lama · South Jakarta") + check icon 20 Ink when selected. Rows separated by TikumDivider.
- DraftRow (fill width x 64, row gap 12 padding 12,0): 40x40 radius 10 swatch (category colour, or Surface muted when no category) + column (title PJS Medium 15 Ink; meta PJS Regular 13 Ink muted "Sports · Thu 20 Nov, 20:00 · Edited Thu 13 Nov") + trash icon 20 (tap = delete with Undo toast).
- MapView: static dark map illustration (asset app/assets/images/map.png, 412x917) shown with BoxFit.cover. MapPin: Accent teardrop pin 32x43 with a 2px Ink stroke and a 12px Ink dot, plus a small black 50% ellipse shadow under it (draw with CustomPainter). Google attribution text "Google" PJS Bold 12 Ink muted bottom-left.
- MapSearchBar (row gap 10): TikumIconButton (arrow-left) + field pill (radius 22, padding 11,14, fill Surface; Focused: fill Surface muted + 1px Ink stroke) with search icon 20, text PJS Regular 15 (placeholder "Search a place" Ink muted), clear icon 18 when typing.
- VenueSheet (bottom sheet, column gap 14 padding 10,16,28,16, radius 20 top, fill Surface): grabber; place name PJS Bold 18 Ink + address PJS Regular 13 Ink muted (gap 4); 1px Border divider; "Area" PJS Medium 12 Ink muted, row: column (area name PJS Medium 15 Ink; "Kebayoran Lama, South Jakarta" PJS Regular 13 Ink muted) + "Change" PJS Medium 14 Ink (opens the area sheet); Button Primary Large "Use this location".
- AttendanceToggle (146x35, padding 3, radius 10, fill Surface muted, two segments radius 8 padding 7,12, PJS Medium 12): Came selected = Ink fill + On ink text; No-show selected = Alert fill + On color text; unselected = Surface muted + Ink text.

## Screens

### 6j Create entry (tap the Create tab)
Bottom sheet over the current tab (Scrim): grabber; Button Primary Large "New session"; "Drafts" PJS Medium 12 Ink muted; DraftRows separated by dividers ("Untitled session" / "Sat 15 Nov, 19:00 · Edited Fri 14 Nov"; "Futsal Night" / "Sports · Thu 20 Nov, 20:00 · Edited Thu 13 Nov"). Delete -> row removed + Toast "Draft deleted" with Undo. With no drafts the sheet is skipped and the form opens directly.

### 6a/6b/6c/6i/6l Create session form (full screen, pushed)
PageHeader Close "Create session" (6k Host again: subtitle "From Board Game Night, 7 Nov"). Column gap 12 padding 8,16,16,16; ActionBar One "Create session".
- "Fields marked * are required" PJS Regular 12 Ink muted.
- Cover photo (optional): picker field "Add a photo" (sample: pick from the bundled session/category images in a sheet; host again shows a 28px thumbnail + "Change photo").
- Session name * ("e.g. Badminton Doubles"); Category * picker ("Choose a category"; a sheet with the 7 categories). When Category = Others an extra field "Activity" (e.g. "Camping", helper "Shown instead of Others on cards and the session page") -> custom_category.
- Row gap 12: Start time * / End time * pickers ("Sat 15 Nov, 19:00" / "Sat 15 Nov, 21:00"; date + time pickers, Asia/Jakarta).
- Location * picker ("Search a place or drop a pin", filled: venue name + area sub-value) -> location flow.
- Description multi-line ("What will you do and what should people bring?").
- Fee type: label + SegmentedControl 3 "Free | Per person | Split total". Per person -> "Price per person *" ("Rp50k"). Split total -> "Total cost *" ("Rp400k") + Callout "Rp50k–100k per person" / "The final price follows the final participant count." (computed from min/max). Free -> no price field.
- Row: "Min participants" (4) / "Max participants" (8).
- "Reserved spots" (0) helper "People joining outside Tikum count toward min and max."
- Privacy: SegmentedControl "Open | Request | Friend only" + help PJS Regular 11 Ink muted "Open: anyone can join.  Request: you approve each person.  Friend only: only your friends can see and join."
- ToggleRow "Auto-cancel if under minimum" / "Cancel if fewer than 4 have joined at the confirmation deadline" (number = min).
- "Confirmation deadline" picker ("1 hour before start", helper "Default is one hour."; options 1, 2, 3, 6, 12, 24 hours before start; never later than 1 hour before start).
- 6a missing fields: Create with empty required fields shows Error states: name "Give your session a name"; category "Choose a category so people can find it"; location "Add where the session happens". Also validate: end after start; start in the future; min <= max; price > 0 when not Free.
- 6d Close with changes: Dialog "Leave without creating?" / "Save it as a draft to finish later." / buttons "Save as draft" (Primary) and "Delete" (Destructive secondary) / tertiary "Keep editing".
- Create -> POST /sessions -> opens the new session's host view with Toast "Session created. Share the invite link to fill your slots."

### 6e-6h Location flow
- 6e map (full screen): MapView, MapSearchBar on top (back + "Search a place"), MapPin in the centre, IconButton locate at the right above the sheet, VenueSheet for the picked place ("Leo Sport Hall Futsal & Badminton", "Jl. Raya Kby. Lama No.182, RT.4/RW.3, Cipulir, Kec. Kebayoran Lama, Kota Jakarta Selatan", Area "Cipulir" / "Kebayoran Lama, South Jakarta").
- 6f search (tap the search bar): focused bar; results list: PlaceRow "Use current location" (locate icon), divider, "Leo Sport Hall Futsal & Badminton" / "Jl. Raya Kby. Lama No.182, Cipulir, Kota Jakarta Selatan"; "Leo Sport Futsal" / "Pondok Kacang Timur, Kota Tangerang Selatan"; "Leo Sport Center" / "Kelapa Gading, Kota Jakarta Utara"; "Leo Sports Badminton" / "Sudimara Barat, Kota Tangerang"; footer "powered by Google". Sample place search: filter a small list of sample venues (the ones above plus every venue used in sample sessions) by the typed text.
- 6g change area: sheet "Area for this pin" with AreaRows: Cipulir (selected), Grogol Selatan, Kebayoran Lama Utara, Kebayoran Lama Selatan (Kebayoran Lama · South Jakarta), Ulujami, Petukangan Utara (Pesanggrahan · South Jakarta).
- 6h venue details (after "Use this location"): PageHeader Back "Location"; map preview 150 tall radius 12 (map + pin + "Move pin" pill Surface radius 16 PJS Medium 13 + "Google"); fields Venue name, Address (multi), Area (picker with sub-value), "Note (optional)" ("e.g. Court 3, 2nd floor") -> location_note; ActionBar "Use this location" returns to the form.

### 9i Host session view ("Your session")
PageHeader Back "Your session" (options `more` like M2). Column gap 14: [Notice], SessionTicket (tags HOST + privacy; no host info row; caption "4/6 joined · incl. 1 reserved · min 4"), FeeSummary, NavCard (users icon) "Manage participants" / "4 joined · incl. 1 reserved · 2 requests waiting" + Alert count tag 2. ActionBar Two "Edit" (Secondary) + "Chat" (Primary; chat is milestone 4 -> toast).
- 9e under minimum after the deadline: Notice Alert on top "Under minimum: 2 of 4 joined" / "Choose before Sat 15 Nov, 14:00 or it's cancelled." with actions "Cancel session" (secondary) and "Reschedule" (primary); info detail "Deadline was Fri 14 Nov, 14:00".
- 9u ongoing: detail "Ongoing · ends 21:00"; NavCard "Manage participants" / "5 joined"; ActionBar One "Chat".
- 9w ended: detail "Ended at 22:00"; NavCard "Mark attendance" / "7 joined" (opens 11b); ActionBar Two "Chat" + "Host again" (opens the form prefilled, 6k).
- Toasts: "Session created. Share the invite link to fill your slots."; "Attendance saved. You can change it for 48 hours."

### 10a/10e/10b Edit session (PageHeader Close "Edit session", ActionBar "Save changes")
Notice Neutral "Participants are notified of every change" / "Fields marked NEW SESSION create a new session and re-invite everyone."
Section "Saved in place": Session name; Description; "Price per person" helper "Can only decrease"; row Min ("Can only decrease") / Max ("Can only increase (was 6)"); Reserved spots ("Can only increase"); ToggleRow auto-cancel; Confirmation deadline. Divider. Section "Creates a new session": Category, Start time, End time, Location, Fee type, Privacy — each label with a small Accent Tag "NEW SESSION"; fee type help "Switching to Free is saved in place".
Saving with a NEW SESSION field changed -> Dialog (10b) "Create a new session?" / "Participants need to accept the new time." / summary box with bullet lines: "A new session is created for Sun 23 Nov, 10:00", "This session is marked Rescheduled and its chat is archived", "The 2 participants get an invitation and decide again", "The new session is also open to new people" / buttons stacked: Primary "Create new session", Secondary "Go back". Saved-in-place edits: toast "Changes saved. Participants were notified."

### 10c Reschedule sheet (from the under-minimum notice)
Sheet: grabber; SheetTitle "Reschedule Car Meetup" / "This creates a new session and invites existing participants."; row: "New start" picker ("Sat 22 Nov, 14:00") + "End" ("16:00"); "Confirmation deadline"; ToggleRow "Auto-cancel if under minimum" / "Cancel if fewer than 4 have joined at the deadline"; Button Primary Large "Reschedule & invite 1" (number = participants other than the host). Time in the past -> Error "This time has already passed. Pick a time after now." and the button disabled.
### 10d Cancel session dialog
Dialog "Cancel Car Meetup?" / "1 participant will be notified and the chat becomes read-only." / TextField "Reason (shown to participants)" (prefilled "Not enough people could join this week", required) / buttons "Keep" (Secondary) and "Cancel session" (Destructive). Result: status cancelled, toast "Session cancelled".

### 11a/11d/11e Manage participants (PageHeader Back "Participants" subtitle "Board Game Night · Fri 14 Nov, 19:00"; ActionBar One "Invite friends")
- Section "Requests · 2" subtitle "Approve before Sat 22 Nov, 09:00 · 2 spots left": UserRows with Approve buttons ("Andre" / "Attended 12 of 13 · 2 mutual friends"; "Dita" / "New to Tikum · no sessions yet"). Approve -> moves to Joined; Reject -> removed with Undo toast.
- Section "Joined · 4 of 6": host row first with Tag "HOST" ("Alvin Wijaya (you)" / "Attended 24 of 24"); others with a chat icon (toast, milestone 4); reserved spots as rows with avatar "R" "1 reserved spot" / "For someone joining outside Tikum".
- Full (11a full): Notice Alert "Session is full, so you can't approve requests" / "All 8 spots are taken. Raise the maximum in Edit session, or decline the request." and approve buttons disabled (dimmed), subtitle "... No spots left."
### 11b Mark attendance (PageHeader Back "Attendance" subtitle "Board Game Night · ended 21:00"; ActionBar "Save attendance")
Notice Neutral "Mark anyone who didn't come" / "No-shows appear on their profile and you can change them for 48 hours."; UserRows with AttendanceToggle (default Came). Marking No-show changes the subtitle: "Attended 7 of 9 · will become 7 of 10". Save -> PUT /sessions/{id}/attendance -> back to host view with the toast.
### 11c Invite friends (PageHeader Back "Invite friends" subtitle "Board Game Night · 3 spots left")
SearchField "Search friends"; invite-link box (Surface muted, radius 12, padding 14): link icon 18; "Invite link" PJS Medium 14; "tikum.app/s/board-game-night" + newline + "People who open it still need your approval." (open sessions: "Anyone with the link can join.") PJS Regular 12 Ink muted; Button Primary Small "Copy link" (toast "Invite link copied"). SectionTitle "Friends not in this session"; UserRows with a Secondary Small button "Invite" -> becomes "Invited" (disabled) (POST /sessions/{id}/invitations source friend). Subtitles: "Hosting Morning Run 5K · Sun", "Going to Badminton Doubles · Sat", "Going to Coffee Cupping · 22 Nov", "Hosting Karaoke Night · Thu".

## Data for M3 (extend the sample backend; thesis routes)
POST /sessions (create, status open; or status draft for "Save as draft"), PATCH /sessions/{id} (in-place edits; drafts completed -> open), POST /sessions/{id}/reschedule (new session with rescheduled_from_id, old status rescheduled, invitations source reschedule for previous participants), POST /sessions/{id}/cancel {cancel_reason}, PATCH /sessions/{id}/participants/{user_id} {status: joined|rejected}, PUT /sessions/{id}/attendance {attended: {user_id: bool}}, POST /sessions/{id}/invitations {user_id}, GET /sessions?status=draft&host=me for drafts (or GET /me/drafts — pick GET /me/sessions?status=draft).
Sample host data: Coffee Cupping (mine, 22 Nov, request, 4/6 incl 1 reserved, requests from Andre and Dita); Car Meetup (mine, 15 Nov 14:00, deadline Fri 14 Nov 14:00 passed, 2/10 min 4 -> under minimum, participants me + Bima); Board Game Night (mine, ongoing, 5 joined: me, Raka, Lina, Bima, Nadia); Board Game Night past (mine, ended, attendance not yet marked); drafts "Untitled session" (Sat 15 Nov 19:00) and "Futsal Night" (sports, Thu 20 Nov 20:00).
