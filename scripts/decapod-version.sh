#!/usr/bin/env bash
# Print the Decapod release version locked by flake.lock.
#
# flake.lock is the single source of truth for the Decapod release used by Nix
# hosts, generated entrypoints, Dockerfile.decapod, and GitHub Actions. The
# nightly bump workflow advances flake.nix to the latest release tag and
# updates flake.lock; every consumer resolves the version through this script
# so they stay on that exact release instead of drifting independently.
set -euo pipefail

root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
tag="$(jq -r '.nodes.decapod.original.ref // empty' "$root/flake.lock")"

case "$tag" in
  v[0-9]*)
    printf '%s\n' "${tag#v}"
    ;;
  *)
    echo "decapod-version: flake.lock node decapod has no release-tag ref (got '${tag}')" >&2
    exit 1
    ;;
esac
