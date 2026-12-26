#!/usr/bin/env bash
# Builds the production image of a commit and runs it against the perf stack.
#
#   api.sh build [ref]  build tikum-api:perf-<sha> (default HEAD); needs no stack
#   api.sh up [ref]   build it unless it exists, run it on
#                     127.0.0.1:$API_PORT, wait until healthy
#   api.sh down       stop and remove the API container
#   api.sh logs       the container's logs
#
# The container runs with its caps from lib.sh (README § Safety). With
# TIKUM_PERF_PROF_DIR set, Node writes a CPU profile there when the container
# stops (`--cpu-prof`); use it with TIKUM_PERF_API_CONTAINER/_PORT for a second
# container beside the measured one.
#
# The image is built from `git archive <ref>`, so it is exactly that commit
# whatever the worktree holds; measuring another commit is one argument.
source "$(dirname "$0")/lib.sh"

# Sets sha and image.
build() {
  local ctx
  sha="$(git -C "$REPO_DIR" rev-parse --verify "${1}^{commit}")"
  image="tikum-api:perf-${sha:0:12}"
  if ! docker image inspect "$image" >/dev/null 2>&1; then
    ctx="$(mktemp -d)"
    trap 'rm -rf "$ctx"' RETURN
    git -C "$REPO_DIR" archive "$sha" | tar -x -C "$ctx"
    docker build -q -f "$ctx/api/Dockerfile" -t "$image" \
      --label "org.opencontainers.image.revision=$sha" "$ctx" >/dev/null
    echo "built $image"
  fi
}

up() {
  local sha image
  [ -f "$PERF_HOME/api.env" ] || { echo "no $PERF_HOME/api.env: run stack.sh up first" >&2; exit 1; }
  build "$1"
  docker rm -f "$API_CONTAINER" >/dev/null 2>&1 || true
  # Same settings as compose.yaml, except the env file (the perf stack's,
  # through the proxy) and the port.
  local prof=()
  if [ -n "${TIKUM_PERF_PROF_DIR:-}" ]; then
    prof=(-v "$TIKUM_PERF_PROF_DIR:/prof" -e "NODE_OPTIONS=--cpu-prof --cpu-prof-dir=/prof")
  fi
  # shellcheck disable=SC2046 # cap_flags is a list of flags
  docker run -d --name "$API_CONTAINER" --network "$NETWORK" $(cap_flags "$API_CONTAINER") "${prof[@]}" \
    -p "127.0.0.1:${API_PORT}:3000" --env-file "$PERF_HOME/api.env" \
    --stop-timeout 40 --log-driver local --log-opt max-size=200m \
    --label "tikum-perf.revision=$sha" "$image" >/dev/null
  for _ in $(seq 120); do
    if [ "$(docker inspect -f '{{.State.Health.Status}}' "$API_CONTAINER" 2>/dev/null)" = healthy ]; then
      echo "API $image healthy on $API_URL"
      return
    fi
    if [ "$(docker inspect -f '{{.State.Running}}' "$API_CONTAINER" 2>/dev/null)" != true ]; then
      docker logs --tail 50 "$API_CONTAINER" >&2
      echo "API container exited" >&2
      exit 1
    fi
    sleep 1
  done
  docker logs --tail 50 "$API_CONTAINER" >&2
  echo "API not healthy after 120 s" >&2
  exit 1
}

case "${1:-}" in
  build) build "${2:-HEAD}" ;;
  up) up "${2:-HEAD}" ;;
  down) docker rm -f "$API_CONTAINER" >/dev/null 2>&1 || true ;;
  logs) docker logs "$API_CONTAINER" ;;
  *) echo "usage: $0 build [ref] | up [ref] | down | logs" >&2; exit 2 ;;
esac
