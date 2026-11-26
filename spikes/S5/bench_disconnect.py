#!/usr/bin/env python3
"""S5 disconnect detection. usage: bench_disconnect.py <mode> [N]
For each trial: start a held PermissionRequest via the shim, then (a) kill -9 the shim, or (b) let the shim's own
timeout fire, or (c) half-close. Measure how long until the server-side handler task is cancelled (/state active==0
with cancelled+1), or whether it runs to the end of the hold (completed+1 = never detected)."""
import json, signal, subprocess, sys, time
from common import *
mode = sys.argv[1]; N = int(sys.argv[2]) if len(sys.argv) > 2 else 20
HOLD = 2500 if mode == "plain" else 6000
shim = f"{BIN}/s5-shim"; PR = payload("PermissionRequest")
out = {"mode": mode, "hold_max_ms": HOLD, "kill9": [], "shim_timeout": [], "half_close": [], "events": []}
srv = start_server(mode, HOLD, f"disc-{mode}.log")

def ensure_server():
    global srv
    if srv.poll() is not None:
        out["events"].append(f"server DIED rc={srv.returncode}; restarting")
        srv = start_server(mode, HOLD, f"disc-{mode}.log")

def trial(kind):
    ensure_server()
    st0 = state()
    args = [shim, SOCK, "PermissionRequest", "400" if kind == "shim_timeout" else "60000"] + (["--half-close"] if kind == "half_close" else [])
    p = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    p.stdin.write(PR); p.stdin.close()
    t_wait = time.perf_counter()
    handler_started = False
    while time.perf_counter() - t_wait < 2:
        try:
            if srv.poll() is not None: break
            if state()["active"] >= 1: handler_started = True; break
        except Exception: pass
        time.sleep(0.003)
    if kind == "kill9":
        time.sleep(0.15)
        if p.poll() is None: p.send_signal(signal.SIGKILL)
        t_gone = time.perf_counter(); p.wait()
    elif kind == "shim_timeout":
        p.wait(); t_gone = time.perf_counter()
    else:  # half_close: shim stays alive until its 60 s timeout; give it a moment then kill
        time.sleep(0.4); t_gone = time.perf_counter()
    # watch server
    seen = None; died = False
    while time.perf_counter() - t_gone < HOLD / 1000 + 2.5:
        if srv.poll() is not None: died = True; break
        try: s = state()
        except Exception: time.sleep(0.003); continue
        if s["active"] == 0 and handler_started: seen = time.perf_counter(); break
        if kind == "half_close" and not handler_started and s["started"] > st0["started"]: pass
        time.sleep(0.003)
    if kind == "half_close" and p.poll() is None: p.kill(); p.wait()
    time.sleep(0.05)
    try: s1 = state()
    except Exception: s1 = None
    r = {"handler_started": handler_started, "server_died": died,
         "latency_ms": (seen - t_gone) * 1000 if seen else None,
         "cancelled": (s1["cancelled"] - st0["cancelled"]) if s1 else None,
         "completed_uncancelled": (s1["completed"] - st0["completed"]) if s1 else None,
         "handler_invoked": (s1["started"] - st0["started"]) if s1 else None}
    if died: r["returncode"] = srv.returncode
    return r

try:
    for kind, n in (("kill9", N), ("shim_timeout", max(5, N // 2)), ("half_close", 5)):
        for i in range(n):
            r = trial(kind); out[kind].append(r)
            print(mode, kind, i, json.dumps(r), flush=True)
            if r["server_died"]: break
finally:
    stop_server(srv)
for kind in ("kill9", "shim_timeout"):
    ls = [r["latency_ms"] for r in out[kind] if r["latency_ms"] is not None]
    cancelled = sum(1 for r in out[kind] if r["cancelled"])
    out[kind + "_summary"] = {"trials": len(out[kind]), "cancelled": cancelled,
                              "never_detected": sum(1 for r in out[kind] if r["completed_uncancelled"]),
                              "latency_ms": stats(ls) if ls else None}
    print(mode, kind, "SUMMARY", json.dumps(out[kind + "_summary"]), flush=True)
json.dump(out, open(f"{OUT}/disconnect_{mode}.json", "w"), indent=1)
