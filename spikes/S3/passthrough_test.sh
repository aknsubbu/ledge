#!/bin/bash
# S3 passthrough test: byte-identity (4 fixtures), added latency (100 runs), kill-mid-write.
# Writes out/passthrough-report.json. Safe: only touches spikes/S3/out/.
set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="$DIR/out"; WORK="$OUT/passthrough"; N="${N:-100}"
rm -rf "$WORK"; mkdir -p "$WORK/cap"
FIX="$DIR/fixtures"; STDIN="$FIX/stdin-sample.json"
# optional 5th fixture: the user's real statusLine command (produced by user_statusline.sh)
ORIGS=("$FIX"/orig-*.cmd)
[ -f "$OUT/user-statusline.cmd" ] && ORIGS+=("$OUT/user-statusline.cmd")
fail=0; ident_json=""
for o in "${ORIGS[@]}"; do
  name="$(basename "$o" .cmd)"
  sh -c "$(cat "$o")" < "$STDIN" > "$WORK/$name.direct" 2> "$WORK/$name.direct.err"; dc=$?
  LEDGE_S3_ORIG="$o" LEDGE_S3_OUT="$WORK/cap" "$DIR/wrapper.sh" < "$STDIN" > "$WORK/$name.wrapped" 2> "$WORK/$name.wrapped.err"; wc=$?
  if cmp -s "$WORK/$name.direct" "$WORK/$name.wrapped" && cmp -s "$WORK/$name.direct.err" "$WORK/$name.wrapped.err" && [ $dc -eq $wc ]; then r=true; else r=false; fail=1; fi
  # tee copy must equal stdin
  last="$(ls -t "$WORK"/cap/statusline-*.json | head -1)"
  cmp -s "$last" "$STDIN" && tee_ok=true || { tee_ok=false; fail=1; }
  bytes=$(wc -c < "$WORK/$name.direct" | tr -d ' ')
  echo "[$name] byte-identical=$r tee-copy-exact=$tee_ok exit=$dc/$wc bytes=$bytes"
  ident_json="$ident_json\"$name\":{\"byte_identical\":$r,\"tee_exact\":$tee_ok,\"bytes\":$bytes},"
done
echo "[latency] $N runs direct vs wrapped (interleaved)..."
lat="$(python3 "$DIR/bench.py" "$N" "$STDIN" "$DIR/wrapper.sh" "$FIX/orig-ansi.cmd" "$WORK/cap")"
echo "$lat"
# kill-mid-write: slow producer, wrapper killed while still reading
kill_json=""
for sig in TERM KILL; do
  rm -rf "$WORK/kill-$sig"; mkdir -p "$WORK/kill-$sig"
  ( printf '{"a":'; sleep 3; printf '1}' ) | LEDGE_S3_ORIG="$FIX/orig-ascii.cmd" LEDGE_S3_OUT="$WORK/kill-$sig" "$DIR/wrapper.sh" > /dev/null 2>&1 &
  sleep 0.7
  pid="$(pgrep -f "$DIR/wrapper.sh" | head -1)"
  [ -n "$pid" ] && kill -$sig "$pid" 2>/dev/null
  sleep 0.3
  wait 2>/dev/null   # producer finishes -> cat sees EOF -> trap (if any) runs
  sleep 0.3
  finals=$(ls "$WORK/kill-$sig" 2>/dev/null | grep -c '^statusline-.*\.json$')
  tmps=$(ls -A "$WORK/kill-$sig" 2>/dev/null | grep -c '^\.tmp\.')
  [ "${finals:-0}" -eq 0 ] && ok=true || { ok=false; fail=1; }
  echo "[kill-$sig] killed_pid=${pid:-none} partial_final_files=$finals leftover_tmp=$tmps no_partial_final=$ok"
  kill_json="$kill_json\"$sig\":{\"killed\":$([ -n "$pid" ] && echo true || echo false),\"final_files\":$finals,\"leftover_tmp\":$tmps,\"no_partial_final\":$ok},"
done
printf '{"byte_identity":{%s},"latency":%s,"kill":{%s},"all_pass":%s}\n' "${ident_json%,}" "$lat" "${kill_json%,}" "$([ $fail -eq 0 ] && echo true || echo false)" > "$OUT/passthrough-report.json"
echo "report: $OUT/passthrough-report.json  all_pass=$([ $fail -eq 0 ] && echo true || echo false)"
exit $fail
