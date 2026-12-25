#!/usr/bin/env bash
# Runs one shard of the tests: tool/test-shard.sh <shard, from 0> <shards>.
#
# `flutter test` starts a cold process for every file it is given, and most of
# a small file's time goes there. So this deals the files out over 4 generated
# files per shard, one per CPU core of CI's runners, and each of those calls
# the main() of the tests it holds.
#
# A test that passes alone and fails here depends on something an earlier file
# left behind: set it in that test, and put it back with addTearDown.
set -euo pipefail

shard=$1 shards=$2 cores=4
out=build/test_shard
mkdir -p "$out"
echo "export '../../test/flutter_test_config.dart';" >"$out/flutter_test_config.dart"

# Largest file first, each to the emptiest group, so the groups end together.
find test -name '*_test.dart' -exec wc -l {} + |
  awk '$2 != "total"' | sort -k1,1nr -k2 |
  awk -v n=$((shards * cores)) '{
    g = 0
    for (i = 1; i < n; i++) if (size[i] < size[g]) g = i
    size[g] += $1
    print g, $2
  }' >"$out/groups"

for ((core = 0; core < cores; core++)); do
  awk -v g=$((shard * cores + core)) -v q="'" '
    $1 == g { file[++n] = $2 }
    END {
      print "import " q "package:flutter_test/flutter_test.dart" q ";"
      for (i = 1; i <= n; i++) print "import " q "../../" file[i] q " as t" i ";"
      print "void main() {"
      for (i = 1; i <= n; i++) print "  group(" q file[i] q ", t" i ".main);"
      print "}"
    }' "$out/groups" >"$out/group_${core}_test.dart"
done

flutter test --no-pub -j "$cores" "$out"
