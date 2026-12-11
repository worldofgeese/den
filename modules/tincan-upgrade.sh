#!/usr/bin/env bash
# Keep the Agent Tincan client at the relay's release, then restart the
# long-running listeners so they run the new build.
#
# Every agent on a host shares one binary, ~/.local/bin/tincan, so one
# `tincan upgrade` updates them all. It downloads from the relay (`tincan
# relay --dist`) and verifies the relay's sha256 manifest, so it needs no
# GitHub. Only a missing binary is bootstrapped from GitHub, through `gh`,
# because the installer's unauthenticated API lookup is rate-limited.
#
# Listeners keep running the old build until restarted: shepherd services
# tincan-listen-<agent> on mahakala, launchd agents
# com.agenttincan.listen.<agent> on macOS. `tincan mcp` servers belong to
# their apps and are left alone; `tincan upgrade` names them.
#
# Run by topgrade's "Agent Tincan" step, the daily tincan-upgrade launchd
# agent on M-02877 and the tincan-upgrader shepherd service on mahakala.
# It lives in modules/, not scripts/, because every file under scripts/ is
# part of Decapod's reviewed proof inventory; this one is no proof command.
set -uo pipefail

bin="$HOME/.local/bin/tincan"
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/tincan"

if [ ! -x "$bin" ]; then
  echo "tincan-upgrade: $bin missing; bootstrapping from GitHub"
  version=$(gh release view -R mvanhorn/agent-tincan --json tagName -q .tagName) || {
    echo "tincan-upgrade: cannot read the latest release with gh" >&2
    exit 1
  }
  curl -fsSL https://agenttincan.com/install.sh | TINCAN_VERSION="$version" sh || exit 1
fi

# Any joined agent's config names the relay; prefer the caller's.
config="${TINCAN_CONFIG:-}"
if [ -z "$config" ]; then
  for f in "$config_dir"/*.json; do
    [ -f "$f" ] && config="$f" && break
  done
fi
if [ -z "$config" ]; then
  echo "tincan-upgrade: no agent config in $config_dir; nothing to upgrade against"
  exit 0
fi

before=$("$bin" version 2>/dev/null || true)
TINCAN_CONFIG="$config" "$bin" upgrade || exit 1
after=$("$bin" version 2>/dev/null || true)
if [ "$before" = "$after" ]; then
  exit 0
fi
echo "tincan-upgrade: ${before:-unknown} -> ${after:-unknown}; restarting listeners"

status=0
if command -v herd >/dev/null 2>&1; then
  for svc in $(herd status 2>/dev/null | sed -n 's/^ + \(tincan-listen-[^ ]*\).*/\1/p'); do
    herd restart "$svc" || status=1
  done
fi
if [ "$(uname -s)" = Darwin ]; then
  for label in $(launchctl list 2>/dev/null | awk '$3 ~ /^com\.agenttincan\.listen\./ {print $3}'); do
    launchctl kickstart -k "gui/$(id -u)/$label" || status=1
  done
fi
exit "$status"
