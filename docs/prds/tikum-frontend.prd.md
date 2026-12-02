# Tikum Android App: Frontend (Phase 1)

## Problem
People in South Jakarta and South Tangerang who host or join shared activities (badminton, board games, sunmori, karaoke, coffee hunting) find it hard to gather enough participants and to know whether a session is still on: joined, cancelled or rescheduled. Tikum's design exists only as a Figma mockup and thesis documents. Nothing runs on a phone yet, and the backend will be built in parallel, so screen data and API data could drift apart. Leaving this unsolved means no working prototype to test with users and costly renaming when the API is connected.

## Evidence
- Assumption: needs validation via the six exploratory interviews planned in thesis 3.2.1 (one host and one participant each for board games, badminton and sunmori; not done as of 27 Nov 2026) and a usability test of this prototype.
- Competitor evidence: the AYO analysis (thesis 3.2.2) shows Main Bareng covers sports only; Reclub is also sports-based. Neither handles non-sports activities.
- No real users, testimonials or usage data exist yet. All names, places and prices in the mockup are sample data.

## Users
- **Primary (product)**: adults in South Jakarta and South Tangerang. The same person can host one session and join another. Hosts need extra participants; participants browse, join or request to join sessions nearby.
- **Primary (this phase)**: the three team members, who will connect the NestJS API to these screens, and the people who test the prototype.
- **Not for**: iOS users; venue owners or anyone looking for venue booking or in-app payment; anyone looking for ratings or reviews of people.

## Hypothesis
We believe **a Flutter build of every screen on the Figma page "Tikum Mockup 8 Golden Rules", running on sample data that uses the thesis's names**, will **let the team connect the NestJS API without reworking screens or renaming fields, and let testers walk the main flows on a real phone** for **the three-person team and prototype testers**.
We'll know we're right when **all 8 use cases (UC-01 to UC-08) can be completed start to finish on an Android phone, every frame on the Golden Rules page has a matching screen or state, and connecting the API needs no model field renames**.

## Success Metrics
| Metric | Target | How measured |
|---|---|---|
| Figma coverage | 100% of frames on the Golden Rules page have a matching screen or state | Frame checklist against the app, checked in milestone 6 |
| Use-case walkthrough | 8 of 8 use cases completable start to finish | Scripted walkthrough on an emulator and one physical Android phone |
| Name sync | 0 data fields or status values whose names differ from thesis 3.3.4 (UI-only values listed separately) | Review of sample data against the 3.3.4 table structures |
| API hookup rework | 0 screen changes needed to rename fields when the first feature is wired to the API | TBD — measured when the API phase starts |
| Usability | TBD — needs validation via a usability test plan (e.g. a minimum SUS score) | TBD |

## Scope
**MVP**
- Every screen and state on the Figma page "Tikum Mockup 8 Golden Rules" (file `F8buiiPa6ZqeIUYt66Yz2d`, page `644:16270`), clickable and running on sample data, in the dark theme the mockup uses.
- Build order: the 8 use-case flows first, then supporting functions (account, notifications, profile, friends, report/block, settings).
- Screens the Figma lacks are designed and built directly in Flutter, following the mockup's design system. Known candidates, to confirm against the frame list: the free-text category for "Others" (`custom_category`), the reserved-slots field on the create form (`reserved_slots`), and the recipient's view of a friend invitation (`invitations.source = friend`).
- Session states shown by sample data, including those the backend produces on its own: under the minimum at the deadline, auto-cancelled, rescheduled, expired request, expired invitation.

**Use cases (from the newest diagrams in thesis `gambar-3.3-revisi/`)**

| Code | Use case | Actor |
|---|---|---|
| UC-01 | Mencari sesi (find sessions) | Pengguna |
| UC-02 | Bergabung ke sesi (join a session) | Peserta |
| UC-03 | Menanggapi undangan sesi (respond to an invitation) | Peserta |
| UC-04 | Membuat sesi (create a session) | Penyelenggara |
| UC-05 | Mengelola permintaan bergabung (manage join requests) | Penyelenggara |
| UC-06 | Mengelola sesi (edit or cancel a session) | Penyelenggara |
| UC-07 | Menjadwalkan ulang sesi (reschedule a session) | Penyelenggara |
| UC-08 | Mengirim pesan sesi (send session messages) | Pengguna |

Draft 3.3.3 still uses the old 25-use-case codes; this table replaces them.

**Naming contract (from thesis draft 3.3.4)**
Data shown or entered on screens uses the 3.3.4 table and column names and these status values, so the API can be connected without renaming:

| Field | Values |
|---|---|
| `sessions.status` | `draft`, `open`, `confirmed`, `cancelled`, `rescheduled`, `finished` |
| `sessions.fee_type` | `free`, `per_person`, `split_total` |
| `sessions.privacy` | `open`, `request`, `friend_only` |
| `participations.status` | `pending`, `joined`, `left`, `rejected`, `expired` |
| `invitations.source` / `status` | `reschedule`, `friend` / `pending`, `accepted`, `declined`, `expired` |
| `chat_rooms.type` / `request_status` | `session`, `direct`, `group` / `pending`, `accepted`, `declined` |
| `friendships.status` | `pending`, `accepted` |
| `profiles.theme` / `message_permission` | `dark`, `light`, `system` / `everyone`, `friends`, `nobody` |
| `notification_settings.type` | `session_updates`, `reminders`, `messages`, `invitations`, `recommendations` |

Screen data maps to the API operations in 3.3.4 Tabel 3.38 (e.g. Home ↔ `GET /home`, session detail ↔ `GET /sessions/{id}`).

**Out of scope**
- Real sign-in (Supabase Auth), API calls, live chat (Realtime), file uploads (Storage), push notifications (FCM): phase 2, after the API exists. Tikum sends no email notifications ([notifications.md](../backend/notifications.md#channels)).
- Scheduled backend behaviour (deadline check, auto-cancel, request expiry, reminders): its results appear only as sample session states.
- iOS, in-app payment, venue booking, live location tracking, ratings or reviews, the Photos album: excluded in PRODUCT.md.
- Indonesian translation: labels stay in English, as in the mockup.
- Light theme: the mockup is dark; the Figma Theme variables have a light mode for later.

## Delivery Milestones
<!-- Status: pending | in-progress | complete -->
Each milestone lands as its own pull request that one teammate approves (team rule in README).

| # | Milestone | Outcome | Status | Plan |
|---|---|---|---|---|
| 1 | App shell and design system | Theme from the Figma variables, shared components, 5-tab bottom bar, top bar with notifications and profile | complete | `docs/plans/tikum-frontend-m1-app-shell.plan.md` · PR #4 |
| 2 | Find and join (UC-01 to UC-03) | Sign-in and onboarding (sample), Home, Discover, search and filter, session detail for participants, join / request / leave, invitations | complete | `docs/plans/tikum-frontend-m2-find-and-join.plan.md` · PR #5 |
| 3 | Host (UC-04 to UC-07) | Create session (location, drafts, host again), host session detail, manage participants, edit, reschedule, cancel, mark attendance | complete | `docs/plans/tikum-frontend-m3-host.plan.md` · PR #6 |
| 4 | Coordinate (UC-08 and chats) | Inbox, session chat, direct and group chats, attachments, message requests | complete | `docs/plans/tikum-frontend-m4-chats.plan.md` · PR #7 |
| 5 | Supporting functions | Notifications, own profile, settings, other users' profiles, friends, report and block | complete | `docs/plans/tikum-frontend-m5-supporting.plan.md` · PR #8 |
| 6 | Coverage check | Missing screens finished, every Golden Rules frame checked off | complete | PR #9 |

## Open Questions
- [ ] When Figma shows a feature the thesis has no data for, build the screen as Figma shows it and list the missing backend piece? Affected: "Hide this session", Delete account, the Friends notification tab, "Report reviewed" notices.
- [ ] Do API responses use snake_case keys identical to the 3.3.4 column names? Needs backend teammates' agreement.
- [ ] Location picker: real map (needs a Google Maps key) or static placeholder in this phase?
- [ ] Is logo concept I ("Three ways in") final for the app icon and splash?
- [ ] Team OK on the app's libraries and feature-folder names (decided in `/plan`).
- [ ] Who builds which milestone, and what is the deadline?
- [ ] Usability test plan and target metric.

## Risks
| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Figma and thesis disagree, so screens show features the backend can't support | High | Medium | Open-questions list; each such screen is flagged in its PR |
| Sample data shape differs from what the API returns | Medium | High | Agree the JSON key contract early; a backend teammate reviews the sample data |
| Scope (~130 frames) outruns an unknown deadline | Medium | High | Milestones ordered by use case so the core flows land first; coverage check last |
| Screens built only in Flutter leave thesis 3.3.3 figures out of date | High | Medium | Each PR lists new screens so 3.3.3 can be updated; app screenshots can replace mockup figures |
| Team disagreement on libraries delays milestone 1 | Medium | Medium | Decide in `/plan` with all three members before work starts |

---
*Status: DRAFT — requirements only. Implementation planning pending via /plan.*
