# Participation and invitations

Joining, leaving, join requests, attendance and invitations. Thesis: UC-02 (Bergabung ke sesi), UC-03 (Menanggapi undangan sesi), UC-05 (Mengelola permintaan bergabung), Fungsi 4, 11, 12.

**Implementation status.** Every endpoint on this page is implemented in `api/src/participants/` ([architecture.md § Module layout](../architecture.md#module-layout)). Its notifications are created like the session ones, and the pushed types are sent by FCM ([notifications.md § How a notification is created](../notifications.md#how-a-notification-is-created), [§ Push (FCM)](../notifications.md#push-fcm)).

## Capacity

The host and reserved spots count toward the limits, because they are people who attend: the minimum check, the free spots and the Split total share then match who actually comes.

```text
joined_count    = participations with status 'joined' (host included)
available_slots = max_participants − joined_count − reserved_slots
```

Every operation that adds a `joined` participation runs in one transaction that first locks the session row (`SELECT … FROM sessions WHERE id = $1 FOR UPDATE`), then counts, checks and writes. Two concurrent requests for the last spot are serialised by the lock, and the second one sees `available_slots = 0` (thesis §3.3.4c, [PostgreSQL: row-level locks](https://www.postgresql.org/docs/current/explicit-locking.html#LOCKING-ROWS)).

The count runs in a statement after the locking one. Under Read Committed, a statement that waited for the lock re-reads only the locked row; its subqueries keep the snapshot taken before the wait, so a `joined_count` computed in the locking statement misses the join committed by the transaction it waited for, and both joins succeed ([PostgreSQL: Read Committed isolation level](https://www.postgresql.org/docs/current/transaction-iso.html#XACT-READ-COMMITTED)). `SessionRepository.findForUpdate` therefore locks with `SELECT id … FOR UPDATE` and then loads the session with its count.

## Participation status

A user's part in a session, `my_participation_status` of the [Session](objects.md#session) object, comes from two tables. [`participations`](../database.md#participations) holds memberships, `joined` or `left`. [`join_requests`](../database.md#join_requests) holds requests to join, `pending`, `rejected` or `expired`. Each has at most one row per session and user.

```mermaid
stateDiagram-v2
    [*] --> joined: join (open, friend_only) / invitation accepted
    [*] --> pending: join (request)
    pending --> joined: host approves / invitation accepted
    pending --> rejected: host rejects
    pending --> expired: confirmation deadline / session cancelled or rescheduled
    pending --> [*]: requester withdraws
    rejected --> joined: invitation accepted
    joined --> left: participant leaves before the start, with a reason
    left --> joined: joins again
    left --> pending: requests again
```

Joining deletes the request, whatever its status, and so does withdrawing it. The status is therefore the request's while there is one, otherwise the participation's, otherwise `null`. Someone who left, asks again and withdraws is `left` again. `expired` is final: it only happens at or after the deadline, or on a cancelled or rescheduled session, none of which can be joined.

## `POST /sessions/{id}/join`

UC-02. No body.

**Checks, in order** (UC-02 step 2, "syarat bergabung"):

| # | Condition | Error |
| --- | --- | --- |
| 1 | Session visible to the caller | `404 NOT_FOUND` |
| 2 | Caller is already `joined` (including the host) or `pending` | none: `200` with the current state |
| 3 | `status` is `open` or `confirmed` and `now < start_time` | `409 SESSION_NOT_JOINABLE` |
| 4 | `now < confirmation_deadline` | `409 DEADLINE_PASSED` |
| 5 | `friend_only` ⇒ the caller is the host's friend; skipped with a `pending` invitation | `403 NOT_FRIEND_OF_HOST` |
| 6 | Caller has no `rejected` request; skipped with a `pending` invitation | `409 REQUEST_REJECTED` |
| 7 | `available_slots > 0` | `409 SESSION_FULL` |

The Session object gives the same answer beforehand in [`join_error`](objects.md#session), from the same function.

**Outcome:**

| Case | Result | Side effects |
| --- | --- | --- |
| The caller has a valid `pending` invitation | `joined`, and the invitation becomes `accepted` (as in [`PATCH /invitations/{id}`](#patch-invitationsid)) | Chat membership and a `joined_session` system message ([chats.md](chats.md#system-messages)); host gets `participant_joined` |
| `privacy` is `open` or `friend_only` | `joined`, `joined_at = now()` (S-1) | Chat membership (S-1 step 2) and a `joined_session` system message ([chats.md](chats.md#system-messages)); host gets `participant_joined` (S-1 step 3) |
| `privacy` is `request` | `pending`: a join request (S-2) | Host gets `join_request` (S-2 step 2) |

A `pending` request doesn't hold a spot. Capacity is checked again on approval. An invite link for a `request` session ends here too, and the host approves, so a link shared outside Tikum never bypasses the privacy ([architecture.md § Invite links](../../frontend/architecture.md#invite-links-and-deep-links)).

Checks 3, 4 and 7 are exactly the [invitation validity](#patch-invitationsid), so once they pass, a `pending` invitation is valid. Checks 5 and 6 don't apply to a caller with a `pending` invitation, as in [`PATCH /invitations/{id}`](#patch-invitationsid): the host chose the person, so a rejected requester the host invited afterwards joins through either endpoint.

**Responses:** `200` [Session](objects.md#session) with the new `my_participation_status`.

## `POST /sessions/{id}/leave`

Fungsi 4.

```json
{ "reason": "Something came up at work." }
```

`reason` is required to leave a joined session, 1–300 characters after trimming, like a cancel reason. Any reason is accepted, "misclick" included: it tells the host why. A pending request is withdrawn without one, so the body is optional.

| Caller's status | Result |
| --- | --- |
| `joined`, not host | Without `reason`: `400 VALIDATION_FAILED`. Allowed on an `open` or `confirmed` session before `start_time`, the deadline included, otherwise `409 SESSION_NOT_JOINABLE`: a cancelled or rescheduled session keeps its participants and its archived chat, and a started one its attendance. Status becomes `left`. From `confirmation_deadline` on, the leave is an absence, which counts once the session goes ahead ([objects.md § Me](objects.md#me)). It is told by when they left (`left_at`); `attended` stays the host's mark. The `chat_members` row is deleted and a `left_session` system message is inserted ([chats.md](chats.md#system-messages)). The host gets `participant_left` with the reason. For `split_total`, if `fee_per_person.current` rose, the remaining joined participants get `price_changed`. |
| `pending` | The request is withdrawn: its row is deleted. No notification. |
| host | `409 HOST_CANNOT_LEAVE` |
| none, `left`, `rejected`, `expired` | `200`, nothing changes |

The host check comes first, before the caller's participation is read. A block either way with the host doesn't stop a `joined` participant leaving: the session stays visible to them ([sessions.md § Visibility](sessions.md#visibility)), and the response returns it after the leave, though from then on it answers `404 NOT_FOUND` to them. A leave after the deadline can drop a `confirmed` session below its minimum; it stays `confirmed`, because the deadline job has already run and participants were told it goes ahead, and the host, who sees the reason, decides whether to cancel. A leave between the deadline and the deadline job, which runs up to 30 s later, doesn't change the outcome: when the session is at its minimum, the leave confirms it first, so the response is `confirmed`, and those still joined get the confirmation `session_updated` ([jobs.md § session-confirmation-deadline](../jobs.md#session-confirmation-deadline)). An `open` session under the minimum after its deadline is cancelled at its start anyway ([jobs.md § session-start](../jobs.md#session-start)). `price_changed` goes to every participant still `joined`, the host included: `joined_count` counts the host, so the host's share rises too. The share is computed after the leave, with `feePerPerson` of the `Session` domain; `per_person` and `free` shares never change, and a `split_total` share at or below `min_participants` is `⌈fee / min_participants⌉` either way.

**Responses:** `200` [Session](objects.md#session).

## `GET /sessions/{id}/participants`

Manage participants for the host, and the participant list for everyone else. UC-05 step 1 ("Penyelenggara meminta daftar permintaan bergabung").

```json
{
  "joined": [],
  "requests": [],
  "invited": [],
  "reserved_slots": 1,
  "max_participants": 6,
  "joined_count": 4
}
```

| Group | Contents | Visible to |
| --- | --- | --- |
| `joined` | [Participant](objects.md#participant)[] with status `joined`: host first, then by `joined_at` | Anyone who can see the session |
| `requests` | The `pending` join requests as Participant[], oldest first by `requested_at`, each with the requester's `attendance` record | Host only (`[]` for others) |
| `invited` | `{ invitation: Invitation, user: ProfileSummary }[]` for `pending` invitations, by `sent_at` | Host only (`[]` for others) |

`reserved_slots`, `max_participants` and `joined_count` read as on [Session](objects.md#session), so `max_participants` is `null` on a draft without one.

`join_requests.requested_at` is set each time the user asks, so a request made again goes to the end ([database.md § join_requests](../database.md#join_requests)).

`attendance` counts as `attended_count` / `attendance_recorded_count` of [Me](objects.md#me): the user's participations in `confirmed` or `finished` sessions they don't host, `attended = true` / `attended is not null` or left after the deadline. `mutual_friends_count` counts as on [Profile](objects.md#profile): users with an accepted friendship with both the caller and the participant, `0` on the caller's own entry.

**Responses:** `200`. `404 NOT_FOUND`.

## `PATCH /sessions/{id}/participants/{user_id}`

UC-05: approve or reject a join request. Host only.

```json
{ "status": "joined" }
```

| `status` | Checks | Effects |
| --- | --- | --- |
| `joined` (approve) | The request is `pending` (`409 REQUEST_NOT_PENDING`); `now < confirmation_deadline` (`409 DEADLINE_PASSED`: the participant count becomes final at the deadline); `available_slots > 0` under the session lock (`409 SESSION_FULL`, UC-05 alternate flow 4a) | The requester's participation becomes `joined` with `joined_at = now()`, and the request is deleted; chat membership (step 6) and a `joined_session` system message, sender the requester ([chats.md](chats.md#system-messages)); the requester gets `request_approved` (step 7) |
| `rejected` | The request is `pending` | It becomes `rejected`. The requester's `pending` and `declined` invitations to the session become `expired`, so only an invitation the host sends afterwards lets them join. The requester gets `request_rejected` (S-1, then step 7) |

The checks run in the order of the table row: `REQUEST_NOT_PENDING`, then `DEADLINE_PASSED`, then `SESSION_FULL`. Repeating an approval or a rejection therefore answers `409 REQUEST_NOT_PENDING`.

**Responses:** `200` [Participant](objects.md#participant). `403 NOT_HOST`, `404 NOT_FOUND` (no request or participation for that user).

Requests still pending at the deadline expire through the deadline job ([jobs.md](../jobs.md#session-confirmation-deadline)).

## `PUT /sessions/{id}/attendance`

Fungsi 11: the host records attendance. Partial: only the listed participants change.

```json
{
  "attendance": [
    { "user_id": "…", "attended": true },
    { "user_id": "…", "attended": false }
  ]
}
```

| Rule | Error |
| --- | --- |
| Caller is the host | `403 NOT_HOST` |
| `status` is `confirmed` or `finished` and `start_time ≤ now ≤ end_time + 48 h`, so a wrong mark can be fixed without attendance changing long after the session | `409 ATTENDANCE_WINDOW_CLOSED` |
| Each `user_id` has a `joined` participation and isn't the host | `400 VALIDATION_FAILED` (issue per entry) |
| `attended` is `true`, `false` or `null` (clears the mark) | `400 VALIDATION_FAILED` |
| `attendance` has at least one entry | `400 VALIDATION_FAILED` (`too_small` on `attendance`) |

The window includes both instants: `start_time` itself and `end_time + 48 h` itself. Entry issues have the path `["attendance", index, "user_id"]` and code `custom`; one bad entry saves nothing.

Attendance feeds the attendance record on profiles ("attended 12 of 13"), together with the absences of participants who left after the deadline ([§ POST /sessions/{id}/leave](#post-sessionsidleave)). Their participation is `left`, so the host's marks can't change it.

**Responses:** `200 { "items": Participant[] }` with the updated entries.

## `POST /sessions/{id}/invitations`

Fungsi 12: the host invites friends. Only the host invites; participants share the invite link instead, which keeps the host's privacy choice.

```json
{ "user_ids": ["…", "…"] }
```

| Rule | Error |
| --- | --- |
| Caller is the host | `403 NOT_HOST` |
| `status` is `open` or `confirmed`, `now < start_time` | `409 SESSION_NOT_JOINABLE` |
| `now < confirmation_deadline` | `409 DEADLINE_PASSED` |
| `available_slots > 0` | `409 SESSION_FULL` |
| 1–20 distinct ids, each one of the host's friends | `403 NOT_FRIENDS` (lists the offending ids in `user_ids`) |

Users who are already `joined` or `pending`, or already have a `pending` invitation, are skipped. The others get an invitation (`source = friend`, `status = pending`) and an `invitation` notification. Re-inviting after a decline creates a new row. At most one invitation per session and user is `pending` (partial unique index).

The list's size and distinctness are request validation (`400 VALIDATION_FAILED`). `NOT_FRIENDS` follows the session checks, and its `user_ids` lists every id without an accepted friendship with the host in request order, the host's own id included.

**Responses:** `201 { "items": Invitation[] }` with the invitations created (possibly empty).

## `PATCH /invitations/{id}`

UC-03. Only the invited user may change it (`404 NOT_FOUND` for anyone else).

```json
{ "status": "accepted" }
```

**Validity** (thesis note under Tabel 3.9): the session is `open` or `confirmed`, `now < start_time`, `now < confirmation_deadline`, and `available_slots > 0`. An invalid invitation is set to `expired` in the same request and answers `409 INVITATION_EXPIRED` (UC-03 alternate flow 2a).

| From → to | Allowed when | Effects |
| --- | --- | --- |
| `pending` → `accepted` | Valid | Participation becomes `joined` directly, also on `request` sessions, because the host chose the person. Chat membership and a `joined_session` system message ([chats.md](chats.md#system-messages)). The host gets `participant_joined` (steps 5–8). |
| `pending` → `declined` | Always | None (S-1). |
| `declined` → `accepted` | Valid | As `pending` → `accepted`. A declined invitation ends (`expired`) when the host rejects the user's request ([above](#patch-sessionsidparticipantsuser_id)), when either blocks the other ([social.md § POST /blocks](social.md#post-blocks)), and on a `friend_only` session when they stop being friends ([social.md § DELETE /friends/{id}](social.md#delete-friendsid)). |
| `declined` → `pending` | Valid | Undo of a decline from the app's snackbar. |
| Same status as current | — | `200`, no change. |
| anything else | — | `409 INVALID_TRANSITION` |

The body's `status` is one of the four invitation statuses; any other value is `400 VALIDATION_FAILED`, and `expired` answers by the table (`200` from `expired`, else `409 INVALID_TRANSITION`). The transition is checked before validity: accepting an expired invitation is `INVALID_TRANSITION`, not `INVITATION_EXPIRED`. The transaction commits the `expired` status first, and the `409` is answered after the commit.

**Undo after a re-invitation.** The host may invite again after a decline, which creates a second, `pending` row. Undoing the old decline would then make two `pending` rows and violate the partial unique index. The undo asks for an open invitation, and one exists, so it answers `200` without a change: the old row stays `declined`, and the Session's `my_invitation` is the newer `pending` one, which the app acts on from then on. Accepting the old declined invitation while a newer one is `pending` accepts both, as joining does ([`POST /sessions/{id}/join`](#post-sessionsidjoin)), so no `pending` invitation outlives the participation it led to.

Accepting while the caller is already `joined` (they joined directly after declining) sets the invitation `accepted` and changes nothing else, with no notification.

**Responses:** `200` [Session](objects.md#session) of the invited session, with `my_invitation` and `my_participation_status` updated.
