#!/usr/bin/env bash
# The isolated perf stack: a second local Supabase project (`tikum-perf`,
# ports 5532x) generated from a scratch copy of supabase/, and a toxiproxy
# between the API and it.
#
#   stack.sh up       start from nothing (or reuse what is already running)
#   stack.sh proxy    (re)create the proxies and their latency toxics
#   stack.sh caps     apply the CPU and memory caps (lib.sh) to the perf containers
#   stack.sh status   what is running
#   stack.sh down     stop the API, the proxy and the project; delete its data
#
# CI can run the same script on its own runner: everything lives under
# $TIKUM_PERF_HOME and the 5532x ports.
source "$(dirname "$0")/lib.sh"

generate_workdir() {
  local dir="$PERF_HOME/supabase"
  rm -rf "$dir"
  mkdir -p "$dir"
  cp -r "$REPO_DIR/supabase/migrations" "$dir/migrations"
  # The repo's config with the perf overrides. Each replacement must match
  # exactly once, so a changed config fails here instead of starting a
  # half-overridden project on the shared ports.
  node - "$REPO_DIR/supabase/config.jsonc" "$dir/config.jsonc" <<EOF
const fs = require('node:fs');
const [src, dst] = process.argv.slice(2);
let text = fs.readFileSync(src, 'utf8');
const swaps = [
  ['"project_id": "tikum"', '"project_id": "${PROJECT_ID}"'],
  ['"port": 54321', '"port": ${PORT_API}'],
  ['"port": 54322', '"port": ${PORT_DB}'],
  ['"shadow_port": 54320', '"shadow_port": ${PORT_SHADOW}'],
  ['"port": 54323', '"port": ${PORT_STUDIO}'],
  ['"port": 54324', '"port": ${PORT_MAIL}'],
  ['"port": 54327', '"port": ${PORT_ANALYTICS}'],
  ['"port": 54329', '"port": ${PORT_POOLER}'],
  ['"inspector_port": 8083', '"inspector_port": ${PORT_INSPECTOR}'],
  // The perf data comes from api/perf/seed.sql, not the sample seed.
  ['"enabled": true,\n      // Specifies an ordered list of seed files', '"enabled": false,\n      // Specifies an ordered list of seed files'],
  // Tokens name the issuer the API derives from its SUPABASE_URL, which
  // points at the proxy.
  ['// "jwt_issuer": "",', '"jwt_issuer": "${INTERNAL_SUPABASE_URL}/auth/v1",'],
];
for (const [from, to] of swaps) {
  const n = text.split(from).length - 1;
  if (n !== 1) { console.error('config.jsonc: expected one ' + JSON.stringify(from) + ', found ' + n); process.exit(1); }
  text = text.replace(from, to);
}
fs.writeFileSync(dst, text);
EOF
  # A throwaway ES256 signing key, as the CI db job makes.
  echo '[]' >"$dir/signing_keys.json"
  supabase_cli gen signing-key --algorithm ES256 --append >/dev/null
  chmod 600 "$dir/signing_keys.json"
}

start_supabase() {
  if docker ps --format '{{.Names}}' | grep -qx "$DB_CONTAINER"; then
    echo "perf Supabase already running"
    return
  fi
  generate_workdir
  # On a CI runner, the db job's snapshot of the migrated database (perf.yml).
  # That project's seed.sql has no rows either. With a volume in place the CLI
  # applies nothing.
  if $PERF_CI && [ -f ~/supabase-db.tar.zst ]; then
    docker volume create --label "com.supabase.cli.project=$PROJECT_ID" "$DB_CONTAINER" >/dev/null
    zstd -dc ~/supabase-db.tar.zst | sudo tar --numeric-owner -xpf - -C "/var/lib/docker/volumes/$DB_CONTAINER/_data"
  fi
  # Only what the API needs, as in CI: Postgres, Auth (JWKS), Storage, Kong.
  supabase_cli start -x realtime,imgproxy,mailpit,postgrest,postgres-meta,studio,edge-runtime,logflare,vector,supavisor
}

write_env() {
  local status secret
  status="$(supabase_cli status -o env 2>/dev/null)"
  secret="$(sed -n 's/^SECRET_KEY="\(.*\)"$/\1/p' <<<"$status")"
  [ -n "$secret" ] || { echo "no SECRET_KEY in supabase status" >&2; exit 1; }
  # The API container's environment (docker --env-file: no quotes).
  cat >"$PERF_HOME/api.env" <<EOF
PORT=3000
DATABASE_URL=${INTERNAL_DATABASE_URL}
SUPABASE_URL=${INTERNAL_SUPABASE_URL}
SUPABASE_SECRET_KEY=${secret}
GOOGLE_MAPS_API_KEY=unused-in-perf
FIREBASE_SERVICE_ACCOUNT=unused-in-perf
EOF
  chmod 600 "$PERF_HOME/api.env"
}

start_proxy() {
  "$PERF_DIR/tools.sh" >/dev/null
  if ! docker ps --format '{{.Names}}' | grep -qx "$TOXI_CONTAINER"; then
    docker rm -f "$TOXI_CONTAINER" >/dev/null 2>&1 || true
    # The checksum-verified release binary, in the slim Node image the API
    # build already pulls (it only needs glibc).
    # shellcheck disable=SC2046 # cap_flags is a list of flags
    docker run -d --name "$TOXI_CONTAINER" --network "$NETWORK" $(cap_flags "$TOXI_CONTAINER") \
      -p "127.0.0.1:${PORT_TOXI_ADMIN}:8474" \
      -v "$TOXI_BIN:/usr/local/bin/toxiproxy-server:ro" \
      --log-driver local --user node \
      node:24-trixie-slim toxiproxy-server -host 0.0.0.0 -port 8474 >/dev/null
  fi
  local admin="http://127.0.0.1:${PORT_TOXI_ADMIN}"
  for _ in $(seq 50); do curl -fs "$admin/version" >/dev/null && break; sleep 0.2; done
  # Recreated every time, so the toxics are exactly these.
  curl -fsS -X POST "$admin/reset" >/dev/null
  for p in postgres supabase; do curl -fs -X DELETE "$admin/proxies/$p" >/dev/null || true; done
  curl -fsS -X POST "$admin/proxies" -d "{\"name\":\"postgres\",\"listen\":\"0.0.0.0:${TOXI_DB_PORT}\",\"upstream\":\"${DB_CONTAINER}:5432\"}" >/dev/null
  curl -fsS -X POST "$admin/proxies" -d "{\"name\":\"supabase\",\"listen\":\"0.0.0.0:${TOXI_HTTP_PORT}\",\"upstream\":\"${KONG_CONTAINER}:8000\"}" >/dev/null
  for p in postgres supabase; do
    for dir in upstream downstream; do
      curl -fsS -X POST "$admin/proxies/$p/toxics" \
        -d "{\"name\":\"latency_${dir}\",\"type\":\"latency\",\"stream\":\"${dir}\",\"toxicity\":1,\"attributes\":{\"latency\":${TOXI_LATENCY_MS},\"jitter\":0}}" >/dev/null
    done
  done
  echo "toxiproxy: +${TOXI_LATENCY_MS} ms each way on postgres (:${TOXI_DB_PORT}) and supabase (:${TOXI_HTTP_PORT})"
}

case "${1:-}" in
  up)
    mkdir -p "$PERF_HOME"
    start_supabase
    # The Supabase CLI re-creates its containers without caps.
    apply_caps
    write_env
    start_proxy
    "$0" status
    ;;
  proxy) start_proxy ;;
  caps) apply_caps; caps_json; echo ;;
  status)
    docker ps --filter "name=${PROJECT_ID}" --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
    curl -fs "http://127.0.0.1:${PORT_TOXI_ADMIN}/proxies" | node -e '
      let s = ""; process.stdin.on("data", (d) => (s += d)).on("end", () => {
        for (const p of Object.values(JSON.parse(s)))
          console.log(`proxy ${p.name} ${p.listen} -> ${p.upstream} toxics: ${p.toxics.map((t) => `${t.stream} ${t.attributes.latency}ms`).join(", ")}`);
      });' || echo "toxiproxy not running"
    ;;
  down)
    docker rm -f "$API_CONTAINER" "$TOXI_CONTAINER" >/dev/null 2>&1 || true
    if [ -d "$PERF_HOME/supabase" ]; then supabase_cli stop --no-backup; fi
    rm -rf "$PERF_HOME/supabase" "$PERF_HOME/api.env"
    ;;
  *) echo "usage: $0 up|proxy|status|down" >&2; exit 2 ;;
esac
