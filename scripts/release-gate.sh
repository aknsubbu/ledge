#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
failed=0
require_report_pass() {
  local report="$1" marker="$2"
  if ! grep -Fxq -- "$marker" "$report"; then
    printf 'BLOCKED %s\n' "$report" >&2
    failed=1
  fi
}
require_report_pass docs/qa/visual-report.md 'Visual acceptance: PASS'
require_report_pass docs/qa/security-report.md 'Security acceptance: PASS'
require_report_pass docs/qa/perf-report.md 'Performance acceptance: PASS'
require_report_pass docs/qa/e2e-claude-report.md 'Live Claude acceptance: 10/10'
if grep -Eq '\|[[:space:]]*FAIL[[:space:]]*\|' docs/qa/visual-report.md ||
   grep -Eq '\*\*Open, (Critical|High)\*\*' docs/qa/security-report.md ||
   grep -Eq '\|[[:space:]]*FAIL[[:space:]]*\|' docs/qa/perf-report.md; then
  echo 'BLOCKED: QA reports contain an open failure.' >&2
  failed=1
fi
if [ "$failed" -ne 0 ]; then exit "$failed"; fi
swift build
swift test --no-parallel
npm --prefix ui test -- --run
npm --prefix ui run build
npm run contract:check
echo 'PASS release gate'
