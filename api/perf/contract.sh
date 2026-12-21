#!/usr/bin/env bash
# The contract lock, under the perf lock (see contract.mjs).
#
#   contract.sh check [--no-seed]   re-seed, request the 200 recorded cases, diff; exit 1 on any difference
#   contract.sh dry                 each case's status, to review a changed path set
#   contract.sh gen | record        only for a new lock: snapshots.json is recorded once, on main
#   contract.sh record --replace <case name>...
#                                   an intended contract change: re-seed, record only those cases again
#
# The check's output is also written to $PERF_RUNS/<time>-contract.txt.
# Under load: run.sh mixed --rate N --contract.
source "$(dirname "$0")/lib.sh"

[ $# -ge 1 ] || { echo "usage: $0 check [--no-seed] | dry | gen | record [--replace <case name>...]" >&2; exit 2; }
docker ps --format '{{.Names}}' | grep -qx "$API_CONTAINER" || { echo "API not running (api.sh up)" >&2; exit 1; }

mkdir -p "$(dirname "$PERF_LOCK")" "$PERF_RUNS"
exec 9>"$PERF_LOCK"
if ! flock -n 9; then
  echo "waiting for the perf lock ($PERF_LOCK)" >&2
  flock 9
fi

args=("$@")
[ "$1" = check ] && args+=(--out "$PERF_RUNS/$(date -u +%Y%m%dT%H%M%SZ)-contract.txt")
exec node "$PERF_DIR/contract.mjs" "${args[@]}"
