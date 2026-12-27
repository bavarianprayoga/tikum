#!/usr/bin/env bash
# Backup of the hosted project, run every night by tikum-backup.timer
# (README.md § Backups). In $dir:
#   db/<time>-<commit>.dump  the accounts (auth), the app's data (public) and
#                            the scheduled jobs (pgboss), as that commit's
#                            migrations left the tables
#   files/<bucket>/<path>    the files in Storage, each downloaded once
#
# Two nights are kept: a dump counted from its night, a file from the last night
# it was still in Storage. A run that fails deletes nothing.
set -euo pipefail
umask 077

deploy=${TIKUM_DEPLOY_DIR:-$HOME/tikum-deploy}
dir=${TIKUM_BACKUP_DIR:-$HOME/tikum-backups}
mkdir -p "$dir/db" "$dir/files"

setting() { sed -n "s/^$1=//p" "$deploy/api/.env.production"; }
DATABASE_URL=$(setting DATABASE_URL)
export DATABASE_URL
storage=$(setting SUPABASE_URL)/storage/v1/object/authenticated
key=$(setting SUPABASE_SECRET_KEY)
dsn=$(setting SENTRY_DSN)

# pg_dump of the hosted major version: an older one refuses to dump.
postgres() { docker run --rm -e DATABASE_URL postgres:17-alpine sh -c "$1"; }

# The migrations bring the districts and areas (28 MB as text, which would
# count towards Supabase's egress every night). Sign-ins stay out: a restore
# doesn't need them, and whoever has a refresh token is signed in.
dump=$dir/db/$(date +%F-%H%M)-$(git -C "$deploy" rev-parse --short HEAD).dump
postgres 'exec pg_dump "$DATABASE_URL" --format=custom \
  --schema=auth --schema=public --schema=pgboss \
  --exclude-table-data=public.areas --exclude-table-data=public.districts \
  --exclude-table-data="auth.(sessions|refresh_tokens|one_time_tokens|flow_state|mfa_*)"' >"$dump.part"
mv "$dump.part" "$dump"

# An object's path is never used again for another file, so one that is here
# is up to date.
names=$(postgres 'exec psql "$DATABASE_URL" -XAt \
  -c "select bucket_id, name from storage.objects" -F /')
while read -r name; do
  [[ -n $name ]] || continue
  file=$dir/files/$name
  if [[ ! -f $file ]]; then
    curl --fail --silent --show-error --create-dirs --output "$file.part" \
      --header @<(printf 'apikey: %s' "$key") "$storage/$name"
    mv "$file.part" "$file"
  fi
  touch "$file"
done <<<"$names"

# 36 hours: last night's stay, those of the night before go.
find "$dir" -type f -mmin +2160 -delete
find "$dir/files" -mindepth 1 -type d -empty -delete

echo "Backed up $(du -h "$dump" | cut -f1) of data and $(grep -c . <<<"$names") files; $(find "$dir/db" -name '*.dump' | wc -l) nights kept, $(du -sh "$dir" | cut -f1) in all"

# Sentry opens an issue when this doesn't arrive by an hour after the timer
# (Sentry: Crons, HTTP check-ins). https://<key>@<host>/<project>
[[ $dsn =~ ^https://(.+)@(.+)/(.+)$ ]]
curl --fail --silent --show-error --output /dev/null --max-time 30 \
  --header 'Content-Type: application/json' \
  --data '{"status":"ok","monitor_config":{"schedule":{"type":"crontab","value":"30 3 * * *"},"timezone":"Asia/Jakarta","checkin_margin":60}}' \
  "https://${BASH_REMATCH[2]}/api/${BASH_REMATCH[3]}/cron/tikum-backup/${BASH_REMATCH[1]}/"
