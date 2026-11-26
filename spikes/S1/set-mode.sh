#!/bin/bash
# Usage: set-mode.sh <scenario-label> <mode>
# Sets the probe mode, clears /tmp/ledge-s1.txt (the tool-ran oracle) and drops a SCENARIO marker in out/.
# Modes: none | allow | deny | deny-interrupt | exit1 | exit2 | sleep:<N>[:none|allow|deny|exit1]
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${LEDGE_S1_OUT:-$HERE/out}"
MODE_FILE="${LEDGE_S1_MODE_FILE:-$HERE/mode}"
[ $# -eq 2 ] || { echo "usage: $0 <scenario-label e.g. B> <mode>"; exit 2; }
mkdir -p "$OUT"
case "$2" in
  none|allow|deny|deny-interrupt|exit1|exit2|sleep:[0-9]*) ;;
  *) echo "bad mode: $2"; exit 2 ;;
esac
printf '%s' "$2" > "$MODE_FILE"
rm -f /tmp/ledge-s1.txt
ns=$(perl -MTime::HiRes=time -e 'printf "%d", time*1e9')
printf 'scenario=%s\nmode=%s\nns=%s\n' "$1" "$2" "$ns" > "$OUT/$ns-SCENARIO-$1"
echo "scenario $1: mode=$2 (cleared /tmp/ledge-s1.txt). Now send the prompt in the claude tab."
