#!/usr/bin/env bash
# Timing against explicit helpers and synthetic Claude stdin. --connected starts an isolated app.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
source "$repo/scripts/lib/e2e-common.sh"
app="${LEDGE_APP_BUNDLE:-$repo/build/Ledge.app}"
fixtures="$repo/spikes/sandbox/e2e/fixtures"
dir="$(mktemp -d /tmp/ledge-shim-perf.XXXXXX)"
cleanup() {
  ledge_stop
  rm -rf -- "$dir"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
ledge_seed_home() {
  mkdir -p "$1/dot"
  jq -n --arg original "$fixtures/original-statusline.sh" \
    '{type:"command",command:($original | @sh)}' > "$1/dot/original-statusline.json"
}
if [ "${1:-}" = --connected ]; then
  ledge_start --as-dev
  helpers="$app/Contents/Helpers"
else
  for arg in "$@"; do
    if [ "$arg" = --connected ]; then
      echo 'Pass --connected as the first option.' >&2
      exit 2
    fi
  done
  export LEDGE_HOME="$dir/home"
  ledge_seed_home "$LEDGE_HOME"
  helpers="${LEDGE_SHIM_BIN_DIR:-$app/Contents/Helpers}"
fi
jq --arg cwd "$dir" '.payload | .cwd = $cwd | del(.transcript_path, .scratchpad_dir)' \
  "$repo/contracts/fixtures/hooks/SessionStart.json" > "$dir/session.json"
python3 "$repo/scripts/lib/perf.py" shim-latency \
  "$helpers/ledge-hook" "$helpers/ledge-statusline" "$fixtures/original-statusline.sh" \
  "$dir/session.json" "$fixtures/statusline-stdin.json" "$@"
