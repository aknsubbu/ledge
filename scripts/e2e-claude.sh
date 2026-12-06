#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
here="$repo/spikes/sandbox/e2e"
source "$repo/scripts/lib/e2e-common.sh"
if [ "${1:-}" != --fake ]; then
  echo 'HUMAN GATE: Real Claude and Terminal verification requires the owner. Run --fake for temporary fixture checks.'
  exit 2
fi

_ledge_seed_fixture() {
  jq -e --argjson timeout "$LEDGE_E2E_APPROVAL_TIMEOUT" '
    .approvalTimeoutSec = $timeout | .onApprovalTimeout = "fallthrough"' "$1/settings.json" > "$1/settings.next"
  mv "$1/settings.next" "$1/settings.json"
}
ledge_seed_home() { _ledge_seed_fixture "$1"; }
run="$(mktemp -d /tmp/ledge-claude.XXXXXX)"
held_pid=
export LEDGE_E2E_APPROVAL_TIMEOUT=10
export LEDGE_HOOK_MAX_WAIT=20
cleanup() {
  if [ -n "$held_pid" ]; then
    kill "$held_pid" 2>/dev/null || true
    wait "$held_pid" 2>/dev/null || true
  fi
  ledge_stop
  rm -rf -- "$run"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
ledge_start --as-dev
listeners="$(lsof -nP -a -iTCP -sTCP:LISTEN -p "$LEDGE_PID" -Fn | awk '/^n/ {print substr($0, 2)}')"
test "$listeners" = "127.0.0.1:$LEDGE_PORT"
echo 'PASS S-12 isolated default HTTP listener is loopback-only'
app="${LEDGE_APP_BUNDLE:-$repo/build/Ledge.app}"
"$here/render-settings.sh" "$run" "$app"
settings="$run/.claude/settings.json"
jq -e --argjson timeout "$LEDGE_E2E_APPROVAL_TIMEOUT" '
       .hooks.PermissionRequest[0].hooks[0].timeout > $timeout and
       (.hooks.SessionStart[0].hooks[0].async == true)' "$settings" >/dev/null

session=00000000-0000-4000-8000-000000000001
other=00000000-0000-4000-8000-000000000002
sentinel="LEDGE_SENTINEL_$(uuidgen)"
payload() {
  jq --arg cwd "$run" --arg session "${2:-$session}" --arg prompt "${3:-fixture}" --arg sentinel "$sentinel" \
    '.payload | .cwd = $cwd | .session_id = $session | .prompt_id = $prompt
      | del(.transcript_path, .scratchpad_dir)
      | if .tool_input then .tool_input = {command:("printf " + $sentinel)} else . end
      | if has("prompt") then .prompt = $sentinel else . end
      | if has("last_assistant_message") then .last_assistant_message = $sentinel else . end' \
    "$repo/contracts/fixtures/hooks/$1.json"
}
emit() {
  payload "$@" | "$here/fake-claude.sh" "$settings" "$1"
}
request() {
  payload PermissionRequest "$session" "$1" > "$run/request"
  "$here/fake-claude.sh" "$settings" PermissionRequest < "$run/request" > "$run/reply" &
  held_pid=$!
  ledge_wait '.claude.data.approvals | any(.state == "pending")' 2
  approval="$(ledge_slice claude | jq -er '.data.approvals[] | select(.state == "pending").id')"
  ledge_slice claude | jq -e --arg id "$approval" '
    .data as $d | ($d.approvals[] | select(.id == $id)) as $a |
    $a.state == "pending" and (now - $a.createdAt <= 2) and
    any($d.sessions[]; .id == $a.sessionId and .status == "needsYou")' >/dev/null
}
decide() {
  ledge_api POST /api/actions/claude.decide "$(jq -nc --arg id "$approval" --arg decision "$1" \
    '{approvalId:$id,decision:$decision}')" | jq -e '.ok == true' >/dev/null
}
join_hook() { wait "$held_pid"; held_pid=; }
approval_state() {
  ledge_wait ".claude.data.approvals | any(.id == \"$approval\" and .state == \"$1\")" 3
}

emit SessionStart
emit SessionStart "$other"
emit UserPromptSubmit
request fixture-allow
decide allow
join_hook
if jq -e '.hookSpecificOutput.decision.behavior == "allow"' "$run/reply" >/dev/null; then
  touch "$run/allowed"
fi
test -f "$run/allowed"
approval_state allowed
emit Stop
ledge_wait ".claude.data.sessions | any(.id == \"$session\" and .status == \"done\")" 3
echo 'PASS 01 temporary shim allow and done'
ledge_wait ".claude.data.sessions | any(.id == \"$other\" and .status == \"idle\")" 2
echo 'PASS 05 distinct fixture sessions; other session remains idle'

request fixture-deny
decide deny
join_hook
jq -e '.hookSpecificOutput.decision.behavior == "deny"' "$run/reply" >/dev/null
approval_state denied
echo 'PASS 02 temporary shim deny'

request fixture-timeout
started=$SECONDS
join_hook
test ! -s "$run/reply"
elapsed=$((SECONDS - started))
test "$elapsed" -ge 8 && test "$elapsed" -le 14 || {
  printf 'Fixture approval timed out after %s seconds\n' "$elapsed" >&2
  exit 1
}
approval_state expired
echo 'PASS 03 temporary shim timeout falls through'

request fixture-disconnect
kill -TERM "$held_pid"
join_hook
test ! -s "$run/reply"
approval_state resolvedElsewhere
previous="$approval"
stale_body="$(jq -nc --arg id "$previous" '{approvalId:$id,decision:"allow"}')"
curl --silent --show-error --noproxy '*' --max-time 5 \
  --cookie "ledge_token=$LEDGE_TOKEN" --header 'X-Ledge: 1' --header 'Content-Type: application/json' \
  --data-binary "$stale_body" "http://127.0.0.1:$LEDGE_PORT/api/actions/claude.decide" |
  jq -e '.ok == false and .error.code == "invalidState"' >/dev/null
request fixture-new
test "$approval" != "$previous"
decide allow
join_hook
jq -e '.hookSpecificOutput.decision.behavior == "allow"' "$run/reply" >/dev/null
echo 'PASS 04 disconnected shim, stale decision rejected, new request succeeds'

stdin="$here/fixtures/statusline-stdin.json"
"$here/fixtures/original-statusline.sh" < "$stdin" > "$run/expected"
"$here/fake-claude.sh" "$settings" statusline < "$stdin" > "$run/actual"
cmp "$run/expected" "$run/actual"
ledge_wait '.usage.data.source == "statusline" and .usage.data.fiveHour.usedPct == 38 and
  any(.claude.data.sessions[]; .contextPct == 42)' 3
echo 'PASS 08 statusline stdout and ingest'

request fixture-shutdown
pid="$LEDGE_PID"
kill -TERM "$pid"
join_hook
test ! -s "$run/reply"
audit_status=0
grep -RIlF -- "$sentinel" "$LEDGE_HOME" "$_ledge_owned_root/app.log" > "$run/sentinel-hits" || audit_status=$?
if [ "$audit_status" -ne 1 ]; then
  echo 'FAIL S-03 fixture marker check (match or scan error)' >&2
  cat "$run/sentinel-hits" >&2
  exit 1
fi
echo 'PASS S-03 Claude fixture marker absent from isolated persisted state and app log'
ledge_stop
if kill -0 "$pid" 2>/dev/null; then exit 1; fi
echo 'PASS 07 headless instance shutdown releases fixture shim'
echo 'UNVERIFIED 06 real Claude process reaping; 09–10 Terminal injection and interrupt'
