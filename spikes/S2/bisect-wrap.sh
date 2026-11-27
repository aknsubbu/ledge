#!/bin/bash
# bisect-wrap.sh: at what injected size does claude start wrapping the prompt in <pasted_content> tags? (two-step: text, 0.5 s, bare Enter)
source "$(dirname "$0")/bisect.sh"
for n in 300 600 800 1000 1100; do
  printf 'Reply OK only. %s' "$(printf "%$((n-15))s" | tr ' ' 'y')" > "$OUT/cases/wrap-$n.txt"
  n0=$(oracle_count UserPromptSubmit); s0=$(oracle_count Stop)
  "$S2/inject.sh" argv "$S2_TTY" "$OUT/cases/wrap-$n.txt" >> "$OUT/inject.log" 2>&1; sleep 0.5
  "$S2/inject.sh" argv "$S2_TTY" /dev/null >> "$OUT/inject.log" 2>&1
  wait_count UserPromptSubmit $((n0+1)) 15; sleep 1
  f="$(oracle_files UserPromptSubmit | tail -1)"; prompt_of "$f" > "$OUT/cases/wrap-$n.got"
  if cmp -s "$OUT/cases/wrap-$n.txt" "$OUT/cases/wrap-$n.got"; then r=byte-identical; else r="DIFFERS got=$(wc -c < "$OUT/cases/wrap-$n.got") tags=$(grep -c pasted_content "$OUT/cases/wrap-$n.got")"; fi
  echo "wrap $n bytes -> $r  (new UserPromptSubmit=$(( $(oracle_count UserPromptSubmit) - n0 )))" | tee -a "$OUT/bisect.log"
  wait_count Stop $((s0+1)) 40 >/dev/null
done
