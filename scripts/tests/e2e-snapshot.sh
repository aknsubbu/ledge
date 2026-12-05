#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/e2e-common.sh"
trap ledge_stop EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
ledge_start --virgin-tcc

expected="$(
  for schema in "$_ledge_repo"/contracts/schema/slices/*.json; do
    basename "$schema" .json
  done | jq -R . | jq -sc 'sort'
)"
# With fresh TCC, EventKit reports not determined and the calendar services publish unavailable.
# Unconfigured Focus publishes its supported flag even when unavailable.
validation="$(
  cat <<EOF_JQ
keys == $expected
and all(to_entries[]; .key as \$name | .value | .status != "error"
  and (.status == "ok" or ((.message // "" | length > 0)
    and (.data == null or (\$name == "focus" and .status == "unavailable" and .data == {supported: false})))))
and .windows.status == "denied"
and ([.calendar.status, .reminders.status] | all(. == "denied" or . == "unavailable"))
and ([.permissions.data.items[].kind] == [
  "calendars", "reminders", "accessibility", "screenRecording", "automationTerminal",
  "microphone", "speech", "location", "notifications"
])
and all(.permissions.data.items[] | select(.kind == "calendars" or .kind == "reminders" or .kind == "accessibility");
        .state != "granted")
EOF_JQ
)"
ledge_wait "$validation" 5
printf 'PASS %s slices, 0 errors, ungranted permission states present\n' "$(jq length <<< "$expected")"
