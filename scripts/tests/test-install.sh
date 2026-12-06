#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
app="${LEDGE_APP_BUNDLE:?set LEDGE_APP_BUNDLE to a signed build with the uninstall CLI}"
work="$(mktemp -d /tmp/ledge-package-test.XXXXXX)"
trap 'rm -rf -- "$work"' EXIT
home="$work/home"
dest="$work/Applications"
mkdir -p "$home/.claude" "$home/Library/Application Support/Ledge"
settings="$home/.claude/settings.json"
printf '%s\n' '{"permissions":{"allow":["Read"]},"statusLine":{"type":"command","command":"printf original"}}' > "$work/original"
"$repo/scripts/install.sh" --app "$app" --dest "$dest" --home "$home"
test -x "$dest/Ledge.app/Contents/MacOS/Ledge"
test -x "$home/.ledge/bin/ledge-hook"
test -x "$home/.ledge/bin/ledge-statusline"
jq --arg root "$home/.ledge/bin" '. + {
  hooks: {SessionStart: [{hooks: [{type: "command", command: ($root + "/ledge-hook SessionStart")}]}]},
  statusLine: {type: "command", command: ($root + "/ledge-statusline")}
}' "$work/original" > "$settings"
jq '.statusLine' "$work/original" > "$home/.ledge/original-statusline.json"

failure_dest="$work/failed"
mkdir -p "$failure_dest/Ledge.app/Contents/MacOS"
printf '#!/bin/bash\nexit 1\n' > "$failure_dest/Ledge.app/Contents/MacOS/Ledge"
chmod +x "$failure_dest/Ledge.app/Contents/MacOS/Ledge"
if "$repo/scripts/uninstall.sh" --dest "$failure_dest" --home "$home"; then
  echo 'Uninstall should fail when the hook remover fails' >&2
  exit 1
fi
test -x "$home/.ledge/bin/ledge-hook"
test -x "$failure_dest/Ledge.app/Contents/MacOS/Ledge"

"$repo/scripts/uninstall.sh" --dest "$dest" --home "$home" </dev/null
test ! -e "$dest/Ledge.app"
test ! -e "$home/.ledge"
test -d "$home/Library/Application Support/Ledge"
diff <(jq -S . "$work/original") <(jq -S . "$settings")
"$repo/scripts/install.sh" --app "$app" --dest "$dest" --home "$home"
"$repo/scripts/uninstall.sh" --dest "$dest" --home "$home" --yes
test ! -e "$home/Library/Application Support/Ledge"
diff <(jq -S . "$work/original") <(jq -S . "$settings")
echo 'PASS fixture install and uninstall, settings restoration, and cleanup guards'

source "$repo/scripts/lib/e2e-common.sh"
cleanup() {
  ledge_stop
  rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
ledge_seed_home() {
  cp "$work/original" "$_ledge_owned_root/claude/settings.json"
}
ledge_start --as-dev
fixture_dir="$_ledge_owned_root/claude"
ledge_api POST /api/actions/claude.install.preview | jq -e '
  .ok == true and (.data.diff | length > 0)
' >/dev/null
backup="$(ledge_api POST /api/actions/claude.install.apply | jq -er 'select(.ok == true).data.backupPath')"
case "$backup" in "$fixture_dir"/*) ;; *) echo 'Backup escaped the fixture directory' >&2; exit 1 ;; esac
cmp "$backup" "$work/original"
jq -e '(.hooks | length) == 9 and (.statusLine.command | contains("ledge-statusline"))' "$fixture_dir/settings.json" >/dev/null
"$app/Contents/MacOS/Ledge" --uninstall-hooks --config-dir "$fixture_dir"
diff <(jq -S . "$work/original") <(jq -S . "$fixture_dir/settings.json")
echo 'PASS isolated API preview, apply, byte-identical backup, and CLI restoration'
