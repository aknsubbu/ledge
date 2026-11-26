#!/usr/bin/env python3
"""S5: timeout precision (SO_RCVTIMEO vs poll) against a silent listener, noaccept behaviour, and first-exec cost of a fresh binary."""
import json, os, shutil, subprocess
from common import *
res = {}
P = payload("Stop")
shim = f"{BIN}/s5-shim"
fp = start_fake("silent", FSOCK)
try:
    for to in (30, 50, 150):
        for flag in ([], ["--poll"]):
            name = f"silent timeout={to}ms {'poll' if flag else 'SO_RCVTIMEO'}"
            xs = [run_timed([shim, FSOCK, "Stop", str(to)] + flag, P)[0] for _ in range(60)]
            res[name] = {"summary": stats(xs), "raw_ms": xs}
            s = res[name]["summary"]
            print(f"{name:40s} p50={s['p50']:6.1f} p95={s['p95']:6.1f} max={s['max']:6.1f} (overshoot p50 = {s['p50']-to-2:+.1f} ms after ~2 ms spawn)", flush=True)
finally:
    fp.kill(); fp.wait()
    if os.path.exists(FSOCK): os.unlink(FSOCK)

# noaccept: listen(0), never accept
fp = start_fake("noaccept", FSOCK)
try:
    xs = [run_timed([shim, FSOCK, "Stop", "150"], P)[0] for _ in range(40)]
    res["noaccept timeout=150 sequence"] = {"raw_ms": xs}
    print("noaccept per-run ms (in order):", " ".join(f"{x:.0f}" for x in xs))
finally:
    fp.kill(); fp.wait()
    if os.path.exists(FSOCK): os.unlink(FSOCK)

# first exec of a freshly copied (never executed) binary vs second exec
fe = []
for i in range(8):
    dst = f"{OUT}/shimcopy{i}"
    shutil.copyfile(shim, dst); os.chmod(dst, 0o755)
    a = run_timed([dst, FSOCK, "Stop", "150"], P)[0]
    b = run_timed([dst, FSOCK, "Stop", "150"], P)[0]
    c = run_timed([dst, FSOCK, "Stop", "150"], P)[0]
    fe.append((a, b, c)); os.unlink(dst)
    print(f"fresh copy {i}: 1st={a:.1f} ms 2nd={b:.1f} ms 3rd={c:.1f} ms")
res["first_exec_fresh_copy"] = fe
json.dump(res, open(f"{OUT}/timeout_raw.json", "w"))
