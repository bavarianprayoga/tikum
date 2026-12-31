#!/usr/bin/env bash
# Prints key=<the cache key of Supabase's images and empty database>, which
# supabase-images.yml packs. The CLI's version decides which images there are,
# and with config.jsonc what they put in the database; Docker's version and
# docker-in-memory.sh decide how it all is stored.
set -euo pipefail

cd "$(dirname "$0")/.."
cli=$(grep -m1 -oP '^  supabase@\K[^:]+' pnpm-lock.yaml)
docker=$(docker version --format '{{.Server.Version}}')
echo "key=supabase-images-$cli-docker-$docker-$(uname -m)-$(cat .github/docker-in-memory.sh supabase/config.jsonc | sha256sum | cut -c1-12)"
