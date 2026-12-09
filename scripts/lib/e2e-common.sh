#!/usr/bin/env bash
# Source from a verification script and register "trap ledge_stop EXIT" in the caller.
# LEDGE_APP_BUNDLE selects a bundle from an isolated build.
# LEDGE_E2E_SETTINGS_FILE optionally provides a complete fixture settings object.
# Use temporary repo roots and pinned-server paths in that fixture.
# A caller-defined ledge_seed_home function can populate other files in the temporary Ledge home.
_ledge_repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

_ledge_require_tools() {
  local tool
  for tool in jq python3 curl; do
    if ! command -v "$tool" >/dev/null; then
      echo "Install $tool before running a Ledge integration check." >&2
      return 1
    fi
  done
}

_ledge_seed_settings() {
  if [ -n "${LEDGE_E2E_SETTINGS_FILE:-}" ]; then
    jq -e 'if type == "object" then . else error("expected a settings object") end' "$LEDGE_E2E_SETTINGS_FILE"
    return
  fi
  # Reuse the versioned wire shape and remove the example's personal paths and startup options.
  jq -e '.data | del(.city, .countdown, .lan.tls)
    | .scanRoots = [] | .pinnedServers = [] | .focus = {} | .display = {}
    | .dock = [] | .promptTemplates = [] | .launchAtLogin = false | .notifications = false
    | .ui.mode = "window" | .lan.hostnames = [] | .lan.blockedActions = []'     "$_ledge_repo/contracts/fixtures/slices/settings/ok.json"
}

ledge_start() {
  local mode="${1:---as-dev}"
  local app="${LEDGE_APP_BUNDLE:-$_ledge_repo/build/Ledge.app}"
  local executable paths token_file
  case "$mode" in
    --as-dev|--virgin-tcc) ;;
    *) echo "Usage: ledge_start [--as-dev|--virgin-tcc]" >&2; return 2 ;;
  esac
  _ledge_require_tools || return 1
  if [ -n "${_ledge_owned_pid:-}" ]; then
    echo "A Ledge test instance is already running in this shell." >&2
    return 1
  fi
  if [ ! -x "$app/Contents/MacOS/Ledge" ]; then
    if [ -n "${LEDGE_APP_BUNDLE:-}" ]; then
      echo "Ledge executable missing in $app" >&2
      return 1
    fi
    "$_ledge_repo/scripts/build-app.sh" >&2 || return 1
  fi
  # Use short paths for the Darwin Unix socket and scope cleanup to this invocation.
  _ledge_owned_root="$(mktemp -d /tmp/ledge-e2e.XXXXXX)" || return 1
  export LEDGE_HOME="$_ledge_owned_root/home"
  if ! mkdir "$LEDGE_HOME" "$_ledge_owned_root/claude" ||
     ! _ledge_seed_settings > "$LEDGE_HOME/settings.json"; then
    ledge_stop
    return 1
  fi
  if declare -F ledge_seed_home >/dev/null && ! ledge_seed_home "$LEDGE_HOME"; then
    ledge_stop
    return 1
  fi
  if [ "$mode" = --virgin-tcc ]; then
    local copy="$_ledge_owned_root/Ledge.app"
    if ! ditto "$app" "$copy" ||
       ! /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier dev.ledge.app.e2e' "$copy/Contents/Info.plist" ||
       ! codesign --force --timestamp=none --options runtime --sign - --preserve-metadata=entitlements "$copy"; then
      ledge_stop
      return 1
    fi
    app="$copy"
  fi

  LEDGE_PORT="$(python3 - <<'PY'
import socket

with socket.socket() as listener:
    listener.bind(("127.0.0.1", 0))
    print(listener.getsockname()[1])
PY
)" || { ledge_stop; return 1; }
  export LEDGE_PORT
  executable="$app/Contents/MacOS/Ledge"
  if ! paths="$("$executable" --print-paths)" ||
     ! token_file="$(jq -er '.tokenFile' <<< "$paths")"; then
    ledge_stop
    return 1
  fi

  # Never point the app installer at the user's live Claude settings.
  CLAUDE_CONFIG_DIR="$_ledge_owned_root/claude" LEDGE_NO_WINDOW=1 LEDGE_USAGE_POLL=0 "$executable" >"$_ledge_owned_root/app.log" 2>&1 &
  _ledge_owned_pid=$!
  export LEDGE_PID="$_ledge_owned_pid"
  local deadline=$((SECONDS + 10))
  while [ "$SECONDS" -lt "$deadline" ] && kill -0 "$LEDGE_PID" 2>/dev/null; do
    if [ -s "$token_file" ]; then
      LEDGE_TOKEN="$(cat "$token_file")" || break
      export LEDGE_TOKEN
      if ledge_api GET /api/snapshot >/dev/null 2>&1; then
        return 0
      fi
    fi
    sleep 0.2
  done
  cat "$_ledge_owned_root/app.log" >&2
  echo "Ledge did not start on port $LEDGE_PORT" >&2
  ledge_stop
  return 1
}

ledge_api() {
  local method="${1:-}" path="${2:-}"
  case "$path" in /*) ;; *) echo "Expected a relative API path beginning with /." >&2; return 2 ;; esac
  local token="${LEDGE_TOKEN:?start Ledge first}"
  local headers=(--header 'X-Ledge: 1')
  if [ "$method" = POST ] && [ "$path" = /api/session ]; then
    headers+=(--header "Authorization: Bearer $token")
  else
    # LoopbackAuth accepts the bearer only at the session exchange.
    headers+=(--cookie "ledge_token=$token")
  fi
  local body='{}'
  if [ "$#" -ge 3 ]; then body="$3"; fi
  local url="http://127.0.0.1:${LEDGE_PORT:?start Ledge first}$path"
  case "$method" in
    GET) curl --fail --silent --show-error --noproxy '*' --max-time 5 "${headers[@]}" -- "$url" ;;
    POST) curl --fail --silent --show-error --noproxy '*' --max-time 5 "${headers[@]}" \
      --header 'Content-Type: application/json' --data-binary "$body" -- "$url" ;;
    *) echo "Usage: ledge_api <GET|POST> /path [json]" >&2; return 2 ;;
  esac
}

ledge_slice() {
  local snapshot
  snapshot="$(ledge_api GET /api/snapshot)" || return 1
  jq --arg name "$1" '.slices[$name]' <<< "$snapshot"
}

ledge_wait() {
  local expression="$1" snapshot=""
  local deadline=$((SECONDS + ${2:?give a timeout in seconds}))
  while [ "$SECONDS" -le "$deadline" ]; do
    if snapshot="$(ledge_api GET /api/snapshot)" && jq -e ".slices | ($expression)" >/dev/null <<< "$snapshot"; then
      return 0
    fi
    sleep 0.2
  done
  echo "Timed out waiting for $expression" >&2
  if [ -n "$snapshot" ]; then
    jq -c '.slices | map_values(.status)' <<< "$snapshot" >&2
  fi
  return 1
}

ledge_stop() {
  if [ -n "${_ledge_owned_pid:-}" ]; then
    local pid="$_ledge_owned_pid"
    kill "$pid" 2>/dev/null || true
    local deadline=$((SECONDS + 5))
    while kill -0 "$pid" 2>/dev/null && [ "$SECONDS" -lt "$deadline" ]; do
      sleep 0.1
    done
    kill -KILL "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    unset _ledge_owned_pid LEDGE_PID
  fi
  if [ -n "${_ledge_owned_root:-}" ]; then
    rm -rf -- "$_ledge_owned_root"
    unset _ledge_owned_root LEDGE_HOME LEDGE_PORT LEDGE_TOKEN
  fi
}
