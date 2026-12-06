#!/usr/bin/env python3
"""Budget arithmetic, bounded shim timing, and SSE stream accounting."""

import argparse
import collections
import json
import math
import os
from pathlib import Path
import socket
import statistics
import subprocess
import sys
import threading
import time

BUDGETS = {
    "idle_cpu_pct": (3, False),
    "rss_mb": (300, False),
    "hook_up_ms": (30, False),
    "hook_down_ms": (50, False),
    "statusline_ms": (40, False),
    "system_hz": (1, True),
    "system_duplicates": (0, True),
}


def percentile(p, numbers):
    if not 0 <= p <= 100:
        raise ValueError("percentile must be between 0 and 100")
    if p == 50:
        return statistics.median(numbers)
    ordered = sorted(numbers)
    return ordered[max(0, math.ceil(p * len(ordered) / 100) - 1)]


def budget(metric, value):
    limit, inclusive = BUDGETS[metric]
    passed = value <= limit if inclusive else value < limit
    print(f"{'PASS' if passed else 'FAIL'} {metric} {value:g} {limit:g}")
    return passed


def finite(value):
    number = float(value)
    if not math.isfinite(number):
        raise argparse.ArgumentTypeError("expected a finite number")
    return number


def samples(command, payload, iterations, expected):
    timings = []
    for _ in range(iterations):
        started = time.perf_counter_ns()
        result = subprocess.run(command, input=payload, capture_output=True, check=True, timeout=2)
        timings.append((time.perf_counter_ns() - started) / 1_000_000)
        if result.stdout != expected or result.stderr:
            raise ValueError(f"unexpected output from {Path(command[0]).name}")
    return percentile(95, timings)


def shim_latency(hook, wrapper, original, hooks, statusline, iterations, connected, socket_fixtures):
    baseline = samples(["/usr/bin/true"], b"", iterations, b"")
    print(f"spawn baseline p95: {baseline:.3f} ms")
    observed = samples([hook, "SessionStart"], hooks.read_bytes(), iterations, b"")
    if socket_fixtures:
        stale_and_stalled(hook, hooks.read_bytes(), iterations, baseline)
    data = statusline.read_bytes()
    expected = subprocess.run([original], input=data, capture_output=True, check=True, timeout=2).stdout
    native = samples([original], data, min(100, iterations), expected)
    wrapped = samples([wrapper], data, min(100, iterations), expected)
    print(f"hook p95 {observed:.3f} ms, original statusline p95 {native:.3f} ms, wrapper p95 {wrapped:.3f} ms")
    metric = "hook_up_ms" if connected else "hook_down_ms"
    results = [
        budget(metric, max(0, observed - baseline)),
        budget("statusline_ms", wrapped - native),
    ]
    return 0 if all(results) else 1


def stale_and_stalled(hook, payload, iterations, baseline):
    run_dir = Path(os.environ["LEDGE_HOME"]) / "run"
    run_dir.mkdir()
    path = run_dir / "ingest.sock"
    with socket.socket(socket.AF_UNIX) as listener:
        listener.bind(str(path))
    stale = samples([hook, "SessionStart"], payload, iterations, b"")
    stale_ok = budget("hook_down_ms", max(0, stale - baseline))
    path.unlink()

    with socket.socket(socket.AF_UNIX) as listener:
        listener.bind(str(path))
        listener.listen()
        listener.settimeout(1)
        peer_accepted = threading.Event()
        release_peer = threading.Event()

        def hold():
            try:
                connection, _ = listener.accept()
            except TimeoutError:
                return
            with connection:
                peer_accepted.set()
                release_peer.wait(2)

        worker = threading.Thread(target=hold)
        worker.start()
        try:
            elapsed = samples([hook, "SessionStart"], payload, 1, b"")
        finally:
            release_peer.set()
            worker.join()
        if not peer_accepted.is_set() or elapsed >= 500:
            raise ValueError(f"stall fixture was not accepted and released within 500 ms ({elapsed:.3f} ms)")
        print(f"PASS accept-without-reply {elapsed:.3f} ms")
    path.unlink()
    if not stale_ok:
        raise ValueError("stale-socket budget exceeded")


def sse_rate(seconds, stream):
    counts = collections.Counter()
    previous = None
    duplicates = 0
    fields = []
    for line in stream:
        line = line.rstrip("\r\n")
        if line.startswith("data:"):
            fields.append(line[5:].lstrip(" "))
        elif not line and fields:
            event = json.loads("\n".join(fields))
            fields = []
            name = event.get("name")
            if name is None:
                continue
            counts[name] += 1
            if name == "system":
                data = event["slice"]["data"]
                duplicates += int(counts["system"] > 1 and data == previous)
                previous = data
    if not counts:
        raise ValueError("no slice events captured")
    print(json.dumps({name: count / seconds for name, count in sorted(counts.items())}))
    rates_ok = budget("system_hz", counts["system"] / seconds)
    duplicates_ok = budget("system_duplicates", duplicates)
    return 0 if rates_ok and duplicates_ok else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    quantile = commands.add_parser("percentile")
    quantile.add_argument("p", type=finite)
    quantile.add_argument("numbers", type=finite, nargs="+")
    check = commands.add_parser("budget")
    check.add_argument("metric", choices=BUDGETS)
    check.add_argument("value", type=finite)
    rates = commands.add_parser("sse-rate")
    rates.add_argument("seconds", type=finite)
    measure = commands.add_parser("shim-latency")
    for arg in ["hook", "wrapper", "original", "hooks", "statusline"]:
        measure.add_argument(arg, type=Path)
    measure.add_argument("--iterations", type=int, default=200)
    modes = measure.add_mutually_exclusive_group()
    modes.add_argument("--socket-fixtures", action="store_true")
    modes.add_argument("--connected", action="store_true")
    args = parser.parse_args()
    if args.command == "percentile":
        print(f"{percentile(args.p, args.numbers):g}")
    elif args.command == "budget":
        return 0 if budget(args.metric, args.value) else 1
    elif args.command == "sse-rate":
        if args.seconds <= 0:
            parser.error("capture duration must be positive")
        return sse_rate(args.seconds, sys.stdin)
    else:
        if args.iterations < 1 or not os.environ.get("LEDGE_HOME"):
            parser.error("positive iterations and a temporary LEDGE_HOME are required")
        return shim_latency(args.hook, args.wrapper, args.original, args.hooks, args.statusline,
                            args.iterations, args.connected, args.socket_fixtures)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
