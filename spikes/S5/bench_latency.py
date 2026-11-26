#!/usr/bin/env python3
"""S5 latency matrix. Wall-clock spawn->exit (perf_counter around subprocess.run) with ~2 KB stdin."""
import json, os, subprocess, sys, time
from common import *

N, WARM = 200, 10
res = {}
def bench(name, cmd, inp=b"", n=N, expect_exit0=True):
    first, r0 = run_timed(cmd, inp)           # first exec of this invocation, reported separately
    for _ in range(WARM): run_timed(cmd, inp)
    xs = []; bad = 0; out_nonempty = 0; last = None
    for _ in range(n):
        ms, r = run_timed(cmd, inp)
        xs.append(ms); last = r
        if r.returncode != 0: bad += 1
        if r.stdout: out_nonempty += 1
    st = stats(xs); st.update(first_ms=first, nonzero_exit=bad, nonempty_stdout=out_nonempty,
                              last_stderr=(last.stderr.decode().strip()[-200:] if last.stderr else ""))
    res[name] = {"summary": st, "raw_ms": xs}
    print(f"{name:46s} p50={st['p50']:6.2f} p95={st['p95']:6.2f} p99={st['p99']:6.2f} max={st['max']:7.2f} first={first:7.2f} nz={bad} out={out_nonempty}", flush=True)

P = payload("Stop"); PR = payload("PermissionRequest")
shim = f"{BIN}/s5-shim"; shimF = f"{BIN}/s5-shim-foundation"
srv = start_server("consume-wrap", 30000, "latency-server.log")
try:
    bench("baseline /usr/bin/true", ["/usr/bin/true"])
    bench("startup s5-trivial (no Foundation)", [f"{BIN}/s5-trivial"])
    bench("startup s5-trivial-foundation (+JSONSerialization)", [f"{BIN}/s5-trivial-foundation"])
    for label, extra in [("", []), (" +ancestry", ["--ancestry"]), (" +ps-tty", ["--ps-tty"]), (" +ancestry+ps-tty", ["--ancestry", "--ps-tty"])]:
        bench(f"UP posix shim{label}", [shim, SOCK, "Stop", "150"] + extra, P)
    bench("UP foundation shim (JSONSerialization)", [shimF, SOCK, "Stop", "150"], P)
    bench("UP foundation shim +ancestry+ps-tty", [shimF, SOCK, "Stop", "150", "--ancestry", "--ps-tty"], P)
finally:
    stop_server(srv)

# down scenarios
if os.path.exists(SOCK): os.unlink(SOCK)
bench("DOWN socket file missing (150ms to)", [shim, SOCK, "Stop", "150"], P)
bench("DOWN socket file missing +ancestry+ps-tty", [shim, SOCK, "Stop", "150", "--ancestry", "--ps-tty"], P)
start_fake("stale", FSOCK)
print("stale socket file present:", os.path.exists(FSOCK))
bench("DOWN stale socket file (no listener)", [shim, FSOCK, "Stop", "150"], P)
os.unlink(FSOCK)
for mode in ["silent", "noaccept"]:
    fp = start_fake(mode, FSOCK)
    try:
        for to in (30, 150):
            # 20 runs only: each run costs the full timeout
            bench(f"DOWN {mode} listener, shim timeout {to}ms", [shim, FSOCK, "Stop", str(to)], P, n=60)
        bench(f"DOWN {mode} listener, PermissionRequest, to 150ms", [shim, FSOCK, "PermissionRequest", "150"], PR, n=30)
    finally:
        fp.kill(); fp.wait()
        if os.path.exists(FSOCK): os.unlink(FSOCK)

json.dump(res, open(f"{OUT}/latency_raw.json", "w"))
with open(f"{OUT}/latency_summary.txt", "w") as f:
    f.write("name | n | p50 ms | p95 ms | p99 ms | max ms | first-exec ms | nonzero exits | runs with stdout\n")
    for k, v in res.items():
        s = v["summary"]
        f.write(f"{k} | {s['n']} | {s['p50']:.2f} | {s['p95']:.2f} | {s['p99']:.2f} | {s['max']:.2f} | {s['first_ms']:.2f} | {s['nonzero_exit']} | {s['nonempty_stdout']}\n")
print("wrote latency_summary.txt")
