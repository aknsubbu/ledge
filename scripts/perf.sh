#!/usr/bin/env bash
# Headless loopback phase. The visible and paired-client phases require a separate controlled Mac run.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
source "$repo/scripts/lib/e2e-common.sh"
if [ -z "${LEDGE_APP_BUNDLE:-}" ]; then
  echo 'Set LEDGE_APP_BUNDLE to an isolated release build before measuring.' >&2
  exit 2
fi
if pgrep -fl 'com\.apple\.WebKit'; then
  echo 'BLOCKED: WebKit processes are already running.' >&2
  exit 2
else
  status=$?
  if [ "$status" -ne 1 ]; then
    echo 'BLOCKED: cannot inspect WebKit processes.' >&2
    exit 2
  fi
fi
trap ledge_stop EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
ledge_start --as-dev
measure="$repo/scripts/lib/perf.py"
samples="$_ledge_owned_root/samples.tsv"
events="$_ledge_owned_root/events.txt"
curl --silent --show-error --fail --no-buffer --noproxy '*' --max-time 300 \
  --cookie "ledge_token=$LEDGE_TOKEN" "http://127.0.0.1:$LEDGE_PORT/api/events" > "$events" &
sse_pid=$!
cleanup() {
  kill "$sse_pid" 2>/dev/null || true
  wait "$sse_pid" 2>/dev/null || true
  ledge_stop
}
trap cleanup EXIT
for ((i = 0; i < 120; i++)); do
  ps -o %cpu=,rss= -p "$LEDGE_PID" >> "$samples"
  sleep 5
done
failed=0
read -r cpu rss < <(awk '{cpu += $1; if ($2 > peak) peak = $2} END {print cpu / NR, peak / 1024}' "$samples")
python3 "$measure" budget idle_cpu_pct "$cpu" || failed=1
python3 "$measure" budget rss_mb "$rss" || failed=1
if wait "$sse_pid"; then
  echo 'SSE closed before the capture deadline.' >&2
  failed=1
else
  status=$?
  if [ "$status" -ne 28 ]; then
    echo "SSE capture failed (curl $status)." >&2
    failed=1
  fi
fi
python3 "$measure" sse-rate 300 < "$events" || failed=1
exit "$failed"
