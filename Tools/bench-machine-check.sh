#!/bin/sh
# Checks a Mac against design plan §8 "环境要求" before benchmarks run (M2-26), and prints the
# machine details that go into the report. It changes no settings.
#
#   Tools/bench-machine-check.sh [--strict]
#
# With --strict it exits 1 when a condition fails (the benchmark Mac's runner uses this; on
# GitHub's shared Macs the conditions are only printed).
set -u
strict=0; [ "${1:-}" = "--strict" ] && strict=1
fail=0
note() { printf '%-22s %s\n' "$1" "$2"; }
bad() { note "$1" "$2  <-- not ready"; fail=1; }

note "macOS" "$(sw_vers -productVersion) ($(sw_vers -buildVersion))"
note "model" "$(sysctl -n hw.model)"
note "chip" "$(sysctl -n machdep.cpu.brand_string)"
note "memory" "$(( $(sysctl -n hw.memsize) / 1073741824 )) GB"
note "git" "$(git --version)"
note "free disk" "$(df -h "$HOME" | awk 'NR==2 {print $4}')"

power=$(pmset -g batt | head -n 1)
case "$power" in
  *"AC Power"*) note "power" "AC" ;;
  *) bad "power" "$power" ;;
esac
if pmset -g | grep -q 'lowpowermode *1'; then bad "low power mode" "on"; else note "low power mode" "off"; fi
thermal=$(pmset -g therm 2>/dev/null | grep -i 'CPU_Speed_Limit' | awk '{print $NF}')
if [ -n "$thermal" ] && [ "$thermal" != "100" ]; then bad "CPU speed limit" "$thermal%"; else note "CPU speed limit" "${thermal:-100}%"; fi
if mdutil -s / 2>/dev/null | grep -qi 'indexing enabled'; then
  if pgrep -q mds_stores && [ "$(ps -o %cpu= -p "$(pgrep mds_stores | head -n 1)" | cut -d. -f1)" -gt 20 ]; then
    bad "Spotlight" "indexing now"
  else
    note "Spotlight" "idle"
  fi
else
  note "Spotlight" "indexing off"
fi
apps=$(osascript -e 'tell application "System Events" to count (every process whose background only is false)' 2>/dev/null || echo "?")
note "foreground apps" "$apps"

if [ "$fail" -eq 1 ] && [ "$strict" -eq 1 ]; then
  echo "This Mac is not ready for benchmarks (design plan §8)."
  exit 1
fi
exit 0
