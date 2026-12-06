#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
source "$repo/scripts/lib/e2e-common.sh"
ledge_seed_home() {
  fixture="$_ledge_owned_root/claude/settings.json"
  printf '%s\n' '{"permissions":{"allow":["Read"]},"statusLine":{"type":"command","command":"printf fixture"}}' > "$fixture"
  cp "$fixture" "$fixture.orig"
}
trap ledge_stop EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
ledge_start --as-dev
ledge_api POST /api/actions/claude.install.preview | jq -e 'select(.ok == true)'
cmp "$fixture" "$fixture.orig"
echo 'PASS fixture settings byte-identical after preview'
