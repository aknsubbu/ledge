#!/usr/bin/env python3
"""S5: fire-and-forget shim (--no-wait) for non-decision events: latency up/silent, and server still handles every event."""
import json, os
from common import *
P = payload("Stop"); shim = f"{BIN}/s5-shim"; res = {}
def bench(name, cmd, n=200):
    for _ in range(10): run_timed(cmd, P)
    xs = [run_timed(cmd, P)[0] for _ in range(n)]
    res[name] = {"summary": stats(xs), "raw_ms": xs}; s = res[name]["summary"]
    print(f"{name:42s} p50={s['p50']:6.2f} p95={s['p95']:6.2f} p99={s['p99']:6.2f} max={s['max']:6.2f}", flush=True)
srv = start_server("consume-wrap", 30000, "nowait-server.log")
try:
    before = state()["started"]
    bench("UP no-wait posix shim", [shim, SOCK, "Stop", "150", "--no-wait"])
    import time; time.sleep(0.3)
    after = state()["started"]
    res["server_handled"] = {"sent": 210, "server_started_delta": after - before}
    print(f"events sent=210 handled by server={after-before}")
    bench("UP wait-for-204 posix shim (reference)", [shim, SOCK, "Stop", "150"])
finally: stop_server(srv)
fp = start_fake("silent", FSOCK)
try: bench("SILENT listener no-wait", [shim, FSOCK, "Stop", "150", "--no-wait"], n=100)
finally:
    fp.kill(); fp.wait(); os.path.exists(FSOCK) and os.unlink(FSOCK)
json.dump(res, open(f"{OUT}/nowait_raw.json", "w"))
