#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$here/lib/e2e-common.sh"

work="$(mktemp -d /tmp/ledge-system.XXXXXX)"
load_pids=()
cleanup() {
  local pid
  for pid in "${load_pids[@]:-}"; do
    if [[ -n "$pid" ]] && jobs -pr | grep -Fxq "$pid"; then kill "$pid" 2>/dev/null || true; fi
    if [[ -n "$pid" ]]; then wait "$pid" 2>/dev/null || true; fi
  done
  ledge_stop
  rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

parse() { python3 "$here/lib/sysparse.py" "$@"; }
monotonic_seconds() { /usr/bin/perl -MTime::HiRes=clock_gettime,CLOCK_MONOTONIC -e 'printf "%.6f\n", clock_gettime(CLOCK_MONOTONIC)'; }

sample() {
  local label="$1" top_pid i start end elapsed cpu down up
  top -l 11 -s 1 -n 0 > "$work/$label.top" &
  top_pid=$!
  load_pids+=("$top_pid")
  start="$(monotonic_seconds)" || return
  netstat -ib > "$work/$label.net" || return
  for ((i=0; i<10; i++)); do
    sleep 1
    ledge_slice system | jq -ec 'select(.status == "ok").data' >> "$work/$label.jsonl" || return
  done
  end="$(monotonic_seconds)" || return
  elapsed="$(awk -v start="$start" -v end="$end" 'BEGIN {printf "%.6f", end-start}')" || return
  netstat -ib >> "$work/$label.net" || return
  wait "$top_pid" || return
  cpu="$(parse top-cpu --samples 10 "$work/$label.top")" || return
  down="$(parse netstat-rates --direction down --seconds="$elapsed" "$work/$label.net")" || return
  up="$(parse netstat-rates --direction up --seconds="$elapsed" "$work/$label.net")" || return
  python3 - "$label" "$work/$label.jsonl" "$cpu" "$down" "$up" <<'PY'
import json
import statistics
import sys

label, path, cpu_reference, down_reference, up_reference = sys.argv[1:]
with open(path) as captures:
    samples = [json.loads(line) for line in captures]
failed = False
for label_suffix, measured, reference, tolerance in (
    ("CPU %", [s["cpu"]["pct"] for s in samples], float(cpu_reference), 8),
    ("network down B/s", [s["net"]["downBps"] for s in samples], float(down_reference), max(float(down_reference) * 0.25, 50_000)),
    ("network up B/s", [s["net"]["upBps"] for s in samples], float(up_reference), max(float(up_reference) * 0.25, 50_000)),
):
    average = statistics.mean(measured)
    ok = abs(average - reference) <= tolerance
    failed |= not ok
    print(f"{label} {label_suffix} | {average:.1f} | {reference:.1f} | ±{tolerance:.1f} | {'PASS' if ok else 'FAIL'}")
    if not ok:
        print(f"BLOCKED B1: {label} {label_suffix}", file=sys.stderr)
sys.exit(failed)
PY
}

static_metrics() {
  local used memsize pressure disk_size disk_free
  vm_stat > "$work/vm" || return
  df -k / > "$work/df" || return
  ledge_slice system | jq -ec 'select(.status == "ok").data' > "$work/static.json" || return
  used="$(parse vm-used "$work/vm")" || return
  memsize="$(sysctl -n hw.memsize)" || return
  pressure="$(sysctl -n kern.memorystatus_vm_pressure_level)" || return
  disk_size="$(parse df-total "$work/df")" || return
  disk_free="$(parse df-free "$work/df")" || return
  python3 - "$work/static.json" "$used" "$memsize" "$pressure" "$disk_size" "$disk_free" <<'PY'
import json
import sys

path, used, total, pressure, size, free = sys.argv[1:]
with open(path) as capture:
    data = json.load(capture)
mem, disk = data["mem"], data["disk"]
used, total, size, free = map(int, (used, total, size, free))
pressure = {"1": "normal", "2": "warn", "4": "critical"}[pressure]
free_delta = disk["freeBytes"] - free
failed = False
for metric, measured, reference, tolerance, ok in (
    ("memory used bytes", mem["usedBytes"], used, f"±{total * 0.05:.0f}", abs(mem["usedBytes"] - used) <= total * 0.05),
    ("memory total bytes", mem["totalBytes"], total, "exact", mem["totalBytes"] == total),
    ("memory pressure", mem["pressure"], pressure, "exact", mem["pressure"] == pressure),
    ("disk total bytes", disk["totalBytes"], size, "±1 GB", abs(disk["totalBytes"] - size) <= 1_000_000_000),
    ("disk free bytes", disk["freeBytes"], free, f"-1/+50 GB (delta {free_delta:+d})", -1_000_000_000 <= free_delta <= 50_000_000_000),
):
    failed |= not ok
    print(f"{metric} | {measured} | {reference} | {tolerance} | {'PASS' if ok else 'FAIL'}")
    if not ok:
        print(f"BLOCKED B1: {metric}", file=sys.stderr)
sys.exit(failed)
PY
}

ledge_start --as-dev
ledge_wait '.system.status == "ok"' 30 || { echo 'BLOCKED B1: system slice never became ready' >&2; exit 1; }
echo 'metric | ledge | reference | tolerance | result'
result=0
sample idle || { echo 'BLOCKED B1: idle measurement' >&2; result=1; }
static_metrics || { echo 'BLOCKED B1: memory or disk measurement' >&2; result=1; }
echo "Swap (informational): $(sysctl -n vm.swapusage)"
cores="$(sysctl -n hw.logicalcpu)"
for ((i=0; i<cores/2; i++)); do
  yes >/dev/null &
  load_pids+=("$!")
done
dd if=/dev/zero of="$work/disk-load" bs=1m count=512 > "$work/dd.log" 2>&1 &
disk_pid=$!
load_pids+=("$disk_pid")
sample load || { echo 'BLOCKED B1: loaded measurement' >&2; result=1; }
if ! wait "$disk_pid"; then
  cat "$work/dd.log" >&2
  result=1
fi
if [[ "$result" == 0 ]]; then echo 'ALL PASS'; fi
exit "$result"
