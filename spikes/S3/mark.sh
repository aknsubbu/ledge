#!/bin/bash
# Hook helper: records an event timestamp (hook event name from stdin JSON) to out/marks.tsv.
DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="${LEDGE_S3_OUT:-$DIR/out}"
mkdir -p "$OUT"
ev="$(cat | sed -n 's/.*"hook_event_name" *: *"\([A-Za-z]*\)".*/\1/p' | head -1)"
ns="$(perl -MTime::HiRes=time -e 'printf "%d", time*1e9')"
printf '%s\t%s\n' "$ns" "${ev:-unknown}" >> "$OUT/marks.tsv"
exit 0
