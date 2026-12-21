#!/usr/bin/env bash
# One load-test run against the API container on the perf stack, under the
# perf lock, from a fresh seed and a fresh API process.
#
#   run.sh isolated [--rate 15] [--warmup 30] [--duration 60] [--endpoints a,b]
#   run.sh mixed    [--rate N]  [--warmup 45] [--duration 180] [--contract]
#   run.sh steps    --steps 40,80,120 [--warmup 45] [--duration 60]
#   common:         [--label name] [--no-seed] [--keep-api]
#
# --contract runs `contract.mjs check` during the measured window of a mixed
# run (contract under load). Results go to $PERF_RUNS/<time>-<mode>-<label>/:
# summary.json (k6), report.md, meta.json, host state before and after,
# vmstat and docker stats samples, table write counts, API 5xx lines.
source "$(dirname "$0")/lib.sh"

mode="${1:-}"; shift || true
rate="" warmup="" duration="" steps="" endpoints="" label="" seed=true keep_api=false contract=false
while [ $# -gt 0 ]; do
  case "$1" in
    --rate) rate="$2"; shift ;;
    --warmup) warmup="$2"; shift ;;
    --duration) duration="$2"; shift ;;
    --steps) steps="$2"; shift ;;
    --endpoints) endpoints="$2"; shift ;;
    --label) label="$2"; shift ;;
    --no-seed) seed=false ;;
    --keep-api) keep_api=true ;;
    --contract) contract=true ;;
    *) echo "unknown argument $1" >&2; exit 2 ;;
  esac
  shift
done
case "$mode" in
  isolated) rate="${rate:-15}"; warmup="${warmup:-30}"; duration="${duration:-60}" ;;
  mixed) [ -n "$rate" ] || { echo "--rate is required for mixed" >&2; exit 2; }; warmup="${warmup:-45}"; duration="${duration:-180}" ;;
  steps) [ -n "$steps" ] || { echo "--steps is required" >&2; exit 2; }; rate="${steps%%,*}"; warmup="${warmup:-45}"; duration="${duration:-60}" ;;
  *) echo "usage: $0 isolated|mixed|steps [options]" >&2; exit 2 ;;
esac
$contract && [ "$mode" != mixed ] && { echo "--contract needs mixed" >&2; exit 2; }

mkdir -p "$(dirname "$PERF_LOCK")" "$PERF_RUNS"
exec 9>"$PERF_LOCK"
if ! flock -n 9; then
  echo "waiting for the perf lock ($PERF_LOCK)" >&2
  flock 9
fi

docker ps --format '{{.Names}}' | grep -qx "$API_CONTAINER" || { echo "API not running (api.sh up)" >&2; exit 1; }
revision="$(docker inspect -f '{{index .Config.Labels "tikum-perf.revision"}}' "$API_CONTAINER")"
run_dir="$PERF_RUNS/$(date -u +%Y%m%dT%H%M%SZ)-${mode}${label:+-$label}"
mkdir -p "$run_dir"
echo "run dir: $run_dir"

if $seed; then
  "$PERF_DIR/seed.sh" --quiet | tee "$run_dir/seed.txt"
fi
if ! $keep_api; then
  "$PERF_DIR/api.sh" up "$revision" >/dev/null
fi
# Proxies and toxics exactly as stack.sh sets them.
"$PERF_DIR/stack.sh" proxy >/dev/null
curl -fsS "http://127.0.0.1:${PORT_TOXI_ADMIN}/proxies" >"$run_dir/proxies.json"

# Every seeded user, deleted and suspended ones too (the contract check asks as them).
perf_psql -At -F $'\t' -c "select p.id, u.email from profiles p join auth.users u on u.id = p.id" \
  | node "$PERF_DIR/tokens.mjs" 6 >"$PERF_HOME/tokens.json"

t0="$(perf_psql -At -c "select t0 from perf_seed.meta")"
key="$( (sha256sum "$PERF_DIR/seed.sql" "$PERF_DIR/fixtures.mjs" | cut -c1-64; echo "$t0 $revision") | sha256sum | cut -c1-16)"
fixtures="$PERF_HOME/fixtures/$key.json"
if [ ! -f "$fixtures" ]; then
  mkdir -p "$PERF_HOME/fixtures"
  node "$PERF_DIR/fixtures.mjs" "$fixtures.tmp"
  mv "$fixtures.tmp" "$fixtures"
fi

table_stats() {
  perf_psql -At -F $'\t' -c "select relname, n_tup_ins, n_tup_upd, n_tup_del, autovacuum_count, autoanalyze_count
    from pg_stat_user_tables where schemaname = 'public' order by relname"
}
table_stats >"$run_dir/tables-before.tsv"
record_host_state "$run_dir/host-before.txt"
cat >"$run_dir/meta.json" <<EOF
{"mode": "$mode", "rate": ${rate:-null}, "warmup_s": $warmup, "duration_s": $duration, "steps": "$steps",
 "endpoints": "$endpoints", "label": "$label", "api_revision": "$revision", "seed_t0": "$t0",
 "fixtures": "$fixtures", "k6": "$("$K6_BIN" version | head -1 | cut -d' ' -f2)",
 "latency_ms_each_way": $TOXI_LATENCY_MS, "harness_commit": "$(git -C "$REPO_DIR" rev-parse HEAD)",
 "harness_dirty": $([ -n "$(git -C "$REPO_DIR" status --porcelain -- api/perf)" ] && echo true || echo false),
 "loadavg_before": "$(cut -d' ' -f1-3 /proc/loadavg)", "started_at": "$(date -u +%FT%TZ)"}
EOF

vmstat -n 5 >"$run_dir/vmstat.log" &
vmstat_pid=$!
(while sleep 15; do date -u +%T; docker stats --no-stream --format '{{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}'; done) >"$run_dir/docker-stats.log" 2>&1 &
stats_pid=$!
trap 'kill $vmstat_pid $stats_pid 2>/dev/null || true' EXIT

started="$(date -u +%FT%TZ)"
if $contract; then
  # Starts after the warm-up, inside the measured window.
  (sleep "$((warmup + 15))"; node "$PERF_DIR/contract.mjs" check --no-seed --out "$run_dir/contract-under-load.txt") \
    >"$run_dir/contract.log" 2>&1 &
  contract_pid=$!
fi
FIXTURES="$fixtures" TOKENS="$PERF_HOME/tokens.json" BASE_URL="$API_URL" MODE="$mode" RATE="$rate" \
  WARMUP="$warmup" DURATION="$duration" STEPS="$steps" ENDPOINTS="$endpoints" OUT="$run_dir/summary.json" \
  "$K6_BIN" run --quiet --no-usage-report "$PERF_DIR/load.js" >"$run_dir/k6.log" 2>&1 || {
  echo "k6 failed, see $run_dir/k6.log" >&2
  tail -20 "$run_dir/k6.log" >&2
  exit 1
}
contract_status=0
if $contract; then
  wait "$contract_pid" || contract_status=$?
fi

record_host_state "$run_dir/host-after.txt"
table_stats >"$run_dir/tables-after.tsv"
docker logs --since "$started" "$API_CONTAINER" 2>&1 | grep -E ' 5[0-9]{2} [0-9]+ms|ERROR' >"$run_dir/api-5xx.log" || true
node "$PERF_DIR/report.mjs" run "$run_dir" | tee "$run_dir/report.md"
if $contract; then
  echo "contract under load: $([ "$contract_status" = 0 ] && echo PASS || echo "FAIL ($contract_status)"), see $run_dir/contract-under-load.txt"
  exit "$contract_status"
fi
