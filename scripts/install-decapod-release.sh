#!/usr/bin/env bash
# Install a Decapod release binary from GitHub Releases.
#
# Usage: scripts/install-decapod-release.sh [VERSION|latest] [DEST_DIR]
#
# VERSION defaults to "latest" and is resolved by GitHub at download time, so
# CI always tests the newest published Decapod release. A concrete version
# (with or without a leading "v") can be passed for the nightly bump when
# flake.lock moves ahead of AGENTS.md.
set -euo pipefail

version="${1:-latest}"
dest="${2:-${HOME}/.local/bin}"

case "$(uname -s)" in
  Linux) os_part="unknown-linux-gnu" ;;
  Darwin) os_part="apple-darwin" ;;
  *)
    echo "install-decapod-release: unsupported OS $(uname -s)" >&2
    exit 1
    ;;
esac

case "$(uname -m)" in
  x86_64|amd64) arch_part="x86_64" ;;
  arm64|aarch64) arch_part="aarch64" ;;
  *)
    echo "install-decapod-release: unsupported architecture $(uname -m)" >&2
    exit 1
    ;;
esac

asset="decapod-${arch_part}-${os_part}.tar.xz"
if [[ "$version" == "latest" ]]; then
  download_base="https://github.com/DecapodLabs/decapod/releases/latest/download"
  release_label="latest"
else
  version="${version#v}"
  download_base="https://github.com/DecapodLabs/decapod/releases/download/v${version}"
  release_label="v${version}"
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

curl -fsSL -o "$tmp/$asset" "$download_base/$asset"
curl -fsSL -o "$tmp/$asset.sha256" "$download_base/$asset.sha256"

expected="$(awk '{print $1}' "$tmp/$asset.sha256")"
if command -v sha256sum >/dev/null 2>&1; then
  actual="$(sha256sum "$tmp/$asset" | awk '{print $1}')"
elif command -v shasum >/dev/null 2>&1; then
  actual="$(shasum -a 256 "$tmp/$asset" | awk '{print $1}')"
else
  echo "install-decapod-release: need sha256sum or shasum" >&2
  exit 1
fi

if [[ -z "$expected" || "$expected" != "$actual" ]]; then
  echo "install-decapod-release: checksum mismatch for $asset" >&2
  exit 1
fi

mkdir -p "$tmp/extract" "$dest"
tar -xJf "$tmp/$asset" -C "$tmp/extract"
binary="$(find "$tmp/extract" -type f -name decapod -print -quit)"
if [[ -z "$binary" ]]; then
  echo "install-decapod-release: archive has no decapod binary" >&2
  exit 1
fi

install -m 0755 "$binary" "$dest/decapod"
echo "install-decapod-release: installed decapod ${release_label} to $dest/decapod" >&2
