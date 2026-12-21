# Shared settings of the perf harness, sourced by the other scripts.
# Everything here is the isolated perf stack: never the production API
# (127.0.0.1:8080, the Funnel URL), the hosted project, or the shared local
# stack (project `tikum`, ports 54320–54329).
set -euo pipefail

PERF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$PERF_DIR/../.." && pwd)"

# Scratch state outside the repo: the generated supabase/ copy, the signing
# key, tool downloads and run directories.
PERF_HOME="${TIKUM_PERF_HOME:-$HOME/.cache/tikum-perf}"
PERF_RUNS="${TIKUM_PERF_RUNS:-$PERF_HOME/runs}"
PERF_LOCK="${TIKUM_PERF_LOCK:-$HOME/.cache/tikum-perf.lock}"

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
TOXI_LATENCY_MS="${TIKUM_PERF_LATENCY_MS:-2}"

API_CONTAINER=tikum-perf-api
API_PORT="${TIKUM_PERF_API_PORT:-18080}"
API_URL="http://127.0.0.1:${API_PORT}"

# What the API container sees: everything through the proxy.
INTERNAL_SUPABASE_URL="http://${TOXI_CONTAINER}:${TOXI_HTTP_PORT}"
INTERNAL_DATABASE_URL="postgresql://postgres:postgres@${TOXI_CONTAINER}:${TOXI_DB_PORT}/postgres"

K6_VERSION=v2.4.0
K6_SHA256=7bb415f59d81ad649a86f6da6b3e1bd2e4e64e84909deef13e9bca70608abccb
TOXI_VERSION=v2.13.0
TOXI_SHA256=9a7e2db359153772f26f9382adf5cd7305ee9d4cb2d4956922b5df38fe16c37e
TOXI_BIN="$PERF_HOME/bin/toxiproxy-server-${TOXI_VERSION}"
K6_BIN="${TIKUM_PERF_K6:-$HOME/.local/bin/k6}"

# Refuse the ports and hosts of production and the shared stack, whatever the
# environment overrides say.
case "$API_PORT" in 8080 | 3000 | 5432[0-9]) echo "refusing API port $API_PORT" >&2; exit 1 ;; esac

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
