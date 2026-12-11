#!/usr/bin/env bash
set -euo pipefail
if [ "${LEDGE_LIVE_TESTS:-0}" != 1 ]; then
  echo "Mac checks change the output volume, display sleep assertion and clipboard, and use temporary TextEdit and Calendar fixtures."
  echo "Set LEDGE_LIVE_TESTS=1 to run the checks in an interactive Mac session."
  exit 2
fi

source "$(dirname "${BASH_SOURCE[0]}")/lib/e2e-common.sh"
passed=0
volume=
fixture_file=
calendar_name=
clipboard_state=
fixture_root=
stream_pid=
token="$(uuidgen)"
calendar_script="$_ledge_repo/scripts/lib/cal-fixture.applescript"

action() {
  ledge_api POST "/api/actions/$1" "$2" | jq -e 'if .ok then . else error(.error.message) end'
}

cleanup() {
  local result=$?
  trap - EXIT
  set +e
  if [ -n "$volume" ]; then
    osascript -e "set volume output volume $volume" >/dev/null || result=1
  fi
  if [ -n "${_ledge_owned_pid:-}" ]; then
    action power.keepAwake '{"on":false}' >/dev/null 2>&1 || result=1
  fi
  if [ -n "$fixture_file" ]; then
    osascript - "$fixture_file" >/dev/null <<'APPLESCRIPT' || result=1
on run argv
    set fixtureFile to POSIX file (item 1 of argv)
    tell application "TextEdit"
        repeat with fixtureDocument in documents
            if path of fixtureDocument is (POSIX path of fixtureFile) then close fixtureDocument saving no
        end repeat
    end tell
end run
APPLESCRIPT
  fi
  if [ -n "$calendar_name" ]; then
    osascript "$calendar_script" delete "$calendar_name" >/dev/null || result=1
  fi
  if [ -n "$clipboard_state" ]; then
    "$fixture_root/pasteboard" restore "$clipboard_state" "$token" || result=1
  fi
  if [ -n "$stream_pid" ]; then
    kill "$stream_pid" 2>/dev/null || true
    wait "$stream_pid" 2>/dev/null || true
  fi
  ledge_stop
  if [ -n "$fixture_root" ]; then rm -rf -- "$fixture_root"; fi
  exit "$result"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

ledge_seed_home() {
  # Modes are edited on disk and loaded at startup. Use the harness's temporary home only.
  cat > "$LEDGE_HOME/modes.json" <<'JSON'
{"active":"e2e-mac","presets":[{"id":"e2e-mac","name":"Mac E2E","actions":[
  {"action":"audio.setVolume","params":{"value":0.2}},
  {"action":"power.keepAwake","params":{"on":true}},
  {"action":"no.such.action","params":{}}
]}]}
JSON
}

wait_for_fixture() {
  if ! ledge_wait "$@" >/dev/null 2>&1; then
    printf 'Timed out waiting for %s\n' "$1" >&2
    return 1
  fi
}

pass() {
  passed=$((passed + 1))
  printf 'PASS %s\n' "$1"
}

# Calendar and TextEdit Automation grants are handled by the interactive shell host.
ledge_start --as-dev
# Window collection and permission refresh run while an SSE client is connected.
curl --fail --silent --noproxy '*' --max-time 180 --output /dev/null \
  --cookie "ledge_token=$LEDGE_TOKEN" "http://127.0.0.1:$LEDGE_PORT/api/events" &
stream_pid=$!
wait_for_fixture '.appinfo.data.connectedClients >= 1' 8
wait_for_fixture 'any(.modes.data.presets[]; .id == "e2e-mac")' 3
if ! wait_for_fixture 'any(.permissions.data.items[]; .kind == "accessibility" and .state == "granted")' 3 >/dev/null; then
  echo 'Grant Ledge Accessibility in x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility.' >&2
  exit 1
fi
if ! wait_for_fixture 'any(.permissions.data.items[]; .kind == "calendars" and .state == "granted")' 3 >/dev/null; then
  echo 'Grant Ledge Calendar access in x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars.' >&2
  exit 1
fi
fixture_root="$(mktemp -d /tmp/ledge-mac.XXXXXX)"
chmod 700 "$fixture_root"

volume="$(osascript -e 'output volume of (get volume settings)')"
[[ "$volume" =~ ^[0-9]+$ && "$volume" -le 100 ]]
action audio.setVolume '{"value":0.3}' >/dev/null
read_volume="$(osascript -e 'output volume of (get volume settings)')"
[[ "$read_volume" =~ ^[0-9]+$ && "$read_volume" -ge 28 && "$read_volume" -le 32 ]]
wait_for_fixture '(.audio.data.outputVolume // -1) >= 0.28 and .audio.data.outputVolume <= 0.32' 5
pass volume

has_assertion() {
  pmset -g assertions | grep -E "pid ${LEDGE_PID}\\(Ledge\\):.*PreventUserIdleDisplaySleep" >/dev/null
}
action power.keepAwake '{"on":true}' >/dev/null
wait_for_fixture '.display.data.keepAwake == true' 3
has_assertion
action power.keepAwake '{"on":false}' >/dev/null
for _ in 1 2 3 4 5 6; do
  if ! has_assertion; then break; fi
  sleep 0.5
done
if has_assertion; then echo "Ledge still holds its display assertion." >&2; exit 1; fi
pass keep-awake

window_title="Ledge E2E $token"
fixture_file="$fixture_root/$window_title.txt"
printf 'Ledge end-to-end window fixture\n' > "$fixture_file"
osascript - "$fixture_file" >/dev/null <<'APPLESCRIPT'
on run argv
    tell application "TextEdit" to open POSIX file (item 1 of argv)
end run
APPLESCRIPT
window_filter='.windows.data.windows[] | select(.app == "TextEdit")'
window_filter="$window_filter | select(.title | startswith(\"$window_title\")) | .id"
wait_for_fixture "$window_filter" 8
window_id="$(ledge_api GET /api/snapshot | jq -er ".slices | $window_filter")"
action windows.snap "$(jq -cn --argjson id "$window_id" '{id:$id,rect:{x:0,y:0,w:0.5,h:1}}')" >/dev/null
screen="$(ledge_slice windows | jq -ec '.data.screen')"
swift "$_ledge_repo/scripts/lib/winbounds.swift" "$window_id" | jq -e --argjson screen "$screen" \
  '(.w - ($screen.w * 0.5) | fabs) <= 4' >/dev/null
pass window-snap

swiftc -o "$fixture_root/pasteboard" - <<'SWIFT'
import AppKit
import Foundation

let pasteboard = NSPasteboard.general
let operation = CommandLine.arguments[1]
let snapshot = URL(fileURLWithPath: CommandLine.arguments[2])
let token = CommandLine.arguments[3]
let marker = (operation == "concealed" ? "concealed-" : "ledge-e2e-") + token
let currentToken = pasteboard.string(forType: .string)
let ownsClipboard = currentToken == "concealed-" + token || currentToken == "ledge-e2e-" + token
switch operation {
case "normal":
    // Preserve all representations and refuse to replace an item with unreadable representations.
    let saved = try (pasteboard.pasteboardItems ?? []).map { item in
        try Dictionary(uniqueKeysWithValues: item.types.map { type -> (String, Data) in
            guard let bytes = item.data(forType: type) else { throw CocoaError(.fileReadUnknown) }
            return (type.rawValue, bytes)
        })
    }
    try PropertyListEncoder().encode(saved).write(to: snapshot, options: .atomic)
    fallthrough
case "concealed":
    guard operation == "normal" || ownsClipboard else { exit(1) }
    let item = NSPasteboardItem()
    guard item.setString(marker, forType: .string) else { exit(1) }
    if operation == "concealed",
       !item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) {
        exit(1)
    }
    pasteboard.clearContents()
    guard pasteboard.writeObjects([item]) else { exit(1) }
case "restore":
    guard ownsClipboard else { exit(0) }
    let saved = try PropertyListDecoder().decode([[String: Data]].self, from: Data(contentsOf: snapshot))
    let items = saved.map { values in
        let item = NSPasteboardItem()
        for (type, bytes) in values { item.setData(bytes, forType: NSPasteboard.PasteboardType(type)) }
        return item
    }
    pasteboard.clearContents()
    guard items.isEmpty || pasteboard.writeObjects(items) else { exit(1) }
default:
    exit(2)
}
SWIFT
clipboard_state="$fixture_root/pasteboard.plist"
"$fixture_root/pasteboard" normal "$clipboard_state" "$token"
wait_for_fixture "(.clipboard.data.items[0].preview // \"\") | contains(\"ledge-e2e-$token\")" 2
"$fixture_root/pasteboard" concealed "$clipboard_state" "$token"
for _ in 1 2 3 4 5; do
  ledge_slice clipboard | jq -e --arg secret "concealed-$token" \
    'all(.data.items[]; .preview | contains($secret) | not)' >/dev/null
  sleep 0.4
done
"$fixture_root/pasteboard" restore "$clipboard_state" "$token"
clipboard_state=
pass clipboard

calendar_name="Ledge E2E Temp $token"
calendar_title="LEDGE-E2E-$token"
remaining="$(osascript "$calendar_script" create "$calendar_name" "$calendar_title")"
calendar_start=$(( $(date +%s) + ${remaining%.*} ))
if ledge_slice calendar | jq -e --arg title "$calendar_title" --argjson start "$calendar_start" \
    '.data.next | . != null and .title != $title and .start < $start' >/dev/null; then
  echo "INCONCLUSIVE: another event precedes the Calendar fixture." >&2
  exit 1
fi
wait_for_fixture ".calendar.data.next.title == \"$calendar_title\"" 20
osascript "$calendar_script" delete "$calendar_name" >/dev/null
calendar_name=
pass calendar

action mode.apply '{"id":"e2e-mac"}' | jq -e \
  '[.data.results[].ok] == [true,true,false] and .data.results[2].error.code == "notFound"' >/dev/null
wait_for_fixture '.modes.status == "ok" and .modes.data.active == null' 3
pass modes

png='iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aGckAAAAASUVORK5CYII='
canvas_file="$(action canvas.save "$(jq -nc --arg png "$png" '{pngBase64:$png}')" | jq -er '.data.path')"
case "$canvas_file" in "$LEDGE_HOME"/dot/canvas/*.png) ;; *) echo 'Unexpected canvas path.' >&2; exit 1 ;; esac
[ -f "$canvas_file" ] && [ "$(stat -f '%Lp' "$canvas_file")" = 600 ]
pass canvas

printf '%s/7 PASS\n' "$passed"
