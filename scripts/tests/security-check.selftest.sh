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

if [ "${1:-}" = --runtime ]; then
  repo="$(cd "$(dirname "$0")/../.." && pwd)"
  source "$repo/scripts/lib/e2e-common.sh"
  mock_pid=
  cleanup() {
    if [ -n "$mock_pid" ]; then
      kill "$mock_pid" 2>/dev/null || true
      wait "$mock_pid" 2>/dev/null || true
    fi
    ledge_stop
    rm -rf -- "$dir"
  }
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  node "$repo/scripts/mock-server.mjs" --port=0 > "$dir/mock.log" 2>&1 &
  mock_pid=$!
  deadline=$((SECONDS + 5))
  while ! grep -q '^MOCK_LISTENING ' "$dir/mock.log"; do
    if [ "$SECONDS" -ge "$deadline" ] || ! kill -0 "$mock_pid" 2>/dev/null; then
      cat "$dir/mock.log" >&2
      exit 1
    fi
    sleep 0.1
  done
  mock="$(awk '/^MOCK_LISTENING / {print $2; exit}' "$dir/mock.log")"

  rejects_anonymous_snapshot() {
    local status
    status="$(curl --silent --show-error --noproxy '*' --max-time 5 \
      -o /dev/null -w '%{http_code}' "$1/api/snapshot")" || return 2
    [ "$status" = 401 ]
  }
  if rejects_anonymous_snapshot "$mock"; then
    echo 'Expected S-01 to reject the mock as an insecure server' >&2
    exit 1
  else
    test "$?" -eq 1
  fi
  curl --silent --show-error --fail --noproxy '*' --max-time 5 "$mock/api/snapshot" |
    jq -e '(.slices // .) | length == 25' >/dev/null
  echo 'PASS S-01 negative control detects the mock exposing an anonymous snapshot'
  ledge_start --as-dev
  rejects_anonymous_snapshot "http://127.0.0.1:$LEDGE_PORT"
  ledge_api GET /api/snapshot | jq -e '.slices | length == 25' >/dev/null
  echo 'PASS S-01 signed app rejects anonymous snapshots and accepts its session cookie'
fi
