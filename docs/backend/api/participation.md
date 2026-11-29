# Participation and invitations

Joining, leaving, join requests, attendance and invitations. Thesis: UC-02 (Bergabung ke sesi), UC-03 (Menanggapi undangan sesi), UC-05 (Mengelola permintaan bergabung), Fungsi 4, 11, 12.

## Capacity

The host and reserved spots count toward the limits (design decisions 5.4 and 5.10):

```text
joined_count    = participations with status 'joined' (host included)
available_slots = max_participants − joined_count − reserved_slots
```

Every operation that adds a `joined` participation runs in one transaction that first locks the session row (`SELECT … FROM sessions WHERE id = $1 FOR UPDATE`), then counts, checks and writes. Two concurrent requests for the last spot are serialised by the lock, and the second one sees `available_slots = 0` (thesis §3.3.4c, [PostgreSQL: row-level locks](https://www.postgresql.org/docs/current/explicit-locking.html#LOCKING-ROWS)).

## Participation status

```mermaid
stateDiagram-v2
    [*] --> joined: join (open, friend_only) / invitation accepted
    [*] --> pending: join (request)
    pending --> joined: host approves
    pending --> rejected: host rejects
    pending --> expired: confirmation deadline / session cancelled or rescheduled
    pending --> [*]: requester withdraws (row deleted)
    joined --> left: participant leaves before the deadline
    left --> joined: joins again
    left --> pending: requests again
```

One row per `(session_id, user_id)` (unique). "Joins again" updates the existing row. `expired` is final: it only happens at or after the deadline, or on a cancelled or rescheduled session, none of which can be joined.

## `POST /sessions/{id}/join`

UC-02. No body.

**Checks, in order** (UC-02 step 2, "syarat bergabung"):

| # | Condition | Error |
| --- | --- | --- |
| 1 | Session visible to the caller | `404 NOT_FOUND` |
| 2 | Caller is already `joined` (including the host) or `pending` | none: `200` with the current state |
| 3 | `status` is `open` or `confirmed` and `now < start_time` | `409 SESSION_NOT_JOINABLE` |
| 4 | `now < confirmation_deadline` | `409 DEADLINE_PASSED` |
| 5 | `friend_only` ⇒ the caller is the host's friend | `403 NOT_FRIEND_OF_HOST` |
| 6 | Caller's participation isn't `rejected` | `409 REQUEST_REJECTED` |
| 7 | `available_slots > 0` | `409 SESSION_FULL` |

**Outcome:**

| Case | Result | Side effects |
| --- | --- | --- |
| The caller has a valid `pending` invitation | `joined`, and the invitation becomes `accepted` (as in [`PATCH /invitations/{id}`](#patch-invitationsid)) | Chat membership and a `joined_session` system message ([chats.md](chats.md#system-messages)); host gets `participant_joined` |
| `privacy` is `open` or `friend_only` | `joined`, `joined_at = now()` (S-1) | Chat membership (S-1 step 2) and a `joined_session` system message ([chats.md](chats.md#system-messages)); host gets `participant_joined` (S-1 step 3) |
| `privacy` is `request` | `pending` (S-2) | Host gets `join_request` (S-2 step 2) |

A `pending` request doesn't hold a spot. Capacity is checked again on approval. An invite link for a `request` session ends here too, and the host approves (design decision 8.1).

**Responses:** `200` [Session](objects.md#session) with the new `my_participation_status`.

## `POST /sessions/{id}/leave`

Fungsi 4. No body.

| Caller's status | Result |
| --- | --- |
| `joined`, not host | Allowed while `now < confirmation_deadline` (design decision 9); otherwise `409 DEADLINE_PASSED`, and the app shows Contact host. Status becomes `left`. The `chat_members` row is deleted and a `left_session` system message is inserted ([chats.md](chats.md#system-messages)). The host gets `participant_left`. For `split_total`, if `fee_per_person.current` rose, the remaining joined participants get `price_changed`. |
| `pending` | The request is withdrawn: the participation row is deleted. No notification. |
| host | `409 HOST_CANNOT_LEAVE` |
| none, `left`, `rejected`, `expired` | `200`, nothing changes |

**Responses:** `200` [Session](objects.md#session).

## `GET /sessions/{id}/participants`

Manage participants for the host, and the participant list for everyone else. Added: UC-05 step 1 ("Penyelenggara meminta daftar permintaan bergabung") needs it.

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
| `requests` | Participant[] with status `pending`, oldest first, each with the requester's `attendance` record | Host only (`[]` for others) |
| `invited` | `{ invitation: Invitation, user: ProfileSummary }[]` for `pending` invitations | Host only (`[]` for others) |

**Responses:** `200`. `404 NOT_FOUND`.

## `PATCH /sessions/{id}/participants/{user_id}`

UC-05: approve or reject a join request. Host only.

```json
{ "status": "joined" }
```

| `status` | Checks | Effects |
| --- | --- | --- |
| `joined` (approve) | Participation is `pending` (`409 REQUEST_NOT_PENDING`); `now < confirmation_deadline` (`409 DEADLINE_PASSED`, design decision 6.1); `available_slots > 0` under the session lock (`409 SESSION_FULL`, UC-05 alternate flow 4a) | `joined_at = now()`, chat membership (step 6) and a `joined_session` system message, sender the requester ([chats.md](chats.md#system-messages)); the requester gets `request_approved` (step 7) |
| `rejected` | Participation is `pending` | The requester gets `request_rejected` (S-1, then step 7) |

**Responses:** `200` [Participant](objects.md#participant). `403 NOT_HOST`, `404 NOT_FOUND` (no participation for that user).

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
| `status` is `confirmed` or `finished` and `start_time ≤ now ≤ end_time + 48 h` (design decision 10) | `409 ATTENDANCE_WINDOW_CLOSED` |
| Each `user_id` has a `joined` participation and isn't the host | `400 VALIDATION_FAILED` (issue per entry) |
| `attended` is `true`, `false` or `null` (clears the mark) | `400 VALIDATION_FAILED` |

Attendance feeds the attendance record on profiles ("attended 12 of 13").

**Responses:** `200 { "items": Participant[] }` with the updated entries.

## `POST /sessions/{id}/invitations`

Fungsi 12: the host invites friends (design decision 8.3).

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

**Responses:** `201 { "items": Invitation[] }` with the invitations created (possibly empty).

## `PATCH /invitations/{id}`

UC-03. Only the invited user may change it (`404 NOT_FOUND` for anyone else).

```json
{ "status": "accepted" }
```

**Validity** (thesis note under Tabel 3.9, design decision 8): the session is `open` or `confirmed`, `now < start_time`, `now < confirmation_deadline`, and `available_slots > 0`. An invalid invitation is set to `expired` in the same request and answers `409 INVITATION_EXPIRED` (UC-03 alternate flow 2a).

| From → to | Allowed when | Effects |
| --- | --- | --- |
| `pending` → `accepted` | Valid | Participation becomes `joined` directly, also on `request` sessions, because the host chose the person (design decision 8.3). Chat membership and a `joined_session` system message ([chats.md](chats.md#system-messages)). The host gets `participant_joined` (steps 5–8). |
| `pending` → `declined` | Always | None (S-1). |
| `declined` → `accepted` | Valid | As `pending` → `accepted`. |
| `declined` → `pending` | Valid | Undo of a decline from the app's snackbar. |
| Same status as current | — | `200`, no change. |
| anything else | — | `409 INVALID_TRANSITION` |

**Responses:** `200` [Session](objects.md#session) of the invited session, with `my_invitation` and `my_participation_status` updated.
