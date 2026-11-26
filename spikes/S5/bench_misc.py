#!/usr/bin/env python3
"""S5 misc: two Applications in one ServiceGroup, socket perms, shutdown with a held request, stale socket after crash,
second-instance behaviour, long socket path."""
import json, os, signal, subprocess, time
from common import *
res = {}; P = payload("Stop"); PR = payload("PermissionRequest"); shim = f"{BIN}/s5-shim"
def sh(cmd): 
    r = subprocess.run(cmd, shell=True, capture_output=True, text=True); return (r.stdout + r.stderr).strip()
def log(k, v): res[k] = v; print(k, "=>", v, flush=True)

# 1 + 2: two apps, one ServiceGroup
srv = start_server("consume-wrap", 30000, "misc-server.log")
log("uds_ingest_204", sh(f"curl -s --unix-socket {SOCK} -X POST http://x/ingest/hook -d '{{\"event\":\"Stop\"}}' -o /dev/null -w '%{{http_code}}'"))
log("tcp_ping", sh(f"curl -s http://127.0.0.1:{PORT}/ping"))
log("tcp_does_not_serve_ingest", sh(f"curl -s -X POST http://127.0.0.1:{PORT}/ingest/hook -d '{{}}' -o /dev/null -w '%{{http_code}}'"))
log("uds_does_not_serve_ping", sh(f"curl -s --unix-socket {SOCK} http://x/ping -o /dev/null -w '%{{http_code}}'"))
log("socket_mode_as_created (umask 022)", sh(f"stat -f '%Sp %Su' {SOCK}"))
log("tcp_bind", sh(f"lsof -nP -iTCP:{PORT} -sTCP:LISTEN | tail -1 | awk '{{print $9}}'"))
stop_server(srv)

# 3: shutdown with a held request, per mode
for mode, hold in (("consume-wrap", 30000), ("plain", 20000)):
    srv = start_server(mode, hold, f"misc-shutdown-{mode}.log")
    p = subprocess.Popen([shim, SOCK, "PermissionRequest", "60000"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    p.stdin.write(PR); p.stdin.close()
    for _ in range(200):
        if state()["active"] == 1: break
        time.sleep(0.01)
    t = time.perf_counter(); srv.send_signal(signal.SIGTERM)
    try: srv.wait(25); how = "exited"
    except subprocess.TimeoutExpired: srv.kill(); srv.wait(); how = "HUNG (killed after 25 s)"
    dt = time.perf_counter() - t
    shim_rc = p.wait(30); shim_out = p.stdout.read()
    log(f"sigterm_with_held_request[{mode}]", {"result": how, "seconds": round(dt, 2), "shim_exit": shim_rc, "shim_stdout": shim_out.decode(),
                                              "sock_file_left": os.path.exists(SOCK)})
    if os.path.exists(SOCK): os.unlink(SOCK)

# 4: kill -9 server -> stale file -> restart
srv = start_server("consume-wrap", 30000, "misc-crash.log")
srv.kill(); srv.wait()
log("after_kill9_server_sock_file_exists", os.path.exists(SOCK))
r = run_timed([shim, SOCK, "Stop", "150", "--timing"], P)[1]
log("shim_vs_stale_file_after_server_kill9", {"exit": r.returncode, "stdout": r.stdout.decode(), "stderr": r.stderr.decode().strip()})
srv = start_server("consume-wrap", 30000, "misc-restart.log")   # cleanupExistingSocketFile:true
r = run_timed([shim, SOCK, "Stop", "150", "--timing"], P)[1]
log("shim_after_restart_over_stale_file", {"exit": r.returncode, "stderr": r.stderr.decode().strip()})

# 5: second instance steals the socket path
srvB = None
try:
    srvB = start_server("consume-wrap", 30000, "misc-instB.log", sock=SOCK, port=47898)
    before = (state()["started"], json.loads(urllib.request.urlopen("http://127.0.0.1:47898/state").read())["started"])
    subprocess.run([shim, SOCK, "Stop", "150"], input=P)
    after = (state()["started"], json.loads(urllib.request.urlopen("http://127.0.0.1:47898/state").read())["started"])
    log("second_instance_same_path", {"A_handled": after[0] - before[0], "B_handled": after[1] - before[1],
                                      "note": "B started without error and now receives the shim's request; A is still running but orphaned"})
finally:
    if srvB: stop_server(srvB)
stop_server(srv)
if os.path.exists(SOCK): os.unlink(SOCK)

# 6: long socket path
long_dir = OUT + "/" + "d" * 60
os.makedirs(long_dir, exist_ok=True)
lp = long_dir + "/ingest.sock"
env = dict(os.environ, S5_UDS=lp, S5_TCP_PORT="47897", S5_LOG=f"{OUT}/misc-long.log", S5_HOLD_MODE="consume-wrap")
p = subprocess.Popen([f"{BIN}/s5-server"], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
time.sleep(1.5)
alive = p.poll() is None
if alive: p.terminate()
o, e = p.communicate(timeout=10)
log("long_path_bind", {"path_len": len(lp), "server_alive_after_1.5s": alive, "returncode": p.returncode, "stderr_tail": e.decode()[-300:]})
os.rmdir(long_dir) if os.path.isdir(long_dir) and not os.listdir(long_dir) else None
real = os.path.expanduser("~/Library/Application Support/Ledge/run/ingest.sock")
log("real_ingest_path_len", len(real))
log("sun_path_max_bytes", 104)
json.dump(res, open(f"{OUT}/misc.json", "w"), indent=1)
