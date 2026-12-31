#!/usr/bin/env bash
# Continuous deployment of the API on the project's server, run every two
# minutes by tikum-deploy.timer (README.md § API image (deployment)). Deploys the
# newest commit on main whose CI run passed, unless it or a newer one runs:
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
#
# Sentry gets one event per commit that doesn't deploy: at once when the commit
# is listed or its CI run is the newest and isn't green, and otherwise when two
# runs in a row fail on it, since most other failures (GitHub, a download) are
# gone two minutes later.
set -euo pipefail

repo=bavarianprayoga/tikum
image=ghcr.io/bavarianprayoga/tikum-api
container=tikum-api-1
dir=${TIKUM_DEPLOY_DIR:-$HOME/tikum-deploy}
state=${XDG_STATE_HOME:-$HOME/.local/state}/tikum-deploy

mkdir -p "$state"
exec 9>"$state/lock"
flock --nonblock 9 || exit 0

listed() { grep --quiet --line-regexp "$1" "$state/failed" 2>/dev/null; }

# Sends the message $1 to the API's Sentry project, once; $2 is where to read
# more. When Sentry can't be reached, the next run tries again. Each message is
# its own issue, because Sentry mails only about new ones (Sentry: envelopes).
report() {
  ! grep --quiet --line-regexp --fixed-strings "$1" "$state/reported" 2>/dev/null || return 0
  local dsn
  dsn=$(sed -n 's/^SENTRY_DSN=//p' "$dir/api/.env.production")
  [[ $dsn =~ ^https://.+@(.+)/(.+)$ ]]
  jq --null-input --compact-output --arg dsn "$dsn" --arg message "$1" --arg log "$2" \
    --arg id "$(tr -d - </proc/sys/kernel/random/uuid)" '
    {event_id: $id, dsn: $dsn},
    {type: "event"},
    {event_id: $id, timestamp: now, platform: "other", level: "error",
     environment: "production", message: $message, fingerprint: [$message],
     extra: {log: $log}}' |
    curl --fail --silent --show-error --output /dev/null --max-time 30 \
      --header 'Content-Type: application/x-sentry-envelope' --data-binary @- \
      "https://${BASH_REMATCH[1]}/api/${BASH_REMATCH[2]}/envelope/" &&
    echo "$1" >>"$state/reported"
}
report_deploy() { report "Deploy of $1 failed" "journalctl --user -u tikum-deploy"; }

# $state/failing: what the last run failed on, if it failed. Without a commit
# it's GitHub that didn't answer, reported at most once a day.
finish() {
  local status=$? what=${sha:-"the newest commit ($(date +%F))"}
  if ((status == 0)); then
    rm -f "$state/failing"
  elif listed "$what" || [[ $what == "$(cat "$state/failing" 2>/dev/null)" ]]; then
    report_deploy "$what"
  else
    echo "$what" >"$state/failing"
  fi
}
trap finish EXIT

# Unauthenticated: 60 requests an hour, the timer makes 30.
runs=$(curl --fail --silent --show-error --compressed \
  "https://api.github.com/repos/$repo/actions/workflows/ci.yml/runs?branch=main&event=push&per_page=30")
sha=$(jq --raw-output 'first(.workflow_runs[] | select(.conclusion == "success")).head_sha // empty' <<<"$runs")

# The newest run ended without passing, so its commit waits for the next push or
# a re-run. Any end but success counts: GitHub cancels a job that runs into its
# time limit. A run that a newer push replaced is never the newest.
read -r red url < <(jq --raw-output '.workflow_runs[0] |
  select(.status == "completed" and .conclusion != "success") | "\(.head_sha) \(.html_url)"' <<<"$runs") || true
# Without Sentry the deploy goes on.
[[ -z $red ]] || report "CI of $red on main didn't pass" "$url" || true

[[ -n $sha ]] || exit 0

running=$(docker inspect --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$container" 2>/dev/null || true)
[[ $sha != "$running" ]] || exit 0
# Never back to an older commit: while CI runs again for the running one, or once
# that has failed, the newest green run is an older commit's. A commit the clone
# hasn't fetched yet is newer, and git ends with an error for it.
! git -C "$dir" merge-base --is-ancestor "$sha" "$running" 2>/dev/null || exit 0
if listed "$sha"; then
  report_deploy "$sha"
  exit 0
fi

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
