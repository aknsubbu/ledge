#!/bin/bash
# bisect.sh: when does a one-shot `do script` (text + CR) stop submitting? Tries ASCII lengths, then charset variants.
source "$(dirname "$0")/run.sh"
try() { # try <label> <textfile>
  local label="$1" file="$2" n0 s0; n0=$(oracle_count UserPromptSubmit); s0=$(oracle_count Stop)
  "$S2/inject.sh" argv "$S2_TTY" "$file" >> "$OUT/inject.log" 2>&1
  if wait_count UserPromptSubmit $((n0+1)) 6; then r=submitted-by-injected-CR; else
     "$S2/inject.sh" argv "$S2_TTY" /dev/null >> "$OUT/inject.log" 2>&1   # separate bare CR
     if wait_count UserPromptSubmit $((n0+1)) 6; then r=needed-second-Enter; else r=NOT-SUBMITTED; fi; fi
  echo "bisect $label bytes=$(wc -c < "$file") -> $r" | tee -a "$OUT/bisect.log"
  wait_count Stop $((s0+1)) 40 >/dev/null
}
mk() { printf 'Reply OK only. %s' "$(printf "%${2}s" | tr ' ' "$3")" > "$OUT/cases/bis-$1.txt"; }
[ "${BASH_SOURCE[0]}" != "$0" ] && return 0
mk ascii60 45 x; mk ascii120 105 x; mk ascii250 235 x
for l in ascii60 ascii120 ascii250; do try $l "$OUT/cases/bis-$l.txt"; done
printf 'Reply OK only. ü' > "$OUT/cases/bis-uuml.txt"; try short-uuml "$OUT/cases/bis-uuml.txt"
printf 'Reply OK only. 😀' > "$OUT/cases/bis-emoji.txt"; try short-emoji "$OUT/cases/bis-emoji.txt"
printf 'Reply OK only. say "hi" $HOME' > "$OUT/cases/bis-punct.txt"; try short-punct "$OUT/cases/bis-punct.txt"
