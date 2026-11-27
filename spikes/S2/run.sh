#!/bin/bash
# S2 driver. Usage: run.sh setup | run.sh case <a|b|c|d|e [esc|ctrlc]|f|g> | run.sh teardown
# (bisect.sh, bisect-fine.sh, bisect-wrap.sh are the size probes; see docs/spikes/S2-terminal-injection.md)
# Opens ONE new Terminal.app window (never touches pre-existing tabs), runs `claude` in the S1 sandbox with the
# S1 probe as oracle (logs to spikes/S2/out/oracle), injects with `do script`, records evidence in spikes/S2/out/.
source "$(dirname "$0")/lib.sh"
mkdir -p "$OUT/oracle" "$OUT/cases" "$OUT/screens"
STATE="$OUT/state.env"; [ -f "$STATE" ] && source "$STATE"
export S2_TTY

oracle_count() { ls "$ORACLE"/*-"$1".json 2>/dev/null | wc -l | tr -d ' '; }
oracle_files() { ls "$ORACLE"/*-"$1".json 2>/dev/null; }
screen() { to 10 osascript -l JavaScript "$S2/read-tab.js" "$S2_TTY" "$@"; }
snap() { screen > "$OUT/screens/$1.txt"; }
claude_pid() { ps -t "${S2_TTY#/dev/}" -o pid=,comm= | awk '$2 ~ /claude$/ {print $1; exit}'; }
wait_screen() { # wait_screen REGEX SECS
  local end=$(( $(date +%s) + $2 )); while [ "$(date +%s)" -lt "$end" ]; do
    screen | grep -Eq "$1" && return 0; sleep 0.5; done; return 1; }
wait_count() { # wait_count EVENT N SECS
  local end=$(( $(date +%s) + $3 )); while [ "$(date +%s)" -lt "$end" ]; do
    [ "$(oracle_count "$1")" -ge "$2" ] && return 0; sleep 0.3; done; return 1; }

# inject <label> <argv|literal> <textfile> : records frontmost before/after, restores it if changed.
inject() {
  local label="$1" mode="$2" file="$3" b a t0 t1
  b="$(front)"; t0=$(now_ms)
  "$S2/inject.sh" "$mode" "$S2_TTY" "$file" >> "$OUT/inject.log" 2>&1; local rc=$?
  t1=$(now_ms); a="$(front)"
  echo "$label mode=$mode rc=$rc ms=$((t1-t0)) front_before=$b front_after=$a" | tee -a "$OUT/focus.log"
  if [ "$b" != "$a" ]; then
    echo "$label FOCUS CHANGED -> restoring $(echo "$b" | jq -r .name)" | tee -a "$OUT/focus.log"
    front_restore "$(echo "$b" | jq -r .pid)"; echo "$label front_restored=$(front)" >> "$OUT/focus.log"
  fi
  return $rc
}

prompt_of() { jq -j .prompt "$1"; }   # exact bytes of the prompt as claude reported them to the hook

setup() {
  [ -f "$STATE" ] && { echo "state exists; run teardown first"; exit 1; }
  : > "$MODE_FILE"; echo allow > "$MODE_FILE"
  local b a; b="$(front)"; echo "setup front_before=$b" | tee -a "$OUT/focus.log"
  local cmd="cd '$SANDBOX' && clear && LEDGE_S1_OUT='$ORACLE' LEDGE_S1_MODE_FILE='$MODE_FILE' claude --setting-sources project,local --settings '$S2/s2-settings.json'"
  local r; r="$(to 20 osascript "$S2/open.applescript" "$cmd")" || { echo "open failed"; exit 1; }
  S2_WIN="${r%%$'\t'*}"; S2_TTY="${r##*$'\t'}"
  if grep -qxF "$S2_TTY" "$OUT/preexisting-ttys.txt"; then echo "FATAL: new tab has a pre-existing tty"; exit 1; fi
  printf 'S2_WIN=%s\nS2_TTY=%s\n' "$S2_WIN" "$S2_TTY" > "$STATE"
  sleep 1; a="$(front)"; echo "setup front_after_open=$a" | tee -a "$OUT/focus.log"
  if [ "$b" != "$a" ]; then front_restore "$(echo "$b" | jq -r .pid)"; echo "setup front_restored=$(front)" | tee -a "$OUT/focus.log"; fi
  log "opened window $S2_WIN tty $S2_TTY"
  wait_screen 'shortcuts|❯|>' 40 || log "WARN claude prompt not seen"
  sleep 3; snap 00-startup
  log "claude pid: $(claude_pid)"; ps -t "${S2_TTY#/dev/}" -o pid,ppid,comm,command | tee "$OUT/tty-ps.txt"
}

teardown() {
  [ -z "$S2_TTY" ] && { echo "no state"; exit 0; }
  printf '/exit' > "$OUT/cases/exit.txt"
  inject exit argv "$OUT/cases/exit.txt"
  sleep 4; snap 99-after-exit; ps -t "${S2_TTY#/dev/}" -o pid,ppid,comm,command | tee "$OUT/tty-ps-after-exit.txt"
  to 15 osascript "$S2/close-tab.applescript" "$S2_WIN" "$S2_TTY" | tee -a "$OUT/run.log"
  sleep 1; to 10 osascript "$S2/tabs.applescript" > "$OUT/tabs-after.txt"; cat "$OUT/tabs-after.txt"
  rm -f "$STATE"
}


# submit_case <label> <argv|literal> <expected-file> : inject, wait for UserPromptSubmit, byte-compare, wait for Stop.
submit_case() {
  local label="$1" mode="$2" file="$3" n0 s0
  n0=$(oracle_count UserPromptSubmit); s0=$(oracle_count Stop)
  snap "$label-before"
  inject "$label" "$mode" "$file"
  if [ -n "$TWOSTEP" ]; then sleep 0.5; : > "$OUT/cases/empty.txt"; inject "$label-enter" argv "$OUT/cases/empty.txt"; fi
  if wait_count UserPromptSubmit $((n0+1)) 20; then
    sleep 1
    local f; f="$(oracle_files UserPromptSubmit | tail -1)"
    prompt_of "$f" > "$OUT/cases/$label.got"
    if cmp -s "$OUT/cases/$label.got" "$file"; then echo "$label RESULT=byte-identical ($(wc -c < "$file") bytes)" | tee -a "$OUT/results.log"
    else echo "$label RESULT=MISMATCH" | tee -a "$OUT/results.log"; { echo "expected:"; xxd "$file"; echo "got:"; xxd "$OUT/cases/$label.got"; } > "$OUT/cases/$label.hexdiff.txt"; fi
    echo "$label UserPromptSubmit_events_new=$(( $(oracle_count UserPromptSubmit) - n0 ))" | tee -a "$OUT/results.log"
  else
    echo "$label RESULT=NO UserPromptSubmit within 20 s" | tee -a "$OUT/results.log"
  fi
  snap "$label-after-inject"
  wait_count Stop $((s0+1)) 60 && echo "$label Stop seen" | tee -a "$OUT/results.log" || echo "$label no Stop in 60 s" | tee -a "$OUT/results.log"
  snap "$label-done"
}
case_a() { submit_case a argv "$OUT/cases/a.txt"; }
case_b() { TWOSTEP=1 submit_case b1-literal literal "$OUT/cases/b.txt"; TWOSTEP=1 submit_case b2-argv argv "$OUT/cases/b.txt"; }
case_d() {  # multi-line: no TWOSTEP, we want to see what the raw LF does
  local n0 s0 mode f; for mode in literal argv; do
    n0=$(oracle_count UserPromptSubmit); s0=$(oracle_count Stop)
    inject "d-$mode" "$mode" "$OUT/cases/d.txt"; sleep 6
    echo "d-$mode new UserPromptSubmit=$(( $(oracle_count UserPromptSubmit) - n0 ))" | tee -a "$OUT/results.log"
    for f in $(oracle_files UserPromptSubmit | tail -$(( $(oracle_count UserPromptSubmit) - n0 ))); do echo "  prompt: $(jq -j .prompt "$f" | xxd -p | tr -d '\n')" | tee -a "$OUT/results.log"; done
    snap "d-$mode-after"; wait_count Stop $((s0+2)) 40 >/dev/null; sleep 2; snap "d-$mode-done"
  done
}
case_g() {  # focus: many bare-Enter injections (harmless on an empty input); only samples taken while Terminal is NOT frontmost count
  : > "$OUT/cases/empty.txt"; local i b a counted=0 changed=0
  : > "$OUT/g.log"
  for i in $(seq 1 15); do
    b="$(front)"; inject "g$i" argv "$OUT/cases/empty.txt" >/dev/null; a="$(front)"
    if [ "$(echo "$b" | jq -r .bundle)" != "com.apple.Terminal" ]; then counted=$((counted+1)); [ "$b" != "$a" ] && changed=$((changed+1)); fi
    echo "g$i before=$(echo "$b" | jq -r .name) after=$(echo "$a" | jq -r .name)" >> "$OUT/g.log"; sleep 2
  done
  echo "g counted(non-Terminal-front)=$counted focus_changed=$changed" | tee -a "$OUT/results.log"
}
sleep_alive() { pgrep -fl "^sleep 40"; }  # the Bash tool has no controlling tty, so ps -t cannot see it
two() { local label="$1" file="$2"; inject "$label" argv "$file"; sleep 0.5; : > "$OUT/cases/empty.txt"; inject "$label-enter" argv "$OUT/cases/empty.txt"; }
# (e) interrupt during a long Bash turn. $1 = esc|ctrlc
case_e() {
  local how="${1:-esc}" n0 pre s0
  rm -f /tmp/ledge-s2-e.start /tmp/ledge-s2-e.end
  echo allow > "$MODE_FILE"; : > "$OUT/cases/empty.txt"
  n0=$(oracle_count UserPromptSubmit); pre=$(oracle_count PreToolUse); s0=$(oracle_count Stop)
  two "e-$how-prompt" "$OUT/cases/e.txt"
  wait_count PreToolUse $((pre+1)) 30 || echo "e-$how no PreToolUse" | tee -a "$OUT/results.log"
  sleep 4; echo "e-$how sleep before: $(sleep_alive | tr '\n' ';') start_marker=$([ -f /tmp/ledge-s2-e.start ] && echo yes || echo no)" | tee -a "$OUT/results.log"
  snap "e-$how-running"
  local post0 pf0; post0=$(oracle_count PostToolUse); pf0=$(oracle_count PostToolUseFailure)
  inject "e-$how-interrupt" "$how" "$OUT/cases/empty.txt"
  sleep 6
  snap "e-$how-after"
  echo "e-$how sleep after: [$(sleep_alive | tr '\n' ';')] end_marker=$([ -f /tmp/ledge-s2-e.end ] && echo yes || echo no) Stop_new=$(( $(oracle_count Stop) - s0 )) PostToolUse_new=$(( $(oracle_count PostToolUse) - post0 )) PostToolUseFailure_new=$(( $(oracle_count PostToolUseFailure) - pf0 ))" | tee -a "$OUT/results.log"
}
# (f) inject while a permission dialog is open
case_f() {
  local pre; rm -f /tmp/ledge-s2-f.txt; echo none > "$MODE_FILE"
  pre=$(oracle_count PermissionRequest)
  two "f-prompt" "$OUT/cases/f.txt"
  wait_count PermissionRequest $((pre+1)) 30 || echo "f no PermissionRequest" | tee -a "$OUT/results.log"
  wait_screen 'Do you want|1\. Yes' 15; sleep 1; snap f-dialog-open
  echo "f dialog_open_screen=$(screen | grep -c '1\. Yes') file_before=$([ -f /tmp/ledge-s2-f.txt ] && echo yes || echo no)" | tee -a "$OUT/results.log"
  inject f-inject argv "$OUT/cases/f-inject.txt"; sleep 4; snap f-after-inject
  echo "f after text-inject: dialog_still_open=$(screen | grep -c '1\. Yes') file=$([ -f /tmp/ledge-s2-f.txt ] && echo yes || echo no) PostToolUse=$(oracle_count PostToolUse)" | tee -a "$OUT/results.log"
  if screen | grep -q '1\. Yes'; then
    inject f-bareEnter argv "$OUT/cases/empty.txt"; sleep 4; snap f-after-bare-enter
    echo "f after bare Enter: dialog_still_open=$(screen | grep -c '1\. Yes') file=$([ -f /tmp/ledge-s2-f.txt ] && echo yes || echo no)" | tee -a "$OUT/results.log"
  fi
  echo allow > "$MODE_FILE"; wait_screen '^❯' 20 >/dev/null
}
case_c() { TWOSTEP=1 submit_case c literal "$OUT/cases/c.txt"; }


[ "${BASH_SOURCE[0]}" != "$0" ] && return 0
case "$1" in
  setup) setup ;;
  teardown) teardown ;;
  case) shift; c="$1"; shift; "case_$c" "$@" ;;
  snap) snap "$2" ;;
  *) echo "usage"; exit 2 ;;
esac
