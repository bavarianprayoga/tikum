#!/usr/bin/env bash
# Runs the tests, or one shard of them:
# tool/test-shard.sh [<shard, from 0> <shards> [flutter test options]].
# After a change to pubspec.yaml, run `flutter pub get` first.
#
# `flutter test` starts a cold process for every file it is given, and most of
# a small file's time goes there. So this deals the files out over 4 generated
# files per shard, one per CPU core of CI's runners, and each of those calls
# the main() of the tests it holds.
#
# A test that passes alone and fails here depends on something an earlier file
# left behind: set it in that test, and put it back with addTearDown. To look
# for such tests, add --test-randomize-ordering-seed=random.
set -euo pipefail

cd "$(dirname "$0")/.."

shard=${1:-0} shards=${2:-1} cores=4
# Hidden, so `dart format .` leaves the generated files alone.
out=.dart_tool/test_shard
mkdir -p "$out"
echo "export '../../test/flutter_test_config.dart';" >"$out/flutter_test_config.dart"

# A font stays loaded, and changes the text sizes of every later test.
needs_own_process() { grep -q FontLoader "$1"; }

# Largest file first, each to the emptiest group, so the groups end together.
# A process of its own costs a file about as much as 1,000 more lines.
find test -name '*_test.dart' | while read -r file; do
  lines=$(wc -l <"$file")
  if needs_own_process "$file"; then lines=$((lines + 1000)); fi
  echo "$lines $file"
done | sort -k1,1nr -k2 |
  awk -v n=$((shards * cores)) '{
    g = 0
    for (i = 1; i < n; i++) if (size[i] < size[g]) g = i
    size[g] += $1
    print g, $2
  }' >"$out/groups"

alone=()
for ((core = 0; core < cores; core++)); do
  imports='' calls='' n=0
  for file in $(awk -v g=$((core * shards + shard)) '$1 == g { print $2 }' "$out/groups"); do
    if needs_own_process "$file"; then
      alone+=("$file")
      continue
    fi
    n=$((n + 1))
    imports+="import '../../$file' as t$n;"$'\n'
    calls+="  group('$file', t$n.main);"$'\n'
  done
  cat >"$out/group_${core}_test.dart" <<END
import 'package:flutter_test/flutter_test.dart';
$imports
void main() {
$calls}
END
done

flutter test --no-pub -j "$cores" "${@:3}" "$out" "${alone[@]}"
