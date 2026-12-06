#!/usr/bin/env bash
# Offline defensive checks. Runtime policy coverage lives in the Swift fixture suites.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"
failed=0
check() {
  local id="$1"
  shift
  if "$@"; then printf 'PASS %s\n' "$id"; else printf 'FAIL %s\n' "$id"; failed=1; fi
}

vendor_pin() {
  local adapter=vendor/mediaremote-adapter pin
  test -s "$adapter/LICENSE" && test -s "$adapter/PIN.txt" || return 1
  pin="$(cat "$adapter/PIN.txt")"
  [[ "$pin" =~ ^[[:xdigit:]]{40}$ ]] && rg -Fq "$pin" docs/spikes/P2-mediaremote.md
}

dependency_pins() {
  jq -e '.pins | length > 0 and all(.[]; .state.revision | test("^[0-9a-f]{40}$"))' Package.resolved >/dev/null &&
    ! rg -q 'branch\s*:' Package.swift &&
    test -s ui/package-lock.json
}

source_entitlements() {
  local file="${LEDGE_ENTITLEMENTS_FIXTURE:-Resources/Ledge.entitlements}"
  plutil -convert json -o - "$file" | jq -e '
    . == {"com.apple.security.automation.apple-events":true,
          "com.apple.security.device.audio-input":true,
          "com.apple.security.personal-information.calendars":true,
          "com.apple.security.personal-information.location":true}' >/dev/null
}

check S-08-vendor-pin vendor_pin
check S-09-source-pins dependency_pins
check S-10-source-entitlements source_entitlements
printf '%s\n' 'Runtime checks are recorded separately. These checks cover source and fixture files.'
exit "$failed"
