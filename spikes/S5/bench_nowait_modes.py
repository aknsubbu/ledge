#!/usr/bin/env python3
"""S5: does the server process an event when the client closes immediately after sending (no read)? per hold mode."""
import json, time
from common import *
P = payload("Stop"); shim = f"{BIN}/s5-shim"; res = {}
for mode in ("plain", "consume-wrap"):
    srv = start_server(mode, 3000, f"nowait-{mode}.log")
    try:
        b = state()["started"]
        for _ in range(100): run_timed([shim, SOCK, "Stop", "150", "--no-wait"], P)
        time.sleep(0.5)
        d = state()["started"] - b
        res[mode] = {"sent": 100, "handler_invoked": d}
        print(f"mode={mode}: sent 100 fire-and-forget events, handler invoked {d} times")
    finally: stop_server(srv)
json.dump(res, open(f"{OUT}/nowait_modes.json", "w"))
