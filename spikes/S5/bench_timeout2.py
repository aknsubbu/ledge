#!/usr/bin/env python3
"""S5: which shim reply-timeout keeps wall p95 <= 50 ms against an accept-but-silent listener?"""
import json, os
from common import *
P = payload("Stop"); shim = f"{BIN}/s5-shim"; res = {}
fp = start_fake("silent", FSOCK)
try:
    for to in (15, 20, 150):
        xs = [run_timed([shim, FSOCK, "Stop", str(to)], P)[0] for _ in range(200)]
        res[to] = {"summary": stats(xs), "raw_ms": xs}; s = res[to]["summary"]
        print(f"silent listener, shim reply timeout {to:3d} ms: wall p50={s['p50']:5.1f} p95={s['p95']:5.1f} p99={s['p99']:5.1f} max={s['max']:5.1f}", flush=True)
finally:
    fp.kill(); fp.wait(); os.path.exists(FSOCK) and os.unlink(FSOCK)
json.dump(res, open(f"{OUT}/timeout2_raw.json", "w"))
