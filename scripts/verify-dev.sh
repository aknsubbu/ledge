#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$here/lib/e2e-common.sh"

if [[ "$(id -u)" == 0 ]]; then
  echo 'Run Dev verification as a regular user.' >&2
  exit 2
fi
work="$(mktemp -d /tmp/ledge-dev.XXXXXX)"
owned_pids=()
cleanup() {
  local pid
  for pid in "${owned_pids[@]:-}"; do
    if [[ -n "$pid" ]] && jobs -pr | grep -Fxq "$pid"; then
      kill -KILL "$pid" 2>/dev/null || true
    fi
  done
  for pid in "${owned_pids[@]:-}"; do
    if [[ -n "$pid" ]]; then wait "$pid" 2>/dev/null || true; fi
  done
  ledge_stop
  rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

started_at() {
  local value
  value="$(LC_ALL=C ps -o lstart= -p "$1" | awk '{$1=$1; print}')" || return
  LC_ALL=C date -j -f '%a %b %e %T %Y' "$value" '+%s'
}

terminate_params() {
  jq -cn --argjson pid "$1" --argjson startedAt "$2" --argjson force "$3" '{pid:$pid,startedAt:$startedAt,force:$force}'
}

action() {
  ledge_api POST "/api/actions/$1" "$2" | jq -e '.ok == true' >/dev/null
}

denied() {
  # The shared helper intentionally fails on HTTP 403. Inspect both status and JSON here.
  local status
  status="$(curl --silent --show-error --noproxy '*' --max-time 5 \
    --cookie "ledge_token=$LEDGE_TOKEN" -H 'X-Ledge: 1' \
    -H 'Content-Type: application/json' --data-binary "$(terminate_params "$1" "$2" false)" \
    -o "$work/denied.json" -w '%{http_code}' \
    "http://127.0.0.1:$LEDGE_PORT/api/actions/proc.terminate")" || return
  if [[ "$status" != 403 ]] || ! jq -e '.ok == false and .error.code == "denied"' "$work/denied.json" >/dev/null; then
    printf 'PID %s guard returned HTTP %s: ' "$1" "$status" >&2
    jq -c '{ok,error}' "$work/denied.json" >&2
    return 1
  fi
}

wait_exit() {
  local pid="$1" deadline=$((SECONDS + $2))
  while kill -0 "$pid" 2>/dev/null; do
    if [[ "$SECONDS" -ge "$deadline" ]]; then return 1; fi
    sleep 0.1
  done
}

check_cpu() {
  local pid reference measured
  yes >/dev/null &
  pid=$!
  owned_pids+=("$pid")
  ledge_wait "any(.procs.data.rows[]?; .pid == $pid and .name == \"yes\")" 30 || return
  # Ignore top's initial samples and compare a full two-second interval, like Ledge's collector.
  reference="$(LC_ALL=C top -l 4 -s 2 -pid "$pid" -stats cpu | awk '/^[[:space:]]*[0-9]+([.][0-9]+)?[[:space:]]*$/ {value=$1; samples++} END {if (samples!=4) exit 1; print value}')" || return
  measured="$(ledge_slice procs | jq -er --argjson pid "$pid" '.data.rows[] | select(.pid == $pid) | .cpuPct')" || return
  kill "$pid" || return
  python3 - "$measured" "$reference" <<'PY'
import sys

measured, reference = map(float, sys.argv[1:])
print(f"yes CPU: Ledge {measured:.1f}%, top {reference:.1f}% (±10 points)")
sys.exit(abs(measured - reference) > 10)
PY
}

check_server() {
  local pid key
  mkdir "$work/http" || return
  python3 -m http.server 8765 --bind 127.0.0.1 --directory "$work/http" > "$work/http.log" 2>&1 &
  pid=$!
  owned_pids+=("$pid")
  ledge_wait "any(.servers.data.rows[]?; .pid == $pid and .port == 8765 and .state == \"up\" and .canStop == true)" 30 || {
    cat "$work/http.log" >&2
    return 1
  }
  ledge_slice servers | jq -e 'all(.data.rows[]; .port != 5000 and .port != 7000)' >/dev/null || return
  key="$(ledge_slice servers | jq -er --argjson pid "$pid" '.data.rows[] | select(.pid == $pid and .port == 8765) | .key')" || return
  action server.stop "$(jq -cn --arg key "$key" '{key:$key}')" || return
  wait_exit "$pid" 5 || return
  ledge_wait "all(.servers.data.rows[]?; .port != 8765 or .state == \"down\")" 8
}

check_terminate() {
  local pid start
  sleep 600 &
  pid=$!
  owned_pids+=("$pid")
  start="$(started_at "$pid")" || return
  ledge_api POST /api/actions/proc.terminate "$(terminate_params "$pid" "$((start - 1))" false)" |
    jq -e '.ok == false and .error.code == "invalidState"' >/dev/null || return
  kill -0 "$pid" || return
  action proc.terminate "$(terminate_params "$pid" "$start" false)" || return
  wait_exit "$pid" 5 || return

  /bin/sh -c 'trap "" TERM; : > "$1"; exec sleep 600' sh "$work/term-ready" &
  pid=$!
  owned_pids+=("$pid")
  local deadline=$((SECONDS + 3))
  until [[ -f "$work/term-ready" ]]; do
    if [[ "$SECONDS" -ge "$deadline" ]]; then return 1; fi
    sleep 0.1
  done
  start="$(started_at "$pid")" || return
  action proc.terminate "$(terminate_params "$pid" "$start" false)" || return
  sleep 4
  kill -0 "$pid" || return
  action proc.terminate "$(terminate_params "$pid" "$start" true)" || return
  wait_exit "$pid" 3
}

check_guards() {
  local pid start
  denied "$LEDGE_PID" 0 && kill -0 "$LEDGE_PID" || { echo 'Disposable Ledge PID guard failed' >&2; return 1; }
  denied 1 0 && ps -p 1 -o pid= >/dev/null || { echo 'PID 1 guard failed' >&2; return 1; }
  pid="$(ps -axo pid=,uid= | awk '$2==0 && $1>1 && !pid {pid=$1} END {print pid}')" || return
  [[ -n "$pid" ]] || { echo 'No root-owned process available for the UID guard' >&2; return 1; }
  start="$(started_at "$pid")" || return
  denied "$pid" "$start" || return
  [[ "$(started_at "$pid")" == "$start" ]] || { echo 'Root-owned PID changed during the guard check' >&2; return 1; }
}

git_fixture() {
  GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
    git -C "$work/scan/r1" -c user.name='Ledge Test' -c user.email='ledge@example.invalid' "$@"
}

check_repos() {
  local settings repo_literal
  mkdir -p "$work/scan/r1" || return
  git_fixture init --quiet --template='' || return
  git_fixture commit --quiet --allow-empty -m initial || return
  printf 'x\n' > "$work/scan/r1/new.txt"
  settings="$(ledge_slice settings | jq -ec --arg path "$work/scan" 'select(.status == "ok") | .data | .scanRoots = [$path]')" || return
  action settings.set "$settings" || return
  repo_literal="$(jq -Rn --arg path "$work/scan/r1" '$path')"
  ledge_wait "any(.repos.data.rows[]?; .path == $repo_literal and .uncommitted >= 1 and .atRisk == true)" 30 || return
  git_fixture add -- new.txt || return
  git_fixture commit --quiet -m clean || return
  ledge_wait "any(.repos.data.rows[]?; .path == $repo_literal and .uncommitted == 0)" 30
}

result=0
verify() {
  local owner="$1" description="$2"
  shift 2
  if "$@"; then
    printf '%s | PASS\n' "$description"
  else
    printf '%s | FAIL\n' "$description"
    printf 'BLOCKED %s: %s\n' "$owner" "$description" >&2
    result=1
  fi
}

ledge_start --as-dev
echo 'check | result'
verify B2 'yes CPU sample' check_cpu
verify B3 'disposable HTTP server discovery and stop' check_server
verify B2 'stale PID and normal/forced termination of disposable processes' check_terminate
verify B2 'protected PID guards' check_guards
verify B4 'temporary Git repository dirty/clean transitions' check_repos
if [[ "$result" == 0 ]]; then echo 'ALL PASS'; fi
exit "$result"
