#!/bin/bash
# Human observation recorder. Run it in the SECOND terminal tab right after you press the answer key
# (so the timestamp is close to the moment you answered), or at the end of a scenario.
# Usage: obs.sh <scenario-label> <key>=<value> [<key>=<value> ...]
# Keys used by RUNBOOK.md: dialog_during_hook (yes|no) | dialog_after_hook (yes|no|n/a) | answered (yes|no) |
#   answered_key (e.g. 1) | claude_said (free text, quote it) | turn_stopped (yes|no) | note
# Automatically records whether /tmp/ledge-s1.txt exists (did the tool run?).
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${LEDGE_S1_OUT:-$HERE/out}"
[ $# -ge 2 ] || { echo "usage: $0 <scenario-label> key=value [key=value...]"; exit 2; }
for a in "$@"; do case "$a" in *YES_OR_NO*) echo "replace YES_OR_NO with yes or no and rerun"; exit 2;; esac; done
mkdir -p "$OUT"
ns=$(perl -MTime::HiRes=time -e 'printf "%d", time*1e9')
label="$1"; shift
ran="no"; [ -f /tmp/ledge-s1.txt ] && ran="yes"
{
  printf 'scenario=%s\nns=%s\ntool_ran=%s\n' "$label" "$ns" "$ran"
  for kv in "$@"; do printf '%s\n' "$kv"; done
} > "$OUT/$ns-OBS-$label"
echo "recorded OBS-$label (tool_ran=$ran)"
