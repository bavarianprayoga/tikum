#!/usr/bin/env bash
# Loads api/perf/seed.sql into the perf database, then VACUUM ANALYZE, so
# every run starts from the same rows and fresh planner statistics (and no
# autovacuum catching up on the bulk load mid-run).
#
#   seed.sh                T0 = start of the current Asia/Jakarta day
#   seed.sh --t0 <instant> pin T0 (any timestamptz literal)
#   seed.sh --check        load with foreign keys and triggers enforced (slower);
#                          run it after changing seed.sql
#   seed.sh --quiet        no row counts
source "$(dirname "$0")/lib.sh"

docker ps --format '{{.Names}}' | grep -qx "$DB_CONTAINER" || { echo "perf stack not running (stack.sh up)" >&2; exit 1; }

args=()
quiet=false
while [ $# -gt 0 ]; do
  case "$1" in
    --t0) args+=(-v "t0=$2"); shift ;;
    --check) args+=(-v fk_check=1) ;;
    --quiet) quiet=true ;;
    *) echo "unknown argument $1" >&2; exit 2 ;;
  esac
  shift
done
start=$(date +%s.%N)
if $quiet; then
  perf_psql "${args[@]}" -P footer=off <"$PERF_DIR/seed.sql" >/dev/null
else
  perf_psql "${args[@]}" -P footer=off <"$PERF_DIR/seed.sql"
fi
loaded=$(date +%s.%N)
# Only the schemas the seed wrote (the shared catalogs belong to the superuser).
perf_psql >/dev/null <<'EOF'
select format('vacuum (analyze) %I.%I', schemaname, tablename) from pg_tables
where schemaname in ('public', 'auth', 'storage', 'perf_seed') \gexec
EOF
end=$(date +%s.%N)
t0=$(perf_psql -At -c "select to_char(t0 at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') from perf_seed.meta")
printf 'seeded T0=%s in %.1f s, vacuum analyze %.1f s\n' "$t0" "$(echo "$loaded - $start" | bc)" "$(echo "$end - $loaded" | bc)"
