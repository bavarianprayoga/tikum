# Bug replay

Puts every bug the API has fixed back into today's code, one at a time, and runs what CI runs. A bug that leaves CI green could ship again. [BUGS.md](../../BUGS.md) has the results.

- `bugs.jsonl` has one bug a line: `id`, the commit that fixed it (`fix`), what broke (`what`) and the checks that have to go red on it (`by`). `by` is empty for a bug nothing catches, and `why` says why. A bug with `dropped` can't be replayed, for the reason it gives.
- `patches/<id>.patch` undoes the fix in the current source. It changes no test. A database fix is undone by a migration, `99990101000000_replay.sql`.
- `replay.mjs` applies each patch, runs the `api` scripts that `ci.yml` runs and restores the checkout. A failed database test counts when it fails twice. The script exits with an error when a check in `by` stays green or a patch no longer applies.

`.github/workflows/replay.yml` runs all of them every night on 12 runners, and on a push to a branch named `replay/…`.

## Run it

It needs a local Supabase stack, a clean checkout, and `api/.env` pointing at the stack. It **empties that database** between bugs and refuses one that isn't local.

```sh
node api/replay/replay.mjs B012 B034              # two bugs
node api/replay/replay.mjs --only=lint,build B012 # without the tests
```

## When the nightly run fails

- **"the patch no longer applies"**: the code it changes has moved. Undo the fix by hand in the new code and save `git diff` as the patch. When the code is gone, delete the patch and give the bug's line a `dropped` with the reason.
- **"… no longer catches it"**: the check was weakened or no longer reaches the code. Repair the check. Take it out of `by` only when another check catches the bug for the same reason.

## Add a bug

Give it the next id in `bugs.jsonl`, save the undone fix as its patch, run the script on it, and put the checks it prints in `by`.
