import json, os, signal, socket, subprocess, sys, time, urllib.request
S = os.path.dirname(os.path.abspath(__file__))
BIN = f"{S}/.build/release"
OUT = f"{S}/out"
SOCK = f"{OUT}/s.sock"
FSOCK = f"{OUT}/f.sock"
PORT = 47899

def payload(event="Stop", target=2048):
    """~2 KB realistic hook stdin JSON."""
    cmd = "git status --porcelain=v2 --branch && " + " ".join(f"--flag-{i}=value-{i}" for i in range(80))
    d = {"session_id": "5f0c1a2e-8c1d-4a53-9a77-0123456789ab",
         "transcript_path": "/Users/example/.claude/projects/-Users-example-Dev-proj/5f0c1a2e.jsonl",
         "cwd": "/Users/example/Dev/proj", "permission_mode": "default", "hook_event_name": event,
         "tool_name": "Bash", "tool_input": {"command": cmd, "description": "inspect repo"}}
    s = json.dumps(d)
    pad = max(0, target - len(s))
    d["tool_input"]["description"] += "x" * pad
    return json.dumps(d).encode()

def pct(xs, p):
    xs = sorted(xs); k = (len(xs) - 1) * p / 100
    f = int(k); c = min(f + 1, len(xs) - 1)
    return xs[f] + (xs[c] - xs[f]) * (k - f)

def stats(xs):
    return {"n": len(xs), "min": min(xs), "p50": pct(xs, 50), "p95": pct(xs, 95), "p99": pct(xs, 99),
            "max": max(xs), "mean": sum(xs) / len(xs)}

def run_timed(cmd, inp=b""):
    t = time.perf_counter_ns()
    r = subprocess.run(cmd, input=inp, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    return (time.perf_counter_ns() - t) / 1e6, r

def http(path, method="GET", timeout=2):
    req = urllib.request.Request(f"http://127.0.0.1:{PORT}{path}", method=method, data=b"" if method == "POST" else None)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read().decode()

def state():
    return json.loads(http("/state"))

def start_server(mode, hold_max_ms=30000, log="server.log", sock=SOCK, port=PORT):
    env = dict(os.environ, S5_UDS=sock, S5_TCP_PORT=str(port), S5_LOG=f"{OUT}/{log}",
               S5_HOLD_MODE=mode, S5_HOLD_MAX_MS=str(hold_max_ms))
    p = subprocess.Popen([f"{BIN}/s5-server"], env=env, stdout=subprocess.DEVNULL, stderr=open(f"{OUT}/{log}.stderr", "ab"))
    for _ in range(200):
        if p.poll() is not None: raise RuntimeError("server died at start")
        try:
            if urllib.request.urlopen(f"http://127.0.0.1:{port}/ping", timeout=0.5).read() == b"pong-tcp" and os.path.exists(sock):
                return p
        except Exception: pass
        time.sleep(0.05)
    raise RuntimeError("server did not come up")

def stop_server(p, wait=5):
    if p.poll() is None:
        p.send_signal(signal.SIGTERM)
        try: p.wait(wait)
        except subprocess.TimeoutExpired:
            p.kill(); p.wait()
            return False
    return True

def start_fake(mode, path):
    p = subprocess.Popen([sys.executable, f"{S}/fakes.py", mode, path], stdout=subprocess.PIPE)
    if mode != "stale": p.stdout.readline()
    else: p.wait()
    return p
