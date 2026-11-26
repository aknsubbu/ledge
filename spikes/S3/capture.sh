#!/bin/bash
# S3 capture: statusLine command. Writes stdin atomically to out/statusline-<ns>.json,
# a sidecar out/env-<ns>.txt (selected env only) and prints "S3".
DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="${LEDGE_S3_OUT:-$DIR/out}"
mkdir -p "$OUT"
tmp="$(mktemp "$OUT/.tmp.XXXXXX")" || exit 0
trap 'rm -f "$tmp" "$tmp.env"' TERM INT HUP
cat > "$tmp"
ns="$(perl -MTime::HiRes=time -e 'printf "%d", time*1e9')-$$"
{
  for v in COLUMNS LINES TERM TERM_PROGRAM; do
    printf '%s=%s\n' "$v" "${!v-<unset>}"
  done
  env | grep -E '^CLAUDE[A-Z_]*=' | sed -E 's/=.*/=<set>/'
  printf 'PWD=%s\nARGC=%s\n' "$PWD" "$#"
} > "$tmp.env"
mv -f "$tmp.env" "$OUT/env-$ns.txt"
mv -f "$tmp" "$OUT/statusline-$ns.json"
printf 'S3\n'
