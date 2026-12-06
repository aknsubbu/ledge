#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/../../.." && pwd)"
here="$repo/spikes/sandbox/e2e"
if [ "${1:-}" = --offline ]; then
  dir="$(mktemp -d /tmp/ledge-claude-selftest.XXXXXX)"
  trap 'rm -rf -- "$dir"' EXIT
  export LEDGE_E2E_APPROVAL_TIMEOUT=10
  export LEDGE_HOME="$dir/ledge home"
  app="$dir/fixture app"
  mkdir -p "$app/Contents/Helpers"
  cat > "$app/Contents/Helpers/ledge-hook" <<'HOOK'
#!/bin/bash
printf '%s\n' "$1"
HOOK
  cp "$here/fixtures/original-statusline.sh" "$app/Contents/Helpers/ledge-statusline"
  chmod +x "$app/Contents/Helpers/"*
  "$here/render-settings.sh" "$dir/project" "$app"
  settings="$dir/project/.claude/settings.json"
  jq -e '.hooks.PermissionRequest[0].hooks[0].timeout == 30 and
         .hooks.SessionStart[0].hooks[0].async and
         ([.hooks[][] .hooks[].command, .statusLine.command] | all(contains("/tmp/ledge-claude-selftest.")))' "$settings" >/dev/null
  test "$("$here/fake-claude.sh" "$settings" SessionStart)" = SessionStart
  "$here/fake-claude.sh" "$settings" statusline < "$here/fixtures/statusline-stdin.json" > "$dir/result"
  "$here/fixtures/original-statusline.sh" < "$here/fixtures/statusline-stdin.json" | cmp - "$dir/result"
  echo 'PASS offline render and fixture driver with quoted paths'
  exit 0
fi
"$0" --offline
"$repo/scripts/e2e-claude.sh" --fake
"$repo/scripts/e2e-installer-dryrun.sh"
