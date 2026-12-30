#!/usr/bin/env bash
# Rewrites tool/test-times, how long each test file takes on CI, from a run of
# ci.yml: tool/update-test-times.sh [<run id>], by default main's last green one.
set -euo pipefail

cd "$(dirname "$0")/.."

run=${1:-$(gh run list -w ci.yml -b main -s success -L 1 --json databaseId -q '.[0].databaseId')}
gh run view "$run" --log |
  sed -nE 's/^app-test.*Z test-time ([0-9]+) (.+)$/\1 \2/p' | sort -k2 >.dart_tool/test-times
[ -s .dart_tool/test-times ] || { echo "Run $run has no test times" >&2; exit 1; }
mv .dart_tool/test-times tool/test-times
