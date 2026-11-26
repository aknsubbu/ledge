#!/bin/bash
# Prototype of the product statusline wrapper: spool stdin atomically into out/, then run the
# "original" statusline command with identical stdin; stdout/stderr/exit pass through (exec).
# Kept fork-light on purpose (latency budget): no perl/mktemp/cp, file ordering = mtime + pid.
# LEDGE_S3_ORIG = file containing the original command text. LEDGE_S3_OUT = capture dir.
DIR="${BASH_SOURCE%/*}"
OUT="${LEDGE_S3_OUT:-$DIR/out}"
ORIG="${LEDGE_S3_ORIG:-$DIR/orig.cmd}"
[ -d "$OUT" ] || mkdir -p "$OUT"
tmp="$OUT/.tmp.$$.$RANDOM"
trap 'rm -f "$tmp"; exit 143' TERM INT HUP
cat > "$tmp"
final="$OUT/statusline-$$-$RANDOM.json"
mv -f "$tmp" "$final"
trap - TERM INT HUP
cmd="$(<"$ORIG")"
exec sh -c "$cmd" < "$final"
