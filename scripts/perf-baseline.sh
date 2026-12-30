#!/bin/bash
# Records Drawer's performance numbers on the installed build (/Applications/Drawer.app).
#
# ON SCREEN ONLY: this quits and relaunches Drawer and opens and closes the drawer.
# Run it only when Tom is away from the Mac, from a terminal with Accessibility access,
# and leave the drawer as it was.
#
#   scripts/perf-baseline.sh [runs]     # default 5 runs; prints median, min and max
#
# Measures: launch time (open -> first signpost), resident memory (footprint),
# idle CPU over 60 s, and the close read time (the debug line the close path logs).
# Close read time needs the drawer to be closed and opened by hand (or by the script
# you use for that) while this runs; the script only collects the log lines.
set -euo pipefail

RUNS="${1:-5}"
APP=/Applications/Drawer.app
SUBSYSTEM='subsystem == "co.pressware.drawer"'
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

stats() { # prints "median min max" for numbers on stdin
  sort -n | awk '{a[NR]=$1} END {if (NR==0) {print "n/a n/a n/a"; exit}
    m=(NR%2)?a[(NR+1)/2]:(a[NR/2]+a[NR/2+1])/2; printf "%.3f %.3f %.3f\n", m, a[1], a[NR]}'
}

echo "Date: $(date '+%Y-%m-%d %H:%M')  macOS: $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
echo "Hardware: $(sysctl -n hw.model), $(sysctl -n machdep.cpu.brand_string)"
echo "Displays: $(system_profiler SPDisplaysDataType 2>/dev/null | grep -c 'Resolution:')"
echo "Drawer: $(defaults read "$APP/Contents/Info" CFBundleShortVersionString) ($(defaults read "$APP/Contents/Info" CFBundleVersion))"
echo "Runs: $RUNS"

launch=(); mem=(); cpu=()
for _ in $(seq "$RUNS"); do
  pkill -x Drawer || true; sleep 2
  /usr/bin/log stream --level debug --signpost --predicate "$SUBSYSTEM AND category == \"perf\"" > "$WORK/launch.log" &
  LOGPID=$!
  sleep 1
  start=$(python3 -c 'import time; print(time.time())')
  open "$APP"
  until pgrep -x Drawer >/dev/null; do sleep 0.05; done
  until grep -q 'launchToFirstItem.*end\|end.*launchToFirstItem' "$WORK/launch.log" 2>/dev/null; do sleep 0.05; done
  end=$(python3 -c 'import time; print(time.time())')
  kill "$LOGPID" 2>/dev/null || true
  launch+=("$(python3 -c "print($end - $start)")")
  sleep 5
  # Resident (phys_footprint) memory in MB.
  mem+=("$(footprint -p Drawer 2>/dev/null | awk '/Footprint:/ {v=$2; u=$3; if (u ~ /GB/) v*=1024; else if (u ~ /KB/) v/=1024; print v; exit}')")
  # Idle CPU: average %CPU over 60 s.
  pid=$(pgrep -x Drawer)
  cpu+=("$(top -l 2 -s 60 -pid "$pid" -stats cpu | awk 'NF==1 && $1+0==$1 {v=$1} END {print v}')")
done

echo "Launch to first item (s)  median/min/max: $(printf '%s\n' "${launch[@]}" | stats)"
echo "Resident memory (MB)      median/min/max: $(printf '%s\n' "${mem[@]}" | stats)"
echo "Idle CPU over 60 s (%)    median/min/max: $(printf '%s\n' "${cpu[@]}" | stats)"

echo
echo "Close read time: close and open the drawer $RUNS times, then run:"
echo "  /usr/bin/log show --last 10m --level debug --predicate '$SUBSYSTEM' | grep 'menu bar read for a close'"
echo "and enter the 'took N s' values as median/min/max."
echo "Per-call times (displays, clocks, refreshRestriction) are signposts: record with"
echo "  xcrun xctrace record --template 'os_signpost' --attach Drawer --time-limit 60s --output drawer.trace"
