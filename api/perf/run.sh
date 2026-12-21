#!/usr/bin/env bash
# One load-test run against the API container on the perf stack, under the
# perf lock, from a fresh seed and a fresh API process.
#
#   run.sh isolated [--rate 15] [--rates home:6,…] [--requests N | --duration 60] [--warmup 30] [--endpoints a,b]
#   run.sh mixed    [--rate N]  [--warmup 45] [--duration 180] [--contract]
#   run.sh steps    [--steps 10,20,40,60,80] [--warmup 45] [--duration 60]
#   common:         [--label name] [--no-seed] [--keep-api]
#
# Safety (README § Safety): no rate above 120 req/s; k6 and the contract check
# run in capped systemd scopes and the perf containers are capped; a watchdog
# kills k6 and marks the run INVALID when the host runs short; production's log
# is checked after every run (not with TIKUM_PERF_CI=1, README § CI). Exit
# codes: 0 done, 1 error, 3 INVALID (the watchdog tripped or k6 was
# OOM-killed), 4 production logged a problem during the run (stop the
# campaign), contract under load: its status.
#
# --contract runs `contract.mjs check` during the measured window of a mixed
# run (contract under load). Results go to $PERF_RUNS/<time>-<mode>-<label>/:
# summary.json (k6), report.md, meta.json, host state before and after,
# vmstat and docker stats samples, table write counts, API 5xx lines.
source "$(dirname "$0")/lib.sh"

mode="${1:-}"; shift || true
rate="" rates="" requests="" warmup="" duration="" steps="" endpoints="" label="" seed=true keep_api=false contract=false
while [ $# -gt 0 ]; do
  case "$1" in
    --rate) rate="$2"; shift ;;
    --rates) rates="$2"; shift ;;
    --requests) requests="$2"; shift ;;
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
  steps) steps="${steps:-10,20,40,60,80}"; rate="${steps%%,*}"; warmup="${warmup:-45}"; duration="${duration:-60}" ;;
  *) echo "usage: $0 isolated|mixed|steps [options]" >&2; exit 2 ;;
esac
$contract && [ "$mode" != mixed ] && { echo "--contract needs mixed" >&2; exit 2; }
[ -n "$rates$requests" ] && [ "$mode" != isolated ] && { echo "--rates and --requests need isolated" >&2; exit 2; }
# The rate ceiling; load.js refuses it too.
per_endpoint="$(tr ',' '\n' <<<"$rates" | cut -s -d: -f2 | tr '\n' ' ')"
for r in $rate ${steps//,/ } $per_endpoint; do
  [[ "$r" =~ ^[0-9]+$ ]] && [ "$r" -ge 1 ] && [ "$r" -le 120 ] || { echo "rate $r outside 1–120 req/s" >&2; exit 2; }
done

mkdir -p "$(dirname "$PERF_LOCK")" "$PERF_RUNS"
exec 9>"$PERF_LOCK"
if ! flock -n 9; then
  echo "waiting for the perf lock ($PERF_LOCK)" >&2
  flock 9
fi

docker ps --format '{{.Names}}' | grep -qx "$API_CONTAINER" || { echo "API not running (api.sh up)" >&2; exit 1; }
! $PERF_CI && in_quiet_window && { echo "02:45–03:30 WIB: production's storage-orphans job, no runs" >&2; exit 1; }
if ! reason="$(host_guard_check)"; then echo "host not ready: $reason" >&2; exit 1; fi
# On a CI runner the only load is the job's own previous step (an image build,
# the run before): wait up to 3 min for it to settle instead of refusing.
if $PERF_CI; then
  for _ in $(seq 36); do
    awk -v v="$(cut -d' ' -f1 /proc/loadavg)" -v max="$START_LOAD1_MAX" 'BEGIN { exit !(v > max) }' || break
    sleep 5
  done
fi
if awk -v v="$(cut -d' ' -f1 /proc/loadavg)" -v max="$START_LOAD1_MAX" 'BEGIN { exit !(v > max) }'; then
  echo "load average $(cut -d' ' -f1 /proc/loadavg) > $START_LOAD1_MAX: something else is busy, not starting" >&2
  exit 1
fi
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
apply_caps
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
container_cgroup_stats >"$run_dir/cgroups-before.txt"
run_id="$(basename "$run_dir" | tr -c 'A-Za-z0-9\n' -)"
k6_unit="tikum-perf-k6-$run_id.scope"
contract_unit="tikum-perf-contract-$run_id.scope"
cat >"$run_dir/meta.json" <<EOF
{"mode": "$mode", "rate": ${rate:-null}, "warmup_s": $warmup, "duration_s": $duration, "steps": "$steps",
 "endpoints": "$endpoints", "rates": "$rates", "requests_per_endpoint": ${requests:-null}, "label": "$label", "api_revision": "$revision", "seed_t0": "$t0",
 "fixtures": "$fixtures", "k6": "$("$K6_BIN" version | head -1 | cut -d' ' -f2)",
 "latency_ms_each_way": $TOXI_LATENCY_MS, "harness_commit": "$(git -C "$REPO_DIR" rev-parse HEAD)",
 "harness_dirty": $([ -n "$(git -C "$REPO_DIR" status --porcelain -- api/perf)" ] && echo true || echo false),
 "loadavg_before": "$(cut -d' ' -f1-3 /proc/loadavg)", "started_at": "$(date -u +%FT%TZ)",
 "caps": {"containers": $(caps_json),
   "k6_scope": {"unit": "$k6_unit", "MemoryMax": "$K6_MEMORY_MAX", "MemorySwapMax": "0", "CPUQuota": "$K6_CPU_QUOTA", "nice": 10},
   "contract_scope": {"unit": "$contract_unit", "MemoryMax": "$CONTRACT_MEMORY_MAX", "MemorySwapMax": "0", "CPUQuota": "$CONTRACT_CPU_QUOTA", "nice": 10}},
 "watchdog": {"mem_available_min_mib": $((WATCH_MEM_AVAILABLE_MIN_KB / 1024)), "load1_max": $WATCH_LOAD1_MAX,
   "psi_memory_some_avg10_max": $WATCH_PSI_SOME_AVG10_MAX, "prod_container": $($PERF_CI && echo null || echo "\"$PROD_CONTAINER\"")},
 "ci": $PERF_CI}
EOF

vmstat -n 5 >"$run_dir/vmstat.log" 9>&- &
vmstat_pid=$!
(while sleep 15; do date -u +%T; docker stats --no-stream --format '{{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}'; done) >"$run_dir/docker-stats.log" 2>&1 9>&- &
stats_pid=$!
# The perf API's connections, every second: they reach Postgres through the
# proxy, the app pool (max 10) and pg-boss's alike; pg-boss's are told apart
# by their last statement.
proxy_ip="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$TOXI_CONTAINER")"
printf '%s\n' "\\pset footer off" "\\pset tuples_only on" \
  "select to_char(clock_timestamp() at time zone 'UTC', 'HH24:MI:SS') as t,
     count(*) filter (where query not ilike '%pgboss%') as app,
     count(*) filter (where query not ilike '%pgboss%' and state = 'active') as app_active,
     count(*) filter (where query not ilike '%pgboss%' and state like 'idle in%') as app_idle_in_tx,
     count(*) filter (where query not ilike '%pgboss%' and wait_event_type = 'Lock') as app_lock_wait,
     count(*) filter (where query ilike '%pgboss%') as boss
   from pg_stat_activity where client_addr = '$proxy_ip' and backend_type = 'client backend' \\watch 1" \
  | docker exec -i -e PGAPPNAME=tikum-perf-activity "$DB_CONTAINER" psql -X -q -A -F $'\t' -U postgres -d postgres \
    >"$run_dir/pg-activity.tsv" 2>&1 9>&- &
activity_pid=$!
# Ends the sampler's backend, so the psql inside the container exits too.
stop_activity() {
  perf_psql -At -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name = 'tikum-perf-activity'" >/dev/null 2>&1 || true
}
# k6's own cgroup, every 2 s: memory and CPU throttling.
(while sleep 2; do
  cg="$(systemctl --user show -P ControlGroup "$k6_unit" 2>/dev/null)"
  [ -n "$cg" ] && [ -d "/sys/fs/cgroup$cg" ] || continue
  echo "$(date -u +%T) memory.current=$(cat "/sys/fs/cgroup$cg/memory.current") memory.peak=$(cat "/sys/fs/cgroup$cg/memory.peak") $(awk '/^(usage_usec|nr_throttled|throttled_usec) / { printf "%s=%s ", $1, $2 }' "/sys/fs/cgroup$cg/cpu.stat")"
done) >"$run_dir/k6-cgroup.log" 2>&1 9>&- &
k6stats_pid=$!
watchdog_pid=""
trap 'stop_activity; kill $vmstat_pid $stats_pid $activity_pid $k6stats_pid $watchdog_pid 2>/dev/null || true' EXIT

started="$(date -u +%FT%TZ)"
started_local="$(date '+%F %T')"
watchdog "$run_dir" "$k6_unit" "$contract_unit" 9>&- &
watchdog_pid=$!
if $contract; then
  # Starts after the warm-up, inside the measured window.
  (sleep "$((warmup + 15))"
    run_capped "$contract_unit" "$CONTRACT_MEMORY_MAX" "$CONTRACT_CPU_QUOTA" \
      node "$PERF_DIR/contract.mjs" check --no-seed --out "$run_dir/contract-under-load.txt") \
    >"$run_dir/contract.log" 2>&1 9>&- &
  contract_pid=$!
fi
FIXTURES="$fixtures" TOKENS="$PERF_HOME/tokens.json" BASE_URL="$API_URL" MODE="$mode" RATE="$rate" \
  WARMUP="$warmup" DURATION="$duration" STEPS="$steps" ENDPOINTS="$endpoints" RATES="$rates" REQUESTS="$requests" \
  OUT="$run_dir/summary.json" \
  run_capped "$k6_unit" "$K6_MEMORY_MAX" "$K6_CPU_QUOTA" \
  "$K6_BIN" run --quiet --no-usage-report "$PERF_DIR/load.js" >"$run_dir/k6.log" 2>&1 &
k6_pid=$!
# The scope's limits as the kernel holds them, once it exists.
for _ in $(seq 50); do scope_limits "$k6_unit" >"$run_dir/k6-scope.txt" 2>/dev/null && break; sleep 0.1; done

# pg_stat_statements over each measured window: reset 1 s after it starts,
# read 1 s before it ends. load.js prints the windows from setup().
(schedule=""
  for _ in $(seq 600); do
    schedule="$(grep -o 'PERF_SCHEDULE {.*}' "$run_dir/k6.log" | head -1 | cut -d' ' -f2- | sed 's/\\"/"/g' || true)"
    [ -n "$schedule" ] && break
    kill -0 "$k6_pid" 2>/dev/null || exit 0
    sleep 0.5
  done
  [ -n "$schedule" ] || exit 0
  mkdir -p "$run_dir/pgss"
  node -e 'const s = JSON.parse(process.argv[1]); for (const [n, a, b] of s.windows) console.log(n, s.t0 + (a + 1) * 1000, s.t0 + (b - 1) * 1000);' "$schedule" |
    while read -r name reset_at read_at; do
      sleep "$(awk -v t="$reset_at" -v now="$(date +%s%3N)" 'BEGIN { d = (t - now) / 1000; print (d > 0 ? d : 0) }')"
      kill -0 "$k6_pid" 2>/dev/null || exit 0
      # </dev/null: docker exec -i would read the rest of the schedule.
      perf_psql -At -c "select pg_stat_statements_reset()" </dev/null >/dev/null
      sleep "$(awk -v t="$read_at" -v now="$(date +%s%3N)" 'BEGIN { d = (t - now) / 1000; print (d > 0 ? d : 0) }')"
      kill -0 "$k6_pid" 2>/dev/null || exit 0
      perf_psql -At -F $'\t' -c "select queryid, calls, round(total_exec_time::numeric, 3), round(mean_exec_time::numeric, 3),
          round(max_exec_time::numeric, 3), rows, shared_blks_hit, shared_blks_read, temp_blks_written,
          left(regexp_replace(query, '\s+', ' ', 'g'), 400)
        from pg_stat_statements where dbid = (select oid from pg_database where datname = 'postgres')
        order by total_exec_time desc" </dev/null >"$run_dir/pgss/$name.tsv"
    done) >"$run_dir/pgss.log" 2>&1 9>&- &

k6_status=0
wait "$k6_pid" || k6_status=$?
kill "$watchdog_pid" 2>/dev/null || true
wait "$watchdog_pid" 2>/dev/null || true
contract_status=0
if $contract; then
  wait "$contract_pid" || contract_status=$?
fi

stop_activity
container_cgroup_stats >"$run_dir/cgroups-after.txt"
record_host_state "$run_dir/host-after.txt"

# Production's log over the run: any DNS failure, failed health check or error
# stops the campaign.
prod_status=0
if $PERF_CI; then
  echo "skipped: TIKUM_PERF_CI=1, no production on this host" >"$run_dir/prod-log-check.txt"
else
  prod_log_check "$started_local" >"$run_dir/prod-log-check.txt" || prod_status=$?
fi

outcome=ok
if [ -s "$run_dir/INVALID" ]; then
  outcome=invalid
elif [ "$k6_status" = 99 ]; then
  # A saturation threshold aborted the run (load.js); the summary still holds.
  outcome=saturated
elif [ "$k6_status" = 137 ]; then
  echo "k6 was killed (memory cap $K6_MEMORY_MAX?): $(journalctl --user -q --no-pager -u "$k6_unit" | tail -3)" >"$run_dir/INVALID"
  outcome=invalid
elif [ "$k6_status" != 0 ]; then
  outcome=error
fi
node -e 'const fs = require("node:fs"); const [f, o, k, p] = process.argv.slice(1); const m = JSON.parse(fs.readFileSync(f, "utf8"));
  Object.assign(m, { outcome: o, k6_exit: Number(k), prod_log_clean: p === "0", ended_at: new Date().toISOString() });
  fs.writeFileSync(f, JSON.stringify(m, null, 1) + "\n");' "$run_dir/meta.json" "$outcome" "$k6_status" "$prod_status"

if [ "$prod_status" != 0 ]; then
  echo "PRODUCTION LOGGED PROBLEMS during the run: stop the campaign. See $run_dir/prod-log-check.txt" >&2
  head -20 "$run_dir/prod-log-check.txt" >&2
  exit 4
fi
if [ "$outcome" = invalid ]; then
  echo "run INVALID: $(cat "$run_dir/INVALID")" >&2
  exit 3
fi
if [ "$outcome" = error ]; then
  echo "k6 failed ($k6_status), see $run_dir/k6.log" >&2
  tail -20 "$run_dir/k6.log" >&2
  exit 1
fi
[ "$outcome" = saturated ] && echo "a saturation threshold aborted the run (k6 exit 99)" >&2

table_stats >"$run_dir/tables-after.tsv"
docker logs --since "$started" "$API_CONTAINER" 2>&1 | grep -E ' 5[0-9]{2} [0-9]+ms|ERROR' >"$run_dir/api-5xx.log" || true
node "$PERF_DIR/report.mjs" run "$run_dir" | tee "$run_dir/report.md"
if $contract; then
  echo "contract under load: $([ "$contract_status" = 0 ] && echo PASS || echo "FAIL ($contract_status)"), see $run_dir/contract-under-load.txt"
  exit "$contract_status"
fi
