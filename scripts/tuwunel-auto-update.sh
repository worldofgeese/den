#!/usr/bin/env bash
# Update the Fly Machine running Tuwunel when ghcr.io/...:latest points at a
# new linux/amd64 image digest. Safe to run repeatedly: if the machine already
# runs the current digest, it exits without changing anything.
set -euo pipefail

APP="${TUWUNEL_APP:-swans-matrix}"
MACHINE_NAME="${TUWUNEL_MACHINE_NAME:-lustrous-feather-1225}"
IMAGE="${TUWUNEL_IMAGE:-ghcr.io/matrix-construct/tuwunel:latest}"
FLY="${FLY_BIN:-fly}"

log() { printf 'tuwunel-auto-update: %s\n' "$*"; }
fail() { printf 'tuwunel-auto-update: %s\n' "$*" >&2; exit 1; }

[[ -n "${FLY_API_TOKEN:-}" ]] || fail "FLY_API_TOKEN is not set"
command -v jq >/dev/null 2>&1 || fail "jq is not installed"
command -v curl >/dev/null 2>&1 || fail "curl is not installed"
command -v "$FLY" >/dev/null 2>&1 || fail "flyctl is not available as: $FLY"

if [[ "$IMAGE" =~ ^ghcr\.io/([^:]+):([^:/]+)$ ]]; then
    repo="${BASH_REMATCH[1]}"
    tag="${BASH_REMATCH[2]}"
else
    fail "unsupported image reference (expected ghcr.io/owner/name:tag): $IMAGE"
fi

tmp="$(mktemp)"
headers="$(mktemp)"
trap 'rm -f "$tmp" "$headers"' EXIT

bearer="$(curl -fsSL "https://ghcr.io/token?service=ghcr.io&scope=repository:${repo}:pull" | jq -r '.token // empty')"
[[ -n "$bearer" ]] || fail "could not obtain a GHCR pull token for $repo"

curl -fsSL -D "$headers" -o "$tmp" \
    -H "Authorization: Bearer $bearer" \
    -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' \
    "https://ghcr.io/v2/${repo}/manifests/${tag}"

digest=""
if jq -e '.manifests | type == "array"' "$tmp" >/dev/null 2>&1; then
    digest="$(jq -r '
        [ .manifests[] | select(.platform.os == "linux" and .platform.architecture == "amd64") ] as $amd64
        | (($amd64 | map(select((.platform.variant // "") == ""))) + $amd64 | .[0].digest) // empty
    ' "$tmp")"
fi
if [[ -z "$digest" ]]; then
    digest="$(awk 'BEGIN { IGNORECASE = 1 } /^docker-content-digest:/ { print $2 }' "$headers" | tr -d '\r' | tail -n 1)"
fi
[[ "$digest" == sha256:* ]] || fail "could not resolve the linux/amd64 digest for $IMAGE"

machines="$("$FLY" machine list --app "$APP" --json)"
mapfile -t ids < <(jq -r --arg name "$MACHINE_NAME" '.[] | select(.name == $name) | .id' <<<"$machines")
[[ "${#ids[@]}" -eq 1 ]] || fail "expected one machine named $MACHINE_NAME in $APP, found ${#ids[@]}"
machine_id="${ids[0]}"

machine="$("$FLY" machine status "$machine_id" --app "$APP" --json)"
current_digest="$(jq -r '.image_ref.digest // empty' <<<"$machine")"

if [[ "$current_digest" == "$digest" ]]; then
    log "$APP/$MACHINE_NAME is up to date at $IMAGE ($digest)"
    exit 0
fi

log "updating $APP/$MACHINE_NAME: ${current_digest:-unknown} -> $digest"
"$FLY" machine update "$machine_id" --app "$APP" --image "$IMAGE" --yes

machine="$("$FLY" machine status "$machine_id" --app "$APP" --json)"
new_digest="$(jq -r '.image_ref.digest // empty' <<<"$machine")"
[[ "$new_digest" == "$digest" ]] || fail "machine digest after update is ${new_digest:-unknown}, expected $digest"
failing_checks="$(jq -r '[.checks[]? | select(.status != "passing")] | length' <<<"$machine")"
[[ "$failing_checks" == 0 ]] || fail "$failing_checks machine health check(s) are not passing"

log "updated $APP/$MACHINE_NAME to $IMAGE ($digest)"
