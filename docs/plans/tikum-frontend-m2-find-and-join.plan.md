# Plan and data contract: milestone 2 (find and join)

Source PRD: docs/prds/tikum-frontend.prd.md (milestone 2). Built by Kiro CLI workers (claude-opus-5.5) with Claude as orchestrator. This file is the contract the frontend expects from the API; the sample backend in app/lib/core/api/sample_backend.dart implements it with fixtures in app/assets/sample/.


Read first: thesis data design `C:\Users\4lvin\Documents\tugas sekolah\kuliah\.Thesis\draft-3.3.4-perancangan-penyimpanan-data.md` (tables, columns, status values, API routes in Tabel 3.37). Names in code and JSON MUST match it.

## Rules
- State management: `flutter_riverpod` (no code generation, no riverpod_generator). Use `Provider`, `FutureProvider(.family)`, `NotifierProvider`/`AsyncNotifierProvider`.
- All data goes through ONE class, `TikumApi` (`lib/core/api/tikum_api.dart`), with the same shape the real HTTP client will have:
  `Future<Object?> get(String path, {Map<String, String>? query})`, `Future<Object?> post(String path, {Object? body})`, `Future<Object?> patch(String path, {Object? body})`, `Future<Object?> delete(String path)`.
  Today its body is a sample backend (`lib/core/api/sample_backend.dart`) that loads JSON fixtures from `app/assets/sample/` once, keeps them in memory, answers the routes below and applies mutations in memory. Later only `TikumApi`'s internals change to HTTP. Paths are exactly the thesis routes (`/home`, `/sessions`, `/sessions/{id}`, `/sessions/{id}/join`, `/sessions/{id}/leave`, `/invitations/{id}`, `/me`, `/me/sessions`, `/categories`).
  Unknown route -> throw `TikumApiException(404, 'Not found: $path')`.
- `final apiProvider = Provider<TikumApi>((ref) => TikumApi());`
- JSON keys are snake_case, equal to thesis column names. Related rows are embedded as objects (`host`, `category`, `area`). Computed fields the API returns are listed below with exact names. Models are plain Dart classes with `factory X.fromJson(Map<String, Object?> json)` and `toJson()`, written by hand, in `lib/core/models/`.
- Sample clock: `lib/core/clock.dart` exposes `DateTime tikumNow()` = 2025-11-14 19:30 in Asia/Jakarta (the Figma calendar: "Today, Fri 14 Nov"). All timestamps in fixtures are ISO 8601 with `+07:00`. All displayed times are Asia/Jakarta (UTC+7) regardless of device time zone: helpers in `lib/core/format.dart` convert with `.toUtc().add(const Duration(hours: 7))`.
- Money is integer rupiah. Format helpers in `lib/core/format.dart`:
  - `formatRupiahShort(int)`: 50000 -> "Rp50k", 62500 -> "Rp62.5k", 1500000 -> "Rp1.5jt" (no decimals when whole), 0 -> "Rp0".
  - `feeLine(Session)`: free -> "Free"; per_person -> "Rp40k / person"; split_total -> "Rp50k–100k / person" = fee_amount / max_participants .. fee_amount / min_participants.
  - `currentSplitShare(Session)` = fee_amount / max(joined_count, min_participants).
  - date helpers: "Sat 15 Nov" (`dayLabel`), "Sat 15 Nov · 19:00" (ticket stub), "15 Nov, 16:00" (card stub), "Sat 15 Nov, 19:00–21:00" (range), "19:00".
- No network, no real auth in M2.

## Models (lib/core/models/) — fields = thesis columns + listed computed fields
- `Category` (categories): id, name, slug, plus `activities` (sample-only display text, e.g. "Badminton, Futsal, Running, Hiking.").
- `Area` (areas): id, name, district, city.
- `ProfileSummary` (embedded person): id, name, username, plus computed `is_friend` (bool), `attended_count`, `joined_count`, `hosted_count` (ints; nullable when not sent).
- `Me` (GET /me): id, username, name, photo_path, home_area (Area), language, text_size, theme, message_permission, interests (List<Category>), unread_notifications (int, computed).
- `Session` (sessions): id, host (ProfileSummary), category (Category), custom_category, area (Area), name, description, cover_photo_path, start_time, end_time, place_name, address, location_note, fee_type, fee_amount, min_participants, max_participants, reserved_slots, privacy, auto_cancel, confirmation_deadline, status, cancel_reason, rescheduled_from_id, created_at.
  Computed fields (always sent): `distance_km` (double?), `joined_count` (int), `my_participation_status` (String?: pending|joined|left|rejected|expired or null), `is_host` (bool), `friends_going` (List<String> first names), `participants_preview` (List<ProfileSummary>, max 6, current user first when joined), `my_invitation` (Invitation?), `rescheduled_to` ({id, start_time}?), `rescheduled_from` ({id, start_time}?), `replace_note` (String?, sample-only: set when the old session was replaced because the host changed an important detail, e.g. "Dimas changed the venue to GOR Cilandak."; null for a plain under-minimum reschedule).
  `cover_photo_path` is an asset path in sample mode (e.g. "assets/images/sessions/futsal-5v5.jpg") or null -> use the category image `assets/images/categories/<slug>.jpg`.
- `Invitation` (invitations): id, session_id, source (reschedule|friend), status (pending|accepted|declined|expired), sent_at, plus `valid_until` (computed = session confirmation_deadline) and `invited_by` (ProfileSummary? for source friend).
- `HomeFeed` (GET /home): `happening_now` (Session?), `sections` (List of {key, title, subtitle?, sessions}). Keys: recommended, popular_near_you, friends, hosts_joined. When me.interests is empty the API sends popular_near_you instead of recommended (subtitle "Sessions near Pondok Aren").
- `SessionSearchResult` (GET /sessions): total (int), sessions (List<Session>).
- `MySessionsEntry` = Session (GET /me/sessions returns sessions I joined or host, including ended/cancelled/rescheduled, sorted by start_time).

## Routes the sample backend answers
- GET `/me`; PATCH `/me` body {interest_slugs: [..]} -> updates interests (onboarding / choose interests).
- GET `/categories`.
- GET `/home`.
- GET `/sessions` query: q, category (slug), date (YYYY-MM-DD), start_time (HH:mm), end_time (HH:mm), max_distance_km, area_id, min_fee, max_fee, has_slots (true|false). Excludes my own hosted sessions, ended, cancelled and rescheduled ones. Text search matches name, category name, custom_category, place_name, area name (case-insensitive).
- GET `/sessions/{id}`.
- POST `/sessions/{id}/join` -> privacy open: my_participation_status joined, joined_count+1; request: pending; friend_only: joined if host is_friend else 403. Fails 409 when full (joined_count + reserved_slots >= max) or after the deadline.
- POST `/sessions/{id}/leave` -> joined -> left (joined_count-1); pending -> null (request cancelled). 409 after the deadline.
- PATCH `/invitations/{id}` body {status: accepted|declined} -> accepted also joins; declined sets status declined (undo = PATCH back to pending).
- GET `/me/sessions`.

## Sample data (fixtures in app/assets/sample/*.json; must match Figma texts exactly)
Me: id "u-alvin", name "Alvin", username "alvin", email "alvin@mail.com", home area Pondok Aren, interests sports + games, unread_notifications 3.
People (ProfileSummary; is_friend in brackets; attended/joined/hosted): Raka Pratama "raka" [friend] 18/18/6; Tika "tika" [friend] 14/15/9; Dimas "dimas" [friend] 31/32/12; Sari "sari" [friend] 16/16/2; Yoga "yoga" 20/21/7; Nadia "nadia" 10/10/3; Kevin "kevin" 22/24/5; Bima "bima" 7/9/8; Lina "lina" 9/9/4; Andre "andre.padel" 12/13/3; plus extra participants for avatars: Dita "dita.w", Hana, Iko.
Areas: Pondok Aren (Pondok Aren, South Tangerang); Kebayoran Baru (South Jakarta); Kebayoran Lama; Mampang Prapatan; Tanah Abang (Central Jakarta); Kelapa Dua (Tangerang Regency); Cisauk (Tangerang Regency); Serpong Utara (South Tangerang); Serpong; Tebet (South Jakarta); Ciputat (South Tangerang).
Sessions (year 2025; time range; venue; area; distance km; fee; joined/max; min; privacy; host; my state; cover):
1 Board Game Night — games — Fri 14 Nov 19:00–21:00 — Kopi Ruang — Pondok Aren 1.8 — free — 5/8 min 4 — open — host ME — status confirmed (ongoing) — board-game-night.jpg
2 Basketball 3x3 — sports — Sat 15 Nov 16:00–18:00 — Lapangan Basket Sektor 9 — Pondok Aren 3.9 — Rp25k pp — 5/6 min 4 — open — Yoga — none — basketball-3x3.jpg
3 Coffee Cupping — food_drinks — Sun 16 Nov 10:00–12:00 — Kedai Seduh Kemang — Mampang Prapatan 9.3 — Rp60k pp — 3/6 — open — Nadia — none — coffee-cupping.jpg
4 Morning Run 5K — sports — Sun 16 Nov 06:00–07:00, deadline 05:00 — Scientia Garden — Kelapa Dua 9.6 — free — 12/30 min 5 — open — Tika — invitation from Tika (source friend, pending); "Dimas (friend) is going"; about "Easy 5K loop around Scientia Garden. All paces welcome, we regroup at every kilometre." — morning-run-5k.jpg
5 Karaoke Night (old) — entertainment — Thu 20 Nov 20:00–23:00 — Inul Vizta Blok M Plaza — Kebayoran Baru 6.4 — Rp75k pp — 2/8 min 4 — open — Kevin — status rescheduled -> 6 — I was joined — karaoke-night.jpg
6 Karaoke Night (new) — Fri 21 Nov 20:00–23:00, deadline 19:00 — same venue — 4/8 min 4 — Kevin — rescheduled_from 5 — my invitation source reschedule pending; about "Three hours in a private room. Any genre goes, duets encouraged."
7 Night Ride to Ancol — automotive — Sat 22 Nov 21:00–23:59 — Pondok Indah Mall — Kebayoran Lama 7.2 — free — 6/15 — open — Bima — none — night-ride-to-ancol.jpg
8 Ramen Hunting — food_drinks — Fri 21 Nov 19:00–21:00 — Blok M Square — Kebayoran Baru 6.6 — Rp80k pp — 4/8 — open — Sari — none — ramen-hunting.jpg
9 Padel for Beginners (old) — sports — Thu 13 Nov 17:00–19:00 — Senayan Padel — Tanah Abang 8.2 — Rp120k pp — 2/8 min 4 — open — Lina — rescheduled -> 10 — I was joined
10 Padel for Beginners (new) — Sun 16 Nov 17:00–19:00, deadline 16:00 — 3/8 min 4 — Lina — rescheduled_from 9 — I am joined; about "Intro session for first-timers. The coach explains the basics, then we play short games. Rackets provided." — padel-for-beginners.jpg
11 Badminton Doubles — sports — Sat 15 Nov 19:00–21:00, deadline 18:00 — GOR Bintaro — Pondok Aren 3.2 — split_total 500000, min 5 max 10 — 8/10 — request — Raka — joined — about "Friendly doubles, all levels welcome. Shuttlecocks provided, bring your own racket. We rotate partners every game." — cover null (category image)
12 Futsal 5v5 (old) — sports — Sat 8 Nov 16:00–18:00 — Futsal Arena — Kebayoran Baru 5.8 — Rp40k pp — 4/12 min 6 — open — Raka — rescheduled -> 13 — I was joined
13 Futsal 5v5 (new) — Sun 16 Nov 16:00–18:00, deadline 15:00 — 8/12 min 6 — Raka — rescheduled_from 12 — joined — status confirmed — futsal-5v5.jpg
14 Padel Fun Match — sports — Sat 15 Nov 08:00–10:00, deadline 07:00 — Padel Point — Pondok Aren 2.4 — split_total 400000 min 2 max 4 — 2/4 — request — Andre — none; participants Andre (AP) + Dita (DW); "No friends are going yet"; about "Casual doubles on an indoor court. Rackets can be rented at the venue." — padel-fun-match.jpg
15 Photography Walk — creative_learning — Sun 23 Nov 06:00–09:00, deadline 05:00 — Taman Langsat — Kebayoran Baru 4.1 — Rp25k pp — 5/10 min 4 — request — Raka — none; friends going Tika and Sari; about "Golden-hour walk around the park. Any camera works, phones too. We share tips and end with coffee nearby."
16 Morning Cycling — sports — Fri 14 Nov 07:00–08:00 — Alam Sutera — Serpong Utara — free — 7/15 min 5 — open — Yoga — joined — status finished
17 Car Meetup — automotive — Sat 15 Nov 14:00–16:00 — The Breeze — Cisauk — free — 2/10 min 4 — open — host ME
18 Sunmori to Puncak — automotive — Sun 16 Nov 06:00–11:00, deadline 05:00 — BSD Green Office Park — Cisauk 6.1 — free — 9/20 min 5 — open — Bima — joined; about "Sunday morning ride to Puncak via Sentul. Fuel up before we leave; breakfast stop at the top."
19 Coffee Cupping (mine) — food_drinks — Sat 22 Nov 10:00–12:00 — Seduh Lab — Kebayoran Lama — Rp60k pp — 4/6, reserved_slots 1 — request — host ME
20 Movie Night (past) — entertainment — Wed 12 Nov 20:00–22:00 — Bintaro Xchange — Pondok Aren — Rp50k pp — 2/6 min 4 — open — Nadia — cancelled, cancel_reason "Under minimum" — I was joined
21 Chess Meetup (past) — games — Thu 13 Nov 19:00–21:00 — Taman Literasi Blok M — Kebayoran Baru — free — 6/10 — open — Yoga — joined — finished
22 Board Game Night (past) — games — Sat 1 Nov 19:00–22:00 — Kopi Ruang — Pondok Aren — free — 7/8 — host ME — finished
23 Sunday Badminton (old, replaced) — sports — Sun 30 Nov 07:00–09:00 — GOR Ciputat — Ciputat — Rp50k pp — 6/8 min 4 — Dimas — rescheduled, replace_note "Dimas changed the venue to GOR Cilandak." -> 24 — I was joined
24 Sunday Badminton (new) — same time — GOR Cilandak — Cilandak, South Jakarta — Rp50k pp — 6/8 — Dimas — rescheduled_from 23 — my invitation source reschedule pending
25 Park Clean-up — others, custom_category "Volunteering" — Sun 23 Nov 07:00–10:00, deadline 06:00 — Tebet Eco Park — Tebet 12.4 — free — 7/20 (reserved_slots 2) min 5 — open — Sari — none; caption "Sari and 4 others · 2 reserved spots"; about "We pick up litter around the lake and sort it for recycling. Gloves and bags provided; bring a water bottle."
26 Board Games & Coffee — games — Wed 19 Nov 19:00 — Kopi Ruang — Pondok Aren 1.8 — Rp35k — 3/8 — Nadia
27 Chess Meetup — games — Tue 18 Nov 19:00 — Taman Literasi Blok M — Kebayoran Baru 6.5 — free — 4/10 — Yoga
28 Video Games Night — games — Sat 22 Nov 19:30 — Level Up Gaming Cafe — Serpong 7.4 — Rp50k — 5/12 — Kevin
29 Touring to Anyer — automotive — Sun 23 Nov 05:30 — Bintaro Xchange — Pondok Aren 2.9 — free — 4/12 — Yoga
30 Korean BBQ Dinner — food_drinks — Sun 23 Nov 18:30 — Gogi House Senopati — Kebayoran Baru 7.9 — Rp150k — 2/6 — Kevin
31 Movie Night — entertainment — Sat 22 Nov 19:00 — Bintaro Xchange — Pondok Aren 2.9 — Rp50k — 2/6 — Nadia
32 Jazz Concert Night — entertainment — Sat 29 Nov 19:00 — M Bloc Space — Kebayoran Baru 6.7 — Rp150k — 3/10 — Sari
33 Pottery Workshop — creative_learning — Sat 22 Nov 13:00 — Tanah Liat Studio — Mampang Prapatan 9.1 — Rp200k — 4/8 — Nadia
34 Study Group: UI Design — creative_learning — Wed 19 Nov 19:00 — Kopi Ruang — Pondok Aren 1.8 — free — 3/6 — Tika
35 Thrift Market Trip — others "Thrift shopping" — Sat 22 Nov 10:00 — Pasar Santa — Kebayoran Baru 7.1 — free — 3/6 — Tika
36 Cat Lovers Meetup — others "Pet meetup" — Sun 23 Nov 15:00 — Cat Cabin — Mampang Prapatan 9.4 — Rp50k — 4/10 — Yoga
For sessions without a listed end time use start + 2 h; without a listed deadline use start - 1 h; without a listed min use 2; descriptions not listed: one short plain sentence about the activity.
Home feed: happening_now = 1; recommended = [2, 3]; friends = [4, 6]; hosts_joined = [7, 8]; popular_near_you (no interests) = [2, 10].
Sample states that do not fit the one-timeline fixtures (e.g. Morning Run 5K full 30/30, Padel for Beginners invitation expired, Photography Walk request sent, Futsal 5v5 after its deadline) are served as extra sessions with ids `<id>-full`, `<id>-expired`, etc., reachable from the dev "Figma frames" index (see m2 briefs), not from the normal lists.
