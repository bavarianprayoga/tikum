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
# left behind: set it in that test, and put it back with addTearDown. CI tests
# in another order in every run. To repeat a run's order, add the option its log
# names: --test-randomize-ordering-seed=<seed>.
set -euo pipefail

cd "$(dirname "$0")/.."

shard=${1:-0} shards=${2:-1} cores=4
# Hidden, so `dart format .` leaves the generated files alone.
out=.dart_tool/test_shard
mkdir -p "$out"
echo "export '../../test/flutter_test_config.dart';" >"$out/flutter_test_config.dart"

# A font stays loaded, and changes the text sizes of every later test.
# loadAppFonts is in test/text_fits.dart.
needs_own_process() { grep -qE 'FontLoader|loadAppFonts' "$1"; }

# Slowest file first, each to the emptiest group, so the groups end together:
# by the time it took on CI (tool/test-times), a new file by its lines. A process
# of its own costs a file about 2 s more.
find test -name '*_test.dart' | sort | while read -r file; do
  if needs_own_process "$file"; then start=2000; else start=0; fi
  echo "$start $(wc -l <"$file") $file"
done | awk '
  measured { time[$2] = $1; next }
  { start[$3] = $1; lines[$3] = $2 }
  $3 in time { times += time[$3]; timed += $2 }
  END {
    perLine = timed ? times / timed : 1
    for (f in lines)
      printf "%d %s\n", start[f] + (f in time ? time[f] : lines[f] * perLine), f
  }' measured=1 tool/test-times measured=0 - | sort -k1,1nr -k2 |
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

report=$out/report.json
rm -f "$report"
status=0
flutter test --no-pub -j "$cores" --file-reporter "json:$report" "${@:3}" \
  "$out" "${alone[@]}" || status=$?
# The rest is for CI: a run on a computer may leave files out with --name.
[ -n "${CI:-}" ] || exit "$status"

# Each failed test as an annotation on its line, with the command that runs it
# and what went wrong, last because GitHub cuts a long message. It shows 10 per
# step; the log has them all.
jq -sr '
  (map(select(.type == "suite").suite | {key: "\(.id)", value: .path}) | from_entries) as $suites
  | (map(select(.type == "testStart").test | {key: "\(.id)", value: .}) | from_entries) as $tests
  | map(select(.type == "print" or .type == "error"))
  | group_by(.testID)[]
  | (map(select(.type == "error").error)[0] // empty) as $error
  | $tests["\(.[0].testID)"] as $test
  | (map(.message // .stackTrace) | join("\n")) as $log
  | if $test.name | startswith("loading ") then
      # A compile error, which names its file itself.
      {why: ($error | sub("^.*?testPath=\\S+ "; ""; "m") | rtrimstr(".") | rtrimstr("\n"))}
      | . + ((.why | capture("(?<file>(test|lib)/[^ :]+\\.dart):(?<line>[0-9]+)")) // {file: "test"})
    else
      ($test.name | capture("^(?<file>test/\\S+_test\\.dart) (?<name>.*)"; "m"))
        // {file: ($suites["\($test.suiteID)"] | sub(".*/app/(?=test/)"; "")), name: $test.name}
      | .file as $file
      | .line = ($log | split($file)[1:] | map(capture("^(:| | line )(?<line>[0-9]+)").line)[0])
      | .why = (($log | capture("══╡[^\n]*\n(?<why>.*?)\n\n"; "m").why) // $error)
    end
  | (["cd app && flutter test", .file] + if .name and (.name | test("\\((setUp|tearDown)All\\)$") | not) then ["--plain-name", (.name | @sh)] else [] end | join(" ")) as $run
  | ("\(.name // "Compile error")\nRun it: \($run)\n\(.why | rtrimstr("\n"))"
      | gsub("%"; "%25") | gsub("\r"; "%0D") | gsub("\n"; "%0A")) as $text
  | "::error file=app/\(.file),line=\(.line // 1)::\($text)"' "$report"

# How long each file took, for tool/update-test-times.sh.
jq -nr '
  reduce inputs as $e ({};
    if $e.type == "suite" then .suite[$e.suite.id | tostring] = $e.suite.path
    elif $e.type == "testStart" then .start[$e.test.id | tostring] = $e
    elif $e.type == "testDone" and ($e.hidden or $e.skipped | not) then
      .start[$e.testID | tostring] as $s
      | (($s.test.name | capture("^(?<file>test/\\S+_test\\.dart) ").file)
          // (.suite[$s.test.suiteID | tostring] | sub(".*/app/(?=test/)"; ""))) as $file
      | .ms[$file] += $e.time - $s.time
    else . end)
  | .ms // {} | to_entries[] | "test-time \(.value) \(.key)"' "$report" >"$out/times"
echo '::group::Time per file'
cat "$out/times"
echo '::endgroup::'

# Every file dealt to this shard has run: a dropped one must not look green.
awk -v n="$cores" -v s="$shards" -v shard="$shard" \
  '$1 % s == shard { print $2 }' "$out/groups" | sort >"$out/dealt"
missing=$(cut -d' ' -f3 "$out/times" | sort | comm -23 "$out/dealt" -)
if [ -n "$missing" ]; then
  echo "::error::No test ran in: ${missing//$'\n'/ }"
  exit 1
fi
exit "$status"
