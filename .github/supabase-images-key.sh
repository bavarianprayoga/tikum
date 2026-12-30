#!/usr/bin/env bash
# Prints key=<the cache key of Supabase's images>, which supabase-images.yml
# packs. The CLI's version decides which images there are; Docker's version and
# docker-in-memory.sh decide how they are stored.
set -euo pipefail

cd "$(dirname "$0")/.."
cli=$(grep -m1 -oP '^  supabase@\K[^:]+' pnpm-lock.yaml)
docker=$(docker version --format '{{.Server.Version}}')
echo "key=supabase-images-$cli-docker-$docker-$(uname -m)-$(sha256sum .github/docker-in-memory.sh | cut -c1-12)"
