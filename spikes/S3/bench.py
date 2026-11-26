#!/usr/bin/env python3
"""Timing harness (python is outside the measured path). usage: bench.py N stdin_file wrapper_script orig_cmd_file out_dir"""
import json, os, statistics, subprocess, sys, time
n, stdin_file, wrapper, orig_file, out_dir = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
data = open(stdin_file, "rb").read()
cmd = open(orig_file).read()
env_w = dict(os.environ, LEDGE_S3_ORIG=orig_file, LEDGE_S3_OUT=out_dir)
def run(argv, env):
    t = time.perf_counter_ns()
    subprocess.run(argv, input=data, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env)
    return (time.perf_counter_ns() - t) / 1e6
def p95(xs): xs = sorted(xs); return xs[min(len(xs) - 1, int(round(0.95 * len(xs))) - 1)]
for _ in range(5): run(["sh", "-c", cmd], os.environ); run(["/bin/bash", wrapper], env_w)  # warm-up
direct, wrapped = [], []
for _ in range(n):  # interleave to cancel drift
    direct.append(run(["sh", "-c", cmd], os.environ))
    wrapped.append(run(["/bin/bash", wrapper], env_w))
res = {"runs": n, "direct_ms": {"median": statistics.median(direct), "p95": p95(direct)},
       "wrapped_ms": {"median": statistics.median(wrapped), "p95": p95(wrapped)}}
res["added_median_ms"] = res["wrapped_ms"]["median"] - res["direct_ms"]["median"]
res["added_p95_ms"] = res["wrapped_ms"]["p95"] - res["direct_ms"]["p95"]
res["wrapper_p95_minus_direct_median_ms"] = res["wrapped_ms"]["p95"] - res["direct_ms"]["median"]
res["budget_ms"] = 40
res["within_budget"] = res["added_p95_ms"] < 40
print(json.dumps(res))
