#!/usr/bin/env bash
set -euo pipefail
script="$(cd "$(dirname "$0")/.." && pwd)/security-check.sh"
dir="$(mktemp -d /tmp/ledge-security-fixture.XXXXXX)"
trap 'rm -rf -- "$dir"' EXIT
"$script"
cat > "$dir/entitlements.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>com.apple.security.get-task-allow</key><true/></dict></plist>
PLIST
if LEDGE_ENTITLEMENTS_FIXTURE="$dir/entitlements.plist" "$script" > "$dir/result"; then
  echo 'Expected source entitlement check to reject altered fixture' >&2
  exit 1
fi
rg -Fx 'FAIL S-10-source-entitlements' "$dir/result"
