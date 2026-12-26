#!/usr/bin/env bash
# Keeps Docker's images, containers and volumes in the runner's memory (16 GB,
# Supabase's stack takes 4). Unpacking the images is limited by the runner's
# disk, and it was the longest part of the jobs that start Supabase. Run it
# before the job's first docker command: the images the runner comes with are
# gone afterwards.
set -euo pipefail

sudo systemctl stop docker.socket docker containerd
# containerd holds the images and containers, docker the volumes.
for dir in /var/lib/docker /var/lib/containerd; do
  sudo mount -t tmpfs -o size=8g tmpfs "$dir"
done
sudo systemctl start containerd docker
