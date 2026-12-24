#!/usr/bin/env bash
# Loads api/perf/seed.sql into the perf database, then VACUUM ANALYZE and a
# CHECKPOINT, so every run starts from the same rows and fresh planner
# statistics, with no autovacuum catching up on the bulk load mid-run and no
# checkpoint writing it out mid-run (on a CI runner's disk, that write-back
# stalled queries for a second at a time).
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
# Each area's centre point, which the seed puts sessions around, as the import
# migration has it. `areas` keeps only the boundary, and a point derived from
# that would change the distances in the recorded contract.
{
  cat <<'EOF'
create schema if not exists perf_seed;
drop table if exists perf_seed.area_centers;
create table perf_seed.area_centers (code text primary key, lng float8 not null, lat float8 not null);
copy perf_seed.area_centers from stdin;
EOF
  sed -nE "s/^  \([0-9]+, '([0-9.]{13})', .*st_point\(([0-9.-]+), ([0-9.-]+), 4326\).*/\1\t\2\t\3/p" \
    "$REPO_DIR/supabase/migrations/20261209023020_import_districts_and_areas.sql"
  echo '\.'
} | perf_psql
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
vacuumed=$(date +%s.%N)
# CHECKPOINT needs pg_checkpoint, which Supabase's postgres role lacks.
docker exec "$DB_CONTAINER" psql -X -q -v ON_ERROR_STOP=1 -U supabase_admin -d postgres -c checkpoint
end=$(date +%s.%N)
t0=$(perf_psql -At -c "select to_char(t0 at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') from perf_seed.meta")
printf 'seeded T0=%s in %.1f s, vacuum analyze %.1f s, checkpoint %.1f s\n' "$t0" "$(echo "$loaded - $start" | bc)" "$(echo "$vacuumed - $loaded" | bc)" "$(echo "$end - $vacuumed" | bc)"
