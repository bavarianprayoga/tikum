# Shared settings of the perf harness, sourced by the other scripts.
# Everything here is the isolated perf stack: never the production API
# (127.0.0.1:8080, the Funnel URL), the hosted project, or the shared local
# stack (project `tikum`, ports 54320–54329).
set -euo pipefail

PERF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$PERF_DIR/../.." && pwd)"

# Scratch state outside the repo: the generated supabase/ copy, the signing
# key, tool downloads and run directories.
PERF_HOME="$HOME/.cache/tikum-perf"
PERF_RUNS="$PERF_HOME/runs"
PERF_LOCK="$HOME/.cache/tikum-perf.lock"

PROJECT_ID=tikum-perf
NETWORK="supabase_network_${PROJECT_ID}"
DB_CONTAINER="supabase_db_${PROJECT_ID}"
KONG_CONTAINER="supabase_kong_${PROJECT_ID}"

# The perf port block, 5532x (the shared stack has 5432x).
PORT_SHADOW=55320
PORT_API=55321
PORT_DB=55322
PORT_STUDIO=55323
PORT_MAIL=55324
PORT_TOXI_ADMIN=55325
PORT_ANALYTICS=55327
PORT_INSPECTOR=55328
PORT_POOLER=55329

TOXI_CONTAINER=tikum-perf-toxiproxy
TOXI_DB_PORT=15432   # inside the network: the API's DATABASE_URL
TOXI_HTTP_PORT=15433 # inside the network: the API's SUPABASE_URL
# One-way delay per direction; the session pooler in Singapore is ~4 ms a
# round trip from the server.
TOXI_LATENCY_MS=2

# Overridable only to run a second API container beside the measured one (a CPU
# profile, api.sh); its name must still start with tikum-perf.
API_CONTAINER="${TIKUM_PERF_API_CONTAINER:-tikum-perf-api}"
API_PORT="${TIKUM_PERF_API_PORT:-18080}"
API_URL="http://127.0.0.1:${API_PORT}"

# What the API container sees: everything through the proxy.
INTERNAL_SUPABASE_URL="http://${TOXI_CONTAINER}:${TOXI_HTTP_PORT}"
INTERNAL_DATABASE_URL="postgresql://postgres:postgres@${TOXI_CONTAINER}:${TOXI_DB_PORT}/postgres"

K6_VERSION=v2.4.0
TOXI_VERSION=v2.13.0
case "$(uname -m)" in
  aarch64)
    TOOLS_ARCH=arm64
    K6_SHA256=7bb415f59d81ad649a86f6da6b3e1bd2e4e64e84909deef13e9bca70608abccb
    TOXI_SHA256=9a7e2db359153772f26f9382adf5cd7305ee9d4cb2d4956922b5df38fe16c37e
    ;;
  x86_64)
    TOOLS_ARCH=amd64
    K6_SHA256=5a5ecf23529ccf93135bc7e5b0c1cd5126ecf5f2672e22eed1556a0ab74abb87
    TOXI_SHA256=bf529e8bb9a05cd293f45a3f1d0aa66ff9469680dcdca7e0ebeae21f1b83de89
    ;;
  *) echo "no pinned tools for $(uname -m)" >&2; exit 1 ;;
esac
TOXI_BIN="$PERF_HOME/bin/toxiproxy-server-${TOXI_VERSION}"
K6_BIN="$HOME/.local/bin/k6"

# Refuse the ports and hosts of production and the shared stack, whatever the
# environment overrides say.
case "$API_PORT" in 8080 | 3000 | 5432[0-9]) echo "refusing API port $API_PORT" >&2; exit 1 ;; esac
case "$API_CONTAINER" in tikum-perf*) ;; *) echo "refusing API container $API_CONTAINER" >&2; exit 1 ;; esac

# Resource caps (README § Safety). Everything perf-related together, k6 and
# the contract check included, gets at most 2.5 of the 4 CPUs and 4 GiB, so
# production keeps at least 1.5 cores whatever a run does. The API gets a
# whole core, as production's single event loop does. Kong gets more than its
# average use: its workers wake together, and under a 0.15 quota they used it
# up in a burst and stalled for the rest of the 100 ms period.
# Each entry: container, CPUs, memory (also the memory+swap limit: no swap).
PERF_CAPS=(
  "$API_CONTAINER 1.0 1g"
  "supabase_db_${PROJECT_ID} 0.7 1g"
  "supabase_kong_${PROJECT_ID} 0.3 384m"
  "supabase_storage_${PROJECT_ID} 0.15 384m"
  "supabase_auth_${PROJECT_ID} 0.05 128m"
  "$TOXI_CONTAINER 0.1 128m"
)
# k6 and the contract check run in transient systemd scopes (run_capped).
K6_CPU_QUOTA=15%
K6_MEMORY_MAX=768M
CONTRACT_CPU_QUOTA=5%
CONTRACT_MEMORY_MAX=256M

# The watchdog's limits for the whole host (README § Safety).
PROD_CONTAINER=tikum-api-1
# TIKUM_PERF_CI=1: a CI runner (README § CI), where production doesn't run.
# Only the guards that protect production are off: its container's health in
# the watchdog, its journal check after a run and the 02:45–03:30 WIB window.
# The caps, the rate ceiling and the host limits stay. Refused on a host
# where production's container exists.
PERF_CI=false
if [ "${TIKUM_PERF_CI:-}" = 1 ]; then
  if docker container inspect "$PROD_CONTAINER" >/dev/null 2>&1; then
    echo "TIKUM_PERF_CI=1 on a host that runs $PROD_CONTAINER: refusing" >&2
    exit 1
  fi
  PERF_CI=true
fi
# TIKUM_PERF_NO_CAPS=1: containers without the caps, for a CI job that only
# runs the contract check. It compares answers, not times, and seeds faster.
# Refused outside CI mode, where the caps protect production.
PERF_NO_CAPS=false
if [ "${TIKUM_PERF_NO_CAPS:-}" = 1 ]; then
  $PERF_CI || { echo "TIKUM_PERF_NO_CAPS=1 without TIKUM_PERF_CI=1: refusing" >&2; exit 1; }
  PERF_NO_CAPS=true
fi
WATCH_MEM_AVAILABLE_MIN_KB="${TIKUM_PERF_WATCH_MEM_MIN_KB:-$((8 * 1024 * 1024))}"
WATCH_LOAD1_MAX=6
WATCH_PSI_SOME_AVG10_MAX=10
# A run doesn't start while the host is already busier than this.
START_LOAD1_MAX=3

# `docker run` flags of one capped container.
cap_flags() {
  local entry name cpus mem
  if $PERF_NO_CAPS; then return; fi
  for entry in "${PERF_CAPS[@]}"; do
    read -r name cpus mem <<<"$entry"
    if [ "$name" = "$1" ]; then
      echo "--cpus $cpus --memory $mem --memory-swap $mem"
      return
    fi
  done
  echo "no caps for $1" >&2
  exit 1
}

# Applies the caps to every perf container that exists (docker update keeps
# them across restarts; stack.sh and api.sh set them again on re-creation).
# Only tikum-perf* and *_tikum-perf containers, never anything else.
apply_caps() {
  local entry name cpus mem
  if $PERF_NO_CAPS; then return; fi
  for entry in "${PERF_CAPS[@]}"; do
    read -r name cpus mem <<<"$entry"
    case "$name" in tikum-perf* | *_tikum-perf) ;; *) echo "refusing to cap $name" >&2; exit 1 ;; esac
    docker container inspect "$name" >/dev/null 2>&1 || continue
    docker update --cpus "$cpus" --memory "$mem" --memory-swap "$mem" "$name" >/dev/null
  done
}

# The caps as Docker holds them, as one JSON object: {name: {cpus, memory_mib, memory_swap_mib}}.
caps_json() {
  local entry name names=()
  for entry in "${PERF_CAPS[@]}"; do
    read -r name _ <<<"$entry"
    docker container inspect "$name" >/dev/null 2>&1 && names+=("$name")
  done
  docker inspect "${names[@]}" | node -e 'let s = ""; process.stdin.on("data", (d) => (s += d)).on("end", () => {
    const out = {};
    for (const c of JSON.parse(s)) out[c.Name.slice(1)] = { cpus: c.HostConfig.NanoCpus / 1e9, memory_mib: c.HostConfig.Memory / 1048576, memory_swap_mib: c.HostConfig.MemorySwap / 1048576 };
    process.stdout.write(JSON.stringify(out));
  })'
}

# Each perf container's cgroup CPU throttling and memory peak, one line each:
# name nr_periods nr_throttled throttled_usec usage_usec memory.peak
container_cgroup_stats() {
  local entry name id cg
  for entry in "${PERF_CAPS[@]}"; do
    read -r name _ <<<"$entry"
    id="$(docker inspect -f '{{.Id}}' "$name" 2>/dev/null)" || continue
    cg="/sys/fs/cgroup/system.slice/docker-$id.scope"
    [ -d "$cg" ] || continue
    echo "$name $(awk '/^(nr_periods|nr_throttled|throttled_usec|usage_usec) / { printf "%s=%s ", $1, $2 }' "$cg/cpu.stat")memory.peak=$(cat "$cg/memory.peak" 2>/dev/null || echo -)"
  done
}

# Waits for the perf lock and holds it until the script ends, on fd 9.
take_perf_lock() {
  mkdir -p "$(dirname "$PERF_LOCK")" "$PERF_RUNS"
  exec 9>"$PERF_LOCK"
  if ! flock -n 9; then
    echo "waiting for the perf lock ($PERF_LOCK)" >&2
    flock 9
  fi
}

# Runs a command in its own transient systemd scope under the user manager,
# with a memory and CPU cap, no swap and lower priority, in the foreground:
#   run_capped <unit> <MemoryMax> <CPUQuota> command...
run_capped() {
  local unit="$1" mem="$2" cpu="$3"
  shift 3
  systemd-run --user --scope --quiet --collect --unit="$unit" \
    -p MemoryMax="$mem" -p MemorySwapMax=0 -p CPUQuota="$cpu" -p TasksMax=256 \
    nice -n 10 "$@"
}

# The cgroup limits of a running scope, as the kernel applies them.
scope_limits() {
  local cg
  cg="$(systemctl --user show -P ControlGroup "$1")"
  [ -n "$cg" ] || return 1
  echo "cgroup $cg"
  for f in memory.max memory.swap.max cpu.max pids.max; do
    echo "$f $(cat "/sys/fs/cgroup$cg/$f")"
  done
}

# One look at the host. Prints the reason and returns 1 when a limit is crossed.
host_guard_check() {
  local avail load1 psi health
  avail="$(awk '/^MemAvailable:/ { print $2 }' /proc/meminfo)"
  load1="$(cut -d' ' -f1 /proc/loadavg)"
  psi="$(awk '/^some/ { sub("avg10=", "", $2); print $2 }' /proc/pressure/memory)"
  $PERF_CI || health="$(docker inspect -f '{{.State.Health.Status}}' "$PROD_CONTAINER" 2>&1 || true)"
  if [ "$avail" -lt "$WATCH_MEM_AVAILABLE_MIN_KB" ]; then
    echo "MemAvailable $((avail / 1024)) MiB < $((WATCH_MEM_AVAILABLE_MIN_KB / 1024)) MiB"
    return 1
  fi
  if awk -v v="$load1" -v max="$WATCH_LOAD1_MAX" 'BEGIN { exit !(v > max) }'; then
    echo "load average $load1 > $WATCH_LOAD1_MAX"
    return 1
  fi
  if awk -v v="$psi" -v max="$WATCH_PSI_SOME_AVG10_MAX" 'BEGIN { exit !(v > max) }'; then
    echo "memory pressure some avg10 $psi > $WATCH_PSI_SOME_AVG10_MAX"
    return 1
  fi
  if ! $PERF_CI && [ "$health" != healthy ]; then
    echo "$PROD_CONTAINER health is '$health'"
    return 1
  fi
}

# Runs until killed or tripped, checking the host every second. On a breach it
# kills every process of the given scopes at once and writes the reason to
# <run dir>/INVALID:  watchdog <run dir> <unit>...
watchdog() {
  local run_dir="$1" reason unit
  shift
  while sleep 1; do
    if ! reason="$(host_guard_check)"; then
      for unit in "$@"; do systemctl --user kill --signal=SIGKILL "$unit" 2>/dev/null || true; done
      echo "$(date -u +%FT%TZ) $reason" >>"$run_dir/INVALID"
      echo "watchdog: $reason: k6 killed, run INVALID" >&2
      return 1
    fi
  done
}

# Production's log since a local time: DNS failures, failed health checks and
# errors. Prints the lines; returns 1 when there are any.
prod_log_check() {
  local lines
  lines="$(journalctl -q --no-pager CONTAINER_NAME="$PROD_CONTAINER" --since "$1" | grep -E 'ENOTFOUND|Health check failed|ERROR' || true)"
  [ -z "$lines" ] && return 0
  echo "$lines"
  return 1
}

# The storage-orphans job runs on production at 03:00 WIB.
in_quiet_window() {
  local hm
  hm="$(TZ=Asia/Jakarta date +%H%M)"
  [ "$((10#$hm))" -ge 245 ] && [ "$((10#$hm))" -le 330 ]
}

supabase_cli() {
  (cd "$REPO_DIR" && pnpm exec supabase --workdir "$PERF_HOME" "$@")
}

# psql inside the perf database container (the host has no psql).
perf_psql() {
  docker exec -i -e PGOPTIONS='-c client_min_messages=warning' "$DB_CONTAINER" \
    psql -X -q -v ON_ERROR_STOP=1 -U postgres -d postgres "$@"
}

# The machine's state before a run: a noisy neighbour shows up in the results.
record_host_state() {
  local out="$1"
  {
    echo "# $(date -u +%FT%TZ)"
    echo "## uptime"; uptime
    echo "## /proc/loadavg"; cat /proc/loadavg
    echo "## free -m"; free -m
    echo "## docker stats --no-stream"
    docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.NetIO}}\t{{.BlockIO}}'
  } >"$out" 2>&1
}
