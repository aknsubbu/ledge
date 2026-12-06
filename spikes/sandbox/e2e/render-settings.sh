#!/usr/bin/env bash
set -euo pipefail
umask 077
here="$(cd "$(dirname "$0")" && pwd)"
run="${1:?fixture project directory}"
app="${2:?app bundle}"
: "${LEDGE_HOME:?fixture Ledge home}"
timeout="${LEDGE_E2E_APPROVAL_TIMEOUT:-10}"
[[ "$timeout" =~ ^[1-9][0-9]*$ ]]
hook="$app/Contents/Helpers/ledge-hook"
statusline="$app/Contents/Helpers/ledge-statusline"
test -x "$hook" && test -x "$statusline"
mkdir -p -- "$run/.claude" "$LEDGE_HOME/dot"
jq -n --arg home "$LEDGE_HOME" --arg hook "$hook" --arg statusline "$statusline" \
  --argjson timeout "$timeout" '
  def command($bin): "env LEDGE_HOME=" + ($home | @sh) + " " + ($bin | @sh);
  {hooks: (["SessionStart","UserPromptSubmit","PreToolUse","PermissionRequest","PostToolUse",
            "PostToolUseFailure","Notification","Stop","SessionEnd"] | map(. as $event |
    {key: ., value: [{hooks: [
      {type:"command", command:(command($hook) + " " + $event)}
      + (if $event == "PermissionRequest" then {timeout:($timeout + 20)} else {async:true} end)
    ]}]} ) | from_entries),
   statusLine:{type:"command",command:command($statusline)}}' > "$run/.claude/settings.json"
jq -n --arg command "$here/fixtures/original-statusline.sh" \
  '{type:"command",command:($command | @sh)}' > "$LEDGE_HOME/dot/original-statusline.json"
