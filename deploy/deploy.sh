#!/usr/bin/env bash
# Continuous deployment of the API on the project's server, run every two
# minutes by tikum-deploy.timer (README.md § API image (deployment)). Deploys the
# newest commit on main whose CI run passed, unless it already runs:
#   1. pulls the arm64 image the docker job pushed for that commit,
#   2. applies the commit's migrations to the hosted project,
#   3. replaces the container and waits for its health check,
#   4. starts the previous image again when the health check fails.
# The previous API serves until step 3, and a rollback leaves the migrations
# applied, so migrations must work with the API already running
# (docs/backend/database.md § Migrations workflow).
#
# A commit whose migrations or health check failed is listed in
# $state/failed and skipped from then on; a newer commit replaces it.
set -euo pipefail

repo=bavarianprayoga/tikum
image=ghcr.io/bavarianprayoga/tikum-api
container=tikum-api-1
dir=${TIKUM_DEPLOY_DIR:-$HOME/tikum-deploy}
state=${XDG_STATE_HOME:-$HOME/.local/state}/tikum-deploy

mkdir -p "$state"
exec 9>"$state/lock"
flock --nonblock 9 || exit 0

# Unauthenticated: 60 requests an hour, the timer makes 30.
sha=$(curl --fail --silent --show-error \
  "https://api.github.com/repos/$repo/actions/workflows/ci.yml/runs?branch=main&event=push&status=success&per_page=1" |
  jq --raw-output '.workflow_runs[0].head_sha // empty')
[[ -n $sha ]] || exit 0

running=$(docker inspect --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$container" 2>/dev/null || true)
[[ $sha != "$running" ]] || exit 0
if grep --quiet --line-regexp "$sha" "$state/failed" 2>/dev/null; then exit 0; fi

echo "Deploying $sha (running: ${running:-unknown})"

# node comes from nvm on the server, pnpm from its standalone install in
# PNPM_HOME, which only ~/.bashrc puts on PATH and systemd doesn't read.
# nvm.sh doesn't run under -eu. Only here, because loading it is most of the
# work of a check that finds nothing to deploy.
set +eu
# shellcheck disable=SC1091
. "$HOME/.nvm/nvm.sh"
set -eu
export PATH="${PNPM_HOME:-$HOME/.local/share/pnpm}/bin:$PATH"

git -C "$dir" fetch --quiet origin main
git -C "$dir" checkout --quiet --detach "$sha"
docker pull --quiet "$image:$sha"
cd "$dir"

# The Supabase CLI is a dev dependency of the workspace root.
pnpm install --frozen-lockfile --silent
# config.jsonc points auth.signing_keys_path at this gitignored file, and the
# CLI reads it even to push to a remote database. The hosted project has its
# own keys, so an empty set will do, as in CI.
[[ -f supabase/signing_keys.json ]] || echo '[]' >supabase/signing_keys.json
database_url=$(sed -n 's/^DATABASE_URL=//p' api/.env.production)
if ! pnpm exec supabase db push --remote="$database_url" --skip-vault --yes; then
  echo "$sha" >>"$state/failed"
  echo "Migrations of $sha failed; the running API is unchanged" >&2
  exit 1
fi

# The running container's image, to roll back to. A hand-built image can be
# gone by now (its tag moved to a newer build), and then there's none.
previous=$(docker inspect --format '{{.Image}}' "$container" 2>/dev/null || true)
if [[ -n $previous ]] && ! docker tag "$previous" "$image:previous" 2>/dev/null; then
  echo "The running image is gone; no rollback image for this deploy" >&2
  previous=
fi

if API_TAG=$sha docker compose up --detach --no-build --wait --wait-timeout 180 api; then
  echo "Deployed $sha"
  # Keep the deployed image and the one before it.
  docker images "$image" --format '{{.Tag}}' |
    grep --invert-match --line-regexp --fixed-strings -e "$sha" -e previous -e '<none>' |
    xargs --no-run-if-empty -I{} docker rmi "$image:{}" >/dev/null || true
  # The one before that lost its last tag when `previous` moved.
  docker image prune --force \
    --filter "label=org.opencontainers.image.source=https://github.com/$repo" >/dev/null || true
  exit 0
fi

echo "$sha" >>"$state/failed"
echo "$sha failed its health check" >&2
if [[ -n $previous ]]; then
  API_TAG=previous docker compose up --detach --no-build --wait --wait-timeout 180 api
  echo "Rolled back to the previous image" >&2
fi
exit 1
