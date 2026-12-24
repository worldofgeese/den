#!/usr/bin/env bash
# Exercise guix/container-updater.sh against stub podman, herd and sleep, so no
# live container, image or shepherd service is touched.
set -euo pipefail

script="$(cd "$(dirname "$0")/.." && pwd)/guix/container-updater.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
home=$tmp/home
mkdir -p "$tmp/bin" "$home/.agents/data"
echo db > "$home/.agents/data/signet.db"
for i in 1 2 3; do
  mkdir "$home/.agents/data.bak-old$i-2020"
  touch -t "2020010${i}0000" "$home/.agents/data.bak-old$i-2020"
done

cat > "$tmp/bin/podman" <<'EOF'
#!/bin/sh
echo "podman $*" >> "$HOME/calls"
case "$1 $2" in
  "pull --quiet") case "$3" in *bad*) exit 1 ;; esac ;;
  "inspect -f") case "$4" in same) echo sameid ;; *) echo oldid1234567890abc ;; esac ;;
  "image inspect") case "$5" in *same*) echo sameid ;; *) echo newid0987654321xyz ;; esac ;;
  "stop -t") touch "$HOME/stopped-$4" ;;
esac
EOF
cat > "$tmp/bin/herd" <<'EOF'
#!/bin/sh
echo "herd $*" >> "$HOME/calls"
case "$1" in
  status)
    # Shepherd marks the service stopped once its container is stopped.
    if [ "$2" = stopped ] || [ -e "$HOME/stopped-$2" ]; then
      echo "It is stopped."
    else
      echo "It is running since now"
    fi ;;
  start)
    for d in "$HOME"/.agents/data.bak-oldid*; do
      [ -e "$d" ] && echo "snapshot exists at start $2" >> "$HOME/calls"
    done ;;
  stop|restart) exit 1 ;;  # Fails live with EPERM (guix #12581).
esac
EOF
# First sleep (the start-up delay) returns; the second ends the loop.
cat > "$tmp/bin/sleep" <<'EOF'
#!/bin/sh
n=$(cat "$HOME/sleeps" 2>/dev/null || echo 0)
echo $((n + 1)) > "$HOME/sleeps"
[ "$n" -ge 1 ] && kill "$PPID"
exit 0
EOF
chmod +x "$tmp/bin/"*

HOME=$home PATH=$tmp/bin:$PATH sh "$script" \
  headroom headroom img/headroom:latest \
  signet signet img/signet:latest \
  bad bad img/bad:latest \
  stopped stopped img/stopped:latest \
  same same img/same:latest > "$tmp/log" 2>&1 || true

fail=0
check() { # description, command...
  local what=$1; shift
  if "$@"; then echo "PASS: $what"; else echo "FAIL: $what"; fail=1; fi
}
calls=$home/calls
check "changed container is stopped, then its service started" \
  bash -c "grep -A2 -x 'podman stop -t 30 headroom' '$calls' | grep -qx 'herd start headroom'"
check "signet container is stopped, then signet started" \
  bash -c "grep -A2 -x 'podman stop -t 30 signet' '$calls' | grep -qx 'herd start signet'"
check "signet snapshot taken before start" grep -qx 'snapshot exists at start signet' "$calls"
check "herd stop and herd restart never called" bash -c "! grep -Eq '^herd (stop|restart) ' '$calls'"
check "signet snapshot taken" test -f "$home/.agents/data.bak-oldid1234567-$(date +%F)/signet.db"
check "only three snapshots kept" test "$(find "$home/.agents" -maxdepth 1 -name 'data.bak-*' | wc -l)" -eq 3
check "oldest snapshot removed" test ! -e "$home/.agents/data.bak-old1-2020"
check "failed pull does not stop the loop" grep -q 'img/same:latest' "$calls"
check "stopped service is not touched" \
  bash -c "! grep -Eq '^(herd (re)?start|herd stop|podman stop -t 30) stopped$' '$calls'"
check "up-to-date service is not touched" \
  bash -c "! grep -Eq '^(herd (re)?start|herd stop|podman stop -t 30) same$' '$calls'"
check "dangling images pruned" grep -qx 'podman image prune -f' "$calls"
check "stamp written" test -f "$home/.local/state/container-updater.stamp"

# Second run: signet's data directory is missing, so signet must stay stopped.
rm -rf "$home/.agents/data" "$home/sleeps" "$home"/stopped-* "$calls" "$home/.local/state/container-updater.stamp"
HOME=$home PATH=$tmp/bin:$PATH sh "$script" \
  signet signet img/signet:latest > "$tmp/log2" 2>&1 || true
check "missing data directory leaves signet stopped" \
  bash -c "grep -qx 'podman stop -t 30 signet' '$calls' && ! grep -qx 'herd start signet' '$calls'"
check "missing data directory is logged" grep -q 'no .*/.agents/data to snapshot' "$tmp/log2"

[ "$fail" -eq 0 ] || { cat "$tmp/log" "$tmp/log2"; exit 1; }
