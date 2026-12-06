#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
perf() { python3 "$here/lib/perf.py" "$@"; }
test "$(perf percentile 95 $(seq 100))" = 95
test "$(perf percentile 50 10 20 30 40)" = 25
perf budget idle_cpu_pct 2.9
if perf budget idle_cpu_pct 3.1; then exit 1; fi
if perf budget rss_mb 300; then exit 1; fi
perf budget system_hz 1
printf '%s\n\n' 'data: {"name":"system","slice":{"data":{"fixture":true}}}' | perf sse-rate 1
if printf '%s\n\n' 'data: {"name":"system","slice":{"data":{"fixture":true}}}' \
  'data: {"name":"system","slice":{"data":{"fixture":true}}}' | perf sse-rate 2; then exit 1; fi
