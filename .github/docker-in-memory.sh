#!/usr/bin/env bash
# Keeps Docker's images, containers and volumes in the runner's memory (16 GB,
# Supabase's stack takes 4). Unpacking the images is limited by the runner's
# disk, and it was the longest part of the jobs that start Supabase. Run it
# before the job's first docker command: the images the runner comes with are
# gone afterwards.
#
# docker-in-memory.sh [<archive>]: starts with the images and volumes in the
# archive, if the file exists (supabase-images.yml makes it). It's one zstd
# stream of unpacked layers, and Docker pulls whatever it lacks as usual.
set -euo pipefail

sudo systemctl stop docker.socket docker containerd
# containerd runs the containers, docker holds the images and volumes.
for dir in /var/lib/docker /var/lib/containerd; do
  sudo mount -t tmpfs -o size=8g tmpfs "$dir"
done
# Docker's own image store. containerd's keeps the compressed layers beside the
# unpacked ones, which would double the archive.
config=$(sudo cat /etc/docker/daemon.json 2>/dev/null || echo '{}')
jq '.features["containerd-snapshotter"] = false' <<<"$config" | sudo tee /etc/docker/daemon.json >/dev/null
if [ -f "${1:-}" ]; then
  # Owners by number: a name can have another number on another runner image.
  zstd -dcq "$1" | sudo tar -C /var/lib/docker --numeric-owner --xattrs --xattrs-include='*' -xf -
fi
sudo systemctl start containerd docker
