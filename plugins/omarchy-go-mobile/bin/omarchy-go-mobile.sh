#!/usr/bin/env bash
# Toggle ultra power-saving mode on mahakala without touching Wi-Fi.
set -euo pipefail

SYSFS="${GO_MOBILE_SYSFS_ROOT:-/sys}"
STATE_DIR="${GO_MOBILE_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/go-mobile}"
STATE_FILE="$STATE_DIR/saved.env"
ACTIVE_FILE="$STATE_DIR/active"

PLATFORM_PROFILE="$SYSFS/firmware/acpi/platform_profile"
NO_TURBO="$SYSFS/devices/system/cpu/intel_pstate/no_turbo"
CPUFREQ_GLOB="$SYSFS/devices/system/cpu/cpu*/cpufreq/energy_performance_preference"

pick_sudo() {
  if [[ -n "${GO_MOBILE_SUDO+x}" ]]; then
    printf '%s\n' "$GO_MOBILE_SUDO"
    return
  fi
  if [[ -x /run/privileged/bin/sudo ]]; then
    printf '%s\n' /run/privileged/bin/sudo
  else
    printf '%s\n' sudo
  fi
}

run_root_sh() {
  local sudo_bin
  sudo_bin="$(pick_sudo)"
  if [[ -n "$sudo_bin" ]]; then
    "$sudo_bin" sh -c "$1"
  else
    sh -c "$1"
  fi
}

read_first_line() {
  local path="$1" fallback="${2:-}"
  if [[ -r "$path" ]]; then
    IFS= read -r line <"$path" || true
    printf '%s' "${line:-$fallback}"
  else
    printf '%s' "$fallback"
  fi
}

is_active() {
  if [[ -f "$ACTIVE_FILE" ]]; then
    return 0
  fi
  local profile turbo
  profile="$(read_first_line "$PLATFORM_PROFILE" "")"
  turbo="$(read_first_line "$NO_TURBO" "")"
  [[ "$profile" == "quiet" && "$turbo" == "1" ]]
}

get_monitor_info() {
  if ! command -v hyprctl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
    return 1
  fi
  hyprctl -j monitors 2>/dev/null | jq -r '
    (.[] | select(.name | startswith("eDP"))) // .[0] // empty
    | "\(.width)x\(.height)@" as $prefix
    | [
        .name,
        "\(.width)x\(.height)@\((.refreshRate * 100 | round) / 100)",
        (.scale | tostring),
        ((.availableModes // []) | map(select(startswith($prefix))) | sort_by(split("@")[1] | sub("Hz$"; "") | tonumber) | .[0] // "")
      ]
    | @tsv
  ' 2>/dev/null
}

set_monitor_mode() {
  local output="$1" mode="$2" scale="${3:-1}"
  [[ -n "$output" && -n "$mode" ]] || return 0
  mode="${mode%Hz}"
  if command -v hyprctl >/dev/null 2>&1; then
    hyprctl eval "hl.monitor({ output = \"$output\", mode = \"$mode\", position = \"0x0\", scale = $scale })" >/dev/null 2>&1 || true
  fi
}

get_brightness_raw() {
  if command -v brightnessctl >/dev/null 2>&1; then
    brightnessctl get 2>/dev/null || true
  fi
}

get_brightness_pct() {
  if command -v brightnessctl >/dev/null 2>&1; then
    local cur max
    cur="$(brightnessctl get 2>/dev/null || echo 0)"
    max="$(brightnessctl max 2>/dev/null || echo 0)"
    if [[ "$max" =~ ^[0-9]+$ ]] && ((max > 0)); then
      awk -v c="$cur" -v m="$max" 'BEGIN { printf "%d", (c * 100 / m) + 0.5 }'
      return
    fi
  fi
  printf '0'
}

is_bluetooth_blocked() {
  if command -v rfkill >/dev/null 2>&1; then
    if rfkill list bluetooth 2>/dev/null | grep -q 'Soft blocked: yes'; then
      printf 'true'
      return
    fi
  fi
  printf 'false'
}

read_battery_metrics() {
  local bat=""
  for candidate in "$SYSFS"/class/power_supply/BAT*; do
    if [[ -d "$candidate" ]]; then
      bat="$candidate"
      break
    fi
  done

  if [[ -z "$bat" ]]; then
    printf '0\t0.0\t0.0\n'
    return
  fi

  local cap power_uw volt_uv curr_ua energy_uwh charge_uah
  cap="$(read_first_line "$bat/capacity" "0")"
  power_uw="$(read_first_line "$bat/power_now" "")"
  volt_uv="$(read_first_line "$bat/voltage_now" "0")"
  curr_ua="$(read_first_line "$bat/current_now" "0")"
  energy_uwh="$(read_first_line "$bat/energy_now" "")"
  charge_uah="$(read_first_line "$bat/charge_now" "0")"

  awk -v cap="$cap" -v p="$power_uw" -v v="$volt_uv" -v c="$curr_ua" -v e="$energy_uwh" -v q="$charge_uah" '
    BEGIN {
      watts = (p != "" && p + 0 > 0) ? (p / 1e6) : ((v / 1e6) * (c / 1e6))
      wh = (e != "" && e + 0 > 0) ? (e / 1e6) : ((v / 1e6) * (q / 1e6))
      hours = (watts > 0.2) ? (wh / watts) : 0.0
      printf "%d\t%.1f\t%.1f\n", cap + 0, watts, hours
    }
  '
}

notify_user() {
  local title="$1" body="$2"
  if [[ "${GO_MOBILE_NO_NOTIFY:-0}" == "1" ]]; then
    return 0
  fi
  if command -v omarchy-notification-send >/dev/null 2>&1; then
    omarchy-notification-send "$title" "$body" >/dev/null 2>&1 || true
  fi
}

cmd_status() {
  local active="false"
  if is_active; then
    active="true"
  fi

  local profile turbo epp cap watts hours bt_blocked bright_pct
  profile="$(read_first_line "$PLATFORM_PROFILE" "unknown")"
  turbo="$(read_first_line "$NO_TURBO" "0")"
  epp="$(read_first_line "$SYSFS/devices/system/cpu/cpu0/cpufreq/energy_performance_preference" "unknown")"
  IFS=$'\t' read -r cap watts hours < <(read_battery_metrics)
  bt_blocked="$(is_bluetooth_blocked)"
  bright_pct="$(get_brightness_pct)"

  local mon_out="" mon_mode="" mon_scale="1" mon_low="" refresh_hz="0"
  if IFS=$'\t' read -r mon_out mon_mode mon_scale mon_low < <(get_monitor_info); then
    refresh_hz="${mon_mode#*@}"
  fi

  jq -cn \
    --argjson active "$active" \
    --argjson watts "$watts" \
    --argjson capacity "$cap" \
    --argjson hours "$hours" \
    --arg platform_profile "$profile" \
    --argjson no_turbo "${turbo:-0}" \
    --arg epp "$epp" \
    --arg refresh_hz "$refresh_hz" \
    --argjson brightness_pct "${bright_pct:-0}" \
    --argjson bluetooth_blocked "$bt_blocked" \
    '{
      active: $active,
      watts: $watts,
      capacity: $capacity,
      hours: $hours,
      platform_profile: $platform_profile,
      no_turbo: $no_turbo,
      epp: $epp,
      refresh_hz: $refresh_hz,
      brightness_pct: $brightness_pct,
      bluetooth_blocked: $bluetooth_blocked
    }'
}

cmd_on() {
  mkdir -p "$STATE_DIR"

  if [[ ! -f "$STATE_FILE" ]]; then
    local saved_profile saved_turbo saved_epp saved_bright saved_bt
    saved_profile="$(read_first_line "$PLATFORM_PROFILE" "balanced")"
    saved_turbo="$(read_first_line "$NO_TURBO" "0")"
    saved_epp="$(read_first_line "$SYSFS/devices/system/cpu/cpu0/cpufreq/energy_performance_preference" "balance_performance")"
    saved_bright="$(get_brightness_raw)"
    saved_bt="$(is_bluetooth_blocked)"

    local mon_out="" mon_mode="" mon_scale="1" mon_low=""
    IFS=$'\t' read -r mon_out mon_mode mon_scale mon_low < <(get_monitor_info || true)

    {
      printf 'SAVED_PROFILE=%q\n' "$saved_profile"
      printf 'SAVED_TURBO=%q\n' "$saved_turbo"
      printf 'SAVED_EPP=%q\n' "$saved_epp"
      printf 'SAVED_BRIGHTNESS=%q\n' "$saved_bright"
      printf 'SAVED_BT_BLOCKED=%q\n' "$saved_bt"
      printf 'SAVED_MON_OUT=%q\n' "$mon_out"
      printf 'SAVED_MON_MODE=%q\n' "$mon_mode"
      printf 'SAVED_MON_SCALE=%q\n' "$mon_scale"
      printf 'SAVED_MON_LOW=%q\n' "$mon_low"
    } >"$STATE_FILE"
  fi

  local root_cmd=""
  if [[ -e "$PLATFORM_PROFILE" ]]; then
    root_cmd+="echo quiet > '$PLATFORM_PROFILE'; "
  fi
  if [[ -e "$NO_TURBO" ]]; then
    root_cmd+="echo 1 > '$NO_TURBO'; "
  fi
  root_cmd+="for f in $CPUFREQ_GLOB; do [ -e \"\$f\" ] && echo power > \"\$f\"; done"
  run_root_sh "$root_cmd"

  local mon_out="" mon_mode="" mon_scale="1" mon_low=""
  if IFS=$'\t' read -r mon_out mon_mode mon_scale mon_low < <(get_monitor_info || true); then
    if [[ -n "$mon_low" && "$mon_low" != "$mon_mode" ]]; then
      set_monitor_mode "$mon_out" "$mon_low" "$mon_scale"
    fi
  fi

  if command -v brightnessctl >/dev/null 2>&1; then
    local cur_pct
    cur_pct="$(get_brightness_pct)"
    if ((cur_pct > 15)); then
      brightnessctl set 15% >/dev/null 2>&1 || true
    fi
  fi

  if command -v rfkill >/dev/null 2>&1; then
    rfkill block bluetooth >/dev/null 2>&1 || true
  fi

  : >"$ACTIVE_FILE"
  notify_user "Go Mobile" "Time to go mobile."
}

cmd_off() {
  local SAVED_PROFILE="balanced"
  local SAVED_TURBO="0"
  local SAVED_EPP="balance_performance"
  local SAVED_BRIGHTNESS=""
  local SAVED_BT_BLOCKED="false"
  local SAVED_MON_OUT=""
  local SAVED_MON_MODE=""
  local SAVED_MON_SCALE="1"

  if [[ -f "$STATE_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$STATE_FILE"
  fi

  local root_cmd=""
  if [[ -e "$PLATFORM_PROFILE" ]]; then
    root_cmd+="echo '$SAVED_PROFILE' > '$PLATFORM_PROFILE'; "
  fi
  if [[ -e "$NO_TURBO" ]]; then
    root_cmd+="echo '$SAVED_TURBO' > '$NO_TURBO'; "
  fi
  root_cmd+="for f in $CPUFREQ_GLOB; do [ -e \"\$f\" ] && echo '$SAVED_EPP' > \"\$f\"; done"
  run_root_sh "$root_cmd"

  if [[ -n "$SAVED_MON_OUT" && -n "$SAVED_MON_MODE" ]]; then
    set_monitor_mode "$SAVED_MON_OUT" "$SAVED_MON_MODE" "$SAVED_MON_SCALE"
  fi

  if [[ -n "$SAVED_BRIGHTNESS" ]] && command -v brightnessctl >/dev/null 2>&1; then
    brightnessctl set "$SAVED_BRIGHTNESS" >/dev/null 2>&1 || true
  fi

  if [[ "$SAVED_BT_BLOCKED" == "false" ]] && command -v rfkill >/dev/null 2>&1; then
    rfkill unblock bluetooth >/dev/null 2>&1 || true
  fi

  rm -f "$ACTIVE_FILE" "$STATE_FILE"
  notify_user "Go Mobile" "Standard power restored."
}

cmd_toggle() {
  if is_active; then
    cmd_off
  else
    cmd_on
  fi
}

case "${1:-status}" in
  status) cmd_status ;;
  on) cmd_on ;;
  off) cmd_off ;;
  toggle) cmd_toggle ;;
  *)
    echo "Usage: omarchy-go-mobile {status|on|off|toggle}" >&2
    exit 2
    ;;
esac
