#!/bin/bash
# S1 probe hook. Usage (from settings.json): probe.sh <EventName>
# Reads spikes/S1/mode (none|allow|deny|deny-interrupt|exit1|exit2|sleep:<N>[:none|allow|deny|exit1]).
# Only the PermissionRequest event obeys the mode; all other events just log and exit 0.
# Env override for tests: LEDGE_S1_OUT (output dir), LEDGE_S1_MODE_FILE.
# Logging only; this script never touches anything outside the out dir.

T0=$(perl -MTime::HiRes=time -e 'printf "%d", time*1e9')   # first thing: timestamp
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${LEDGE_S1_OUT:-$HERE/out}"
MODE_FILE="${LEDGE_S1_MODE_FILE:-$HERE/mode}"
mkdir -p "$OUT"

EVENT="${1:-unknown}"
STDIN="$(cat)"
# Prefer the event name from the payload; keep the CLI arg as a fallback.
PAYLOAD_EVENT="$(printf '%s' "$STDIN" | jq -r '.hook_event_name // empty' 2>/dev/null)"
[ -n "$PAYLOAD_EVENT" ] && EVENT="$PAYLOAD_EVENT"
ID="$T0-$EVENT"

MODE="none"
[ -f "$MODE_FILE" ] && MODE="$(tr -d ' \n\r' < "$MODE_FILE")"
[ -z "$MODE" ] && MODE="none"

now_ns() { perl -MTime::HiRes=time -e 'printf "%d", time*1e9'; }

# 1. raw stdin
printf '%s\n' "$STDIN" > "$OUT/$ID.json"

# 2. ancestor chain: pid|ppid|tty|comm(path)|command(argv)
{
  pid=$$
  n=0
  while [ -n "$pid" ] && [ "$pid" -gt 0 ] 2>/dev/null && [ $n -lt 25 ]; do
    row="$(ps -o pid=,ppid=,tty=,comm= -p "$pid" 2>/dev/null | sed 's/^ *//')"
    [ -z "$row" ] && break
    cmd="$(ps -o command= -p "$pid" 2>/dev/null)"
    set -- $row
    ppid="$2"; tty="$3"
    comm="${row#"$1 $2 $3 "}"
    printf '%s|%s|%s|%s|%s\n' "$1" "$ppid" "$tty" "$comm" "$cmd"
    [ "$ppid" = "$pid" ] && break
    pid="$ppid"
    [ "$pid" = "1" ] && break
    n=$((n+1))
  done
} > "$OUT/$ID.ancestors.txt"

# 2b. real executable path of the claude ancestor (proc_pidpath equivalent; basename may NOT be "claude").
# Only on SessionStart so the PermissionRequest path stays fast.
if [ "$EVENT" = "SessionStart" ]; then
  while IFS='|' read -r apid _ _ _ acmd; do
    first="${acmd%% *}"
    if [ "$(basename -- "$first")" = "claude" ]; then
      exe="$(lsof -a -d txt -p "$apid" -Fn 2>/dev/null | sed -n 's/^n//p' | head -1)"
      echo "claude_candidate_pid=$apid exe_path=$exe" >> "$OUT/$ID.exe.txt"
    fi
  done < "$OUT/$ID.ancestors.txt"
fi

# 3. meta (allow-listed env only: never dump the environment, tokens may live there)
{
  echo "start_ns=$T0"
  echo "event=$EVENT"
  echo "mode=$MODE"
  echo "probe_pid=$$"
  echo "probe_ppid=$PPID"
  echo "probe_ppid_tty=$(ps -o tty= -p $PPID 2>/dev/null | tr -d ' ')"
  for v in TERM_PROGRAM TERM_PROGRAM_VERSION TERM_SESSION_ID TERM SHELL PWD CLAUDE_PROJECT_DIR CLAUDECODE CLAUDE_CODE_ENTRYPOINT __CFBundleIdentifier; do
    echo "env.$v=${!v-<unset>}"
  done
  echo "env.CLAUDE_vars_present=$(env | grep -o '^CLAUDE[A-Z_]*' | sort | tr '\n' ',')"
} > "$OUT/$ID.meta.txt"

# 4. kill trap -> marker (sleep in background + wait so traps fire immediately)
SLEEP_PID=""
on_sig() {
  sig="$1"
  K=$(now_ns)
  printf 'id=%s\nevent=%s\nmode=%s\nsignal=%s\nkilled_ns=%s\nstart_ns=%s\nelapsed_ms=%s\n' \
    "$ID" "$EVENT" "$MODE" "$sig" "$K" "$T0" "$(( (K - T0) / 1000000 ))" > "$OUT/$K-KILLED-$sig"
  echo "ppid_at_end=$(ps -o ppid= -p $$ 2>/dev/null | tr -d ' ')" >> "$OUT/$K-KILLED-$sig"
  [ -n "$SLEEP_PID" ] && kill "$SLEEP_PID" 2>/dev/null
  exit 1
}
trap 'on_sig TERM' TERM
trap 'on_sig HUP' HUP
trap 'on_sig INT' INT
trap 'on_sig PIPE' PIPE

finish() { # finish <exit_code> <what we emitted>
  E=$(now_ns)
  printf 'id=%s\nend_ns=%s\nelapsed_ms=%s\nexit_code=%s\nemitted=%s\n' \
    "$ID" "$E" "$(( (E - T0) / 1000000 ))" "$1" "$2" > "$OUT/$ID.end"
  echo "ppid_at_end=$(ps -o ppid= -p $$ 2>/dev/null | tr -d ' ')" >> "$OUT/$ID.end"
  exit "$1"
}

if [ "$EVENT" != "PermissionRequest" ]; then
  finish 0 "nothing(async-event)"
fi

allow_json() { jq -nc '{hookSpecificOutput:{hookEventName:"PermissionRequest",decision:{behavior:"allow"}}}'; }
deny_json()  { jq -nc '{hookSpecificOutput:{hookEventName:"PermissionRequest",decision:{behavior:"deny",message:"LEDGE-S1-DENY-MARKER: denied by the S1 probe hook, not by the user"}}}'; }
deny_int_json() { jq -nc '{hookSpecificOutput:{hookEventName:"PermissionRequest",decision:{behavior:"deny",message:"LEDGE-S1-DENY-MARKER: denied by the S1 probe hook, not by the user",interrupt:true}}}'; }

emit() { # emit <kind>
  case "$1" in
    none)           finish 0 "nothing(exit0)" ;;
    allow)          allow_json; finish 0 "allow-json" ;;
    deny)           deny_json; finish 0 "deny-json" ;;
    deny-interrupt) deny_int_json; finish 0 "deny-interrupt-json" ;;
    exit1)          echo "S1 probe: exit 1 (non-blocking error)" >&2; finish 1 "stderr+exit1" ;;
    exit2)          echo "S1 probe: exit 2 stderr text" >&2; finish 2 "stderr+exit2" ;;
    *)              finish 0 "nothing(unknown-mode:$1)" ;;
  esac
}

case "$MODE" in
  sleep:*)
    rest="${MODE#sleep:}"
    secs="${rest%%:*}"
    after="none"
    [ "$rest" != "$secs" ] && after="${rest#*:}"
    sleep "$secs" &
    SLEEP_PID=$!
    wait "$SLEEP_PID"
    SLEEP_PID=""
    emit "$after"
    ;;
  *) emit "$MODE" ;;
esac
