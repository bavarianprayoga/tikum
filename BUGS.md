# Bugs

Every bug the API has fixed, put back into today's code to see whether CI goes red. The list is [api/replay/bugs.jsonl](api/replay/bugs.jsonl), the method is [api/replay/README.md](api/replay/README.md). Measured on 31 December 2026 at `8e3ef670`; the "after" replay was repeated, and CI time measured, at `8f0327d6`, with the faster CI and tests in random order.

## Result

**The new checks catch almost every bug they were written from and almost none they weren't.** Of the 19 bugs kept out of sight while they were written, they catch 1.

| | Before | After |
| --- | --- | --- |
| Bugs that turn CI red | 69 of 75 | 75 of 75 |
| … caught by a check other than the fix's own test | 11 of 75 (15%) | 73 of 75 (97%) |
| Holdout: bugs that turn CI red | 16 of 19 | 16 of 19 |
| Holdout: … caught by a check other than the fix's own test | 0 of 19 | **1 of 19 (5%)** |
| Live bugs found on `main` | | 2, one fixed |
| Good changes blocked, last 100 merged commits | | 0 |
| CI time, pull request that changes only the API | 72 s | 73 s |
| CI time, everything | 74 s | 74 s |

A test is the fix's own when the pull request that fixed the bug added or changed it. Most fixes came with one, so the first row was high from the start and says little about the next bug. The second row was the target: 90%.

The new checks were written with the 75 bugs in view, so the 97% shows that these would be caught again, not that a new one would. Only the holdout measures that.

**Bugs found:** 98 in the git history, issues and postmortems of `api/` and `supabase/`, so no sample was needed. 94 can be replayed; four have no code left to break ([bugs.jsonl](api/replay/bugs.jsonl), `dropped`).

**Holdout:** the newest 20 bugs, fixed on or after 24 December 2026, of which 19 can be replayed. A separate agent wrote their patches, and only totals were read until the final score; after it the walks were only made faster and the outage tests independent of their order. The bugs have since joined the nightly replay, so they can't serve as a holdout again: the next one is the bugs fixed after 31 December 2026.

**Last 100 merged commits:** 43 of them change the API. The rule tests ran on each of those with its own migrations.

**CI time:** the mean of six runs, with and without the two new `rules` jobs, which add just under two minutes of runner time.

## What the checks cover

| Mistake | Check |
| --- | --- |
| A value nobody thought of reaches the database or Google: year 0, a null character, capitals in an id, blank or invisible text | [boundary](api/test/rules/boundary.e2e-spec.ts): every route, every field, hostile values |
| A route trusts what a caller says about itself, lets people report, block or invite themselves, takes a file for another use, names its framework | boundary |
| Two routes lock the same rows in another order, or a read finds its rows without an index | boundary: the lock order and the plans of every statement the routes send |
| One step leaves something behind that a later step trips over: a block, a withdrawn request, an unsent message | [walks](api/test/rules/walks.ts): every sequence of three steps between two people, from twelve starting points, with the same rules after each |
| A new list or route shows what another one hides | [visibility](api/test/rules/visibility.e2e-spec.ts): every session state and kind of host, on every route |
| Two requests at once end as neither order would | [races](api/test/rules/races.e2e-spec.ts): 37 pairs, held before the commit and right after the transaction begins |
| A job that runs twice, late or in another order changes the outcome, a push is too large, a burst waits for polls | [jobs](api/test/rules/jobs.e2e-spec.ts) |
| A service that is down blames the caller, signs people out, hangs a request or loses a job | [outage](api/test/rules/outage.e2e-spec.ts): five ways to fail, on every route that calls one, and a hung database |
| Text a user wrote controls the moderator's terminal | [cli](api/test/rules/cli.e2e-spec.ts) |
| A policy lets a suspended or deleted account in | [messages-rls](api/test/integration/messages-rls.integration-spec.ts): every policy, with the functions it calls |
| A push error nobody decided about | Doesn't compile: `OUTCOMES` in [push.ts](api/src/notifications/domain/push.ts) has every code of the Admin SDK |
| A host's cancel reason that reads as the system's | Doesn't compile: `HostReason` in [session.ts](api/src/sessions/domain/session.ts) |

They find the routes, fields, statements and policies themselves, so a new one is covered without a new test.

## Live bugs

1. `GET /v1/sessions?date=0000-01-01` answered `500`: Postgres has no year 0. Fixed here, in its own commit.
2. `DELETE /v1/me` can answer `500` with "deadlock detected" when a request that locks one of the caller's sessions or chats runs in the same milliseconds. It locks the profile first and the sessions after, the other routes the other way round. **Not fixed**: nothing is lost, a second try succeeds, and pull request #215, against the same kind of race, was closed as not worth its code. The lock order check leaves this route out for it.

## Still uncaught

No rule catches these 20 bugs: 2 of the 75 and 18 of the holdout. The test that came with the fix does, so the bug itself can't return unseen, but a second one of its kind can. B083, B094 and B098 have no such test either and leave CI green.

| Group | Bugs | Why no rule catches them |
| --- | --- | --- |
| The moderator's commands: two reviews at once, a lock too strong or in the wrong order, an outdated status | B081, B082, B083, B088, B089 | The rules drive the HTTP routes and the jobs. Nothing runs `review-report` against other requests, though the races and the lock order check would fit it. |
| A well-formed answer that says the wrong thing: a session counted twice, `23:59` read as no limit, the wrong one of two invitations, leftovers of an unsent message, a spot counted twice | B080, B084, B085, B086, B090 | No rule knows the right answer. The walks come close to two of them: their rule for an unsent message names what has to be gone instead of saying "everything", and in them only the host invites. |
| A failure nobody hears of: not logged, not reported, reported too often | B092, B095, B097, B098 | The outage check looks at what callers get, not at what is logged or sent to error tracking. |
| An outage nobody simulates: a connection cut during a request, a push code in the wrong list | B094, B096 | The outage check hangs the database but never cuts a connection. The compiler makes sure every push code has an outcome, not that it's the right one. |
| Timing and settings: the clock read before the lock, new retry settings on an old queue | B087, B093 | No race is held until a deadline passes, and every CI run starts with new queues. |
| Something Google doesn't document: a suggestion without its second line | B009 | Leaving out every field in turn would ask for fallbacks nobody has needed. |
| Wording: "3 items" instead of "3 photos" | B025 | No rule tells a right sentence from a wrong one. |
