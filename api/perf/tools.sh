#!/usr/bin/env bash
# Installs the pinned k6 (into ~/.local/bin) and toxiproxy-server (into
# $PERF_HOME/bin), each checked against the SHA-256 pinned in lib.sh, which
# matches the release's own checksums file. Linux arm64 only, like the server.
source "$(dirname "$0")/lib.sh"

[ "$(uname -m)" = aarch64 ] || { echo "tools.sh fetches linux-arm64 binaries" >&2; exit 1; }

verify() { # file sha256
  echo "$2  $1" | sha256sum --check --status || {
    echo "checksum mismatch for $1" >&2
    rm -f "$1"
    exit 1
  }
}

dl="$(mktemp -d)"
trap 'rm -rf "$dl"' EXIT

if [ -x "$K6_BIN" ] && "$K6_BIN" version 2>/dev/null | grep -q "k6 ${K6_VERSION}"; then
  echo "k6 ${K6_VERSION} already at $K6_BIN"
else
  name="k6-${K6_VERSION}-linux-arm64"
  curl -fsSL -o "$dl/$name.tar.gz" "https://github.com/grafana/k6/releases/download/${K6_VERSION}/$name.tar.gz"
  verify "$dl/$name.tar.gz" "$K6_SHA256"
  tar -xzf "$dl/$name.tar.gz" -C "$dl"
  mkdir -p "$(dirname "$K6_BIN")"
  install -m 0755 "$dl/$name/k6" "$K6_BIN"
  echo "installed $("$K6_BIN" version | head -1) at $K6_BIN"
fi

if [ -x "$TOXI_BIN" ]; then
  verify "$TOXI_BIN" "$TOXI_SHA256"
  echo "toxiproxy-server ${TOXI_VERSION} already at $TOXI_BIN"
else
  mkdir -p "$(dirname "$TOXI_BIN")"
  curl -fsSL -o "$dl/toxiproxy-server" "https://github.com/Shopify/toxiproxy/releases/download/${TOXI_VERSION}/toxiproxy-server-linux-arm64"
  verify "$dl/toxiproxy-server" "$TOXI_SHA256"
  install -m 0755 "$dl/toxiproxy-server" "$TOXI_BIN"
  echo "installed toxiproxy-server ${TOXI_VERSION} at $TOXI_BIN"
fi
