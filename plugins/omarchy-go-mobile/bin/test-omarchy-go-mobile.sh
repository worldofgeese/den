#!/usr/bin/env bash
# Test omarchy-go-mobile state save, toggle, restore, and status JSON against a fake sysfs.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="$SCRIPT_DIR/omarchy-go-mobile.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

SYSFS="$TMP/sys"
STATE="$TMP/state"
BIN="$TMP/bin"
LOG="$TMP/calls.log"
mkdir -p \
  "$SYSFS/firmware/acpi" \
  "$SYSFS/devices/system/cpu/intel_pstate" \
  "$SYSFS/devices/system/cpu/cpu0/cpufreq" \
  "$SYSFS/class/power_supply/BAT0" \
  "$BIN"

echo balanced >"$SYSFS/firmware/acpi/platform_profile"
echo 0 >"$SYSFS/devices/system/cpu/intel_pstate/no_turbo"
echo balance_performance >"$SYSFS/devices/system/cpu/cpu0/cpufreq/energy_performance_preference"
echo 90 >"$SYSFS/class/power_supply/BAT0/capacity"
echo 8000000 >"$SYSFS/class/power_supply/BAT0/voltage_now"
echo 1000000 >"$SYSFS/class/power_supply/BAT0/current_now"
echo 5000000 >"$SYSFS/class/power_supply/BAT0/charge_now"

echo 30000 >"$TMP/brightness"
echo "no" >"$TMP/bt_blocked"
echo "60.03" >"$TMP/hz"

cat >"$BIN/brightnessctl" <<EOF
#!/usr/bin/env bash
case "\${1:-}" in
  get) cat "$TMP/brightness" ;;
  max) echo 120000 ;;
  set)
    val="\$2"
    if [[ "\$val" == *% ]]; then
      pct="\${val%%%}"
      echo \$((120000 * pct / 100)) >"$TMP/brightness"
    else
      echo "\$val" >"$TMP/brightness"
    fi
    echo "brightnessctl set \$val" >>"$LOG"
    ;;
esac
EOF

cat >"$BIN/rfkill" <<EOF
#!/usr/bin/env bash
case "\${1:-}" in
  list)
    echo "8: hci0: Bluetooth"
    echo "	Soft blocked: \$(cat "$TMP/bt_blocked")"
    ;;
  block)
    echo "yes" >"$TMP/bt_blocked"
    echo "rfkill block \$2" >>"$LOG"
    ;;
  unblock)
    echo "no" >"$TMP/bt_blocked"
    echo "rfkill unblock \$2" >>"$LOG"
    ;;
esac
EOF

cat >"$BIN/hyprctl" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "-j" && "\${2:-}" == "monitors" ]]; then
  hz="\$(cat "$TMP/hz")"
  printf '[{"name":"eDP-1","width":1920,"height":1080,"refreshRate":%s,"scale":1,"availableModes":["1920x1080@60.03Hz","1920x1080@48.03Hz"]}]\n' "\$hz"
elif [[ "\${1:-}" == "eval" ]]; then
  echo "hyprctl eval \$2" >>"$LOG"
  if [[ "\$2" == *48.03* ]]; then
    echo "48.03" >"$TMP/hz"
  elif [[ "\$2" == *60.03* ]]; then
    echo "60.03" >"$TMP/hz"
  fi
fi
EOF

chmod +x "$BIN/brightnessctl" "$BIN/rfkill" "$BIN/hyprctl"

export GO_MOBILE_SYSFS_ROOT="$SYSFS"
export GO_MOBILE_STATE_DIR="$STATE"
export GO_MOBILE_SUDO=""
export GO_MOBILE_NO_NOTIFY="1"
export PATH="$BIN:$PATH"

assert_eq() {
  local label="$1" got="$2" want="$3"
  if [[ "$got" != "$want" ]]; then
    echo "FAIL: $label: got '$got', want '$want'" >&2
    exit 1
  fi
}

# Initial status is inactive at 8.0 W and 60.03 Hz.
s0="$("$TARGET" status)"
assert_eq "initial active" "$(jq -r .active <<<"$s0")" "false"
assert_eq "initial watts" "$(jq -r .watts <<<"$s0")" "8.0"
assert_eq "initial hz" "$(jq -r .refresh_hz <<<"$s0")" "60.03"

# Toggle on applies quiet, no_turbo=1, power EPP, 48.03 Hz, 15% brightness, BT blocked.
"$TARGET" toggle
s1="$("$TARGET" status)"
assert_eq "on active" "$(jq -r .active <<<"$s1")" "true"
assert_eq "on profile" "$(jq -r .platform_profile <<<"$s1")" "quiet"
assert_eq "on turbo" "$(jq -r .no_turbo <<<"$s1")" "1"
assert_eq "on epp" "$(jq -r .epp <<<"$s1")" "power"
assert_eq "on hz" "$(jq -r .refresh_hz <<<"$s1")" "48.03"
assert_eq "on brightness" "$(jq -r .brightness_pct <<<"$s1")" "15"
assert_eq "on bt_blocked" "$(jq -r .bluetooth_blocked <<<"$s1")" "true"

# Toggle off restores prior settings cleanly.
"$TARGET" toggle
s2="$("$TARGET" status)"
assert_eq "off active" "$(jq -r .active <<<"$s2")" "false"
assert_eq "off profile" "$(jq -r .platform_profile <<<"$s2")" "balanced"
assert_eq "off turbo" "$(jq -r .no_turbo <<<"$s2")" "0"
assert_eq "off epp" "$(jq -r .epp <<<"$s2")" "balance_performance"
assert_eq "off hz" "$(jq -r .refresh_hz <<<"$s2")" "60.03"
assert_eq "off brightness" "$(jq -r .brightness_pct <<<"$s2")" "25"
assert_eq "off bt_blocked" "$(jq -r .bluetooth_blocked <<<"$s2")" "false"

# Wi-Fi was never touched.
if grep -q 'wifi' "$LOG"; then
  echo "FAIL: wifi must not be touched" >&2
  exit 1
fi

echo "PASS: omarchy-go-mobile tests"
