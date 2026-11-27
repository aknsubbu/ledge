#!/usr/bin/env python3
"""S3 analysis. usage: analyze.py [--out DIR] [--md] [--scrub [--fixtures DIR]]
Reads out/statusline-<ns>-<pid>.json (+env-*.txt, marks.tsv, passthrough-report.json, user-statusline.*)."""
import argparse, glob, json, os, re, statistics, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))


def ns_of(path):
    m = re.match(r"(?:statusline|env)-(\d+)-\d+\.(?:json|txt)$", os.path.basename(path))
    return int(m.group(1)) if m else None


def load(out):
    caps = []
    for p in sorted(glob.glob(os.path.join(out, "statusline-*.json")), key=lambda p: ns_of(p) or 0):
        ns = ns_of(p)
        if ns is None:
            continue
        try:
            data = json.load(open(p, encoding="utf-8"))
            err = None
        except Exception as e:  # partial / invalid file == finding
            data, err = None, str(e)
        env = {}
        ep = p.replace("statusline-", "env-").replace(".json", ".txt")
        if os.path.exists(ep):
            for line in open(ep, encoding="utf-8", errors="replace"):
                if "=" in line:
                    k, v = line.rstrip("\n").split("=", 1)
                    env[k] = v
        caps.append({"path": p, "ns": ns, "t": ns / 1e9, "data": data, "err": err, "env": env})
    marks = []
    mp = os.path.join(out, "marks.tsv")
    if os.path.exists(mp):
        for line in open(mp):
            parts = line.rstrip("\n").split("\t")
            if len(parts) == 2 and parts[0].isdigit():
                marks.append((int(parts[0]) / 1e9, parts[1]))
    return caps, sorted(marks)


def get(d, *path):
    for k in path:
        if not isinstance(d, dict) or k not in d:
            return ("<absent>",)
        d = d[k]
    return d


ABS = ("<absent>",)


def tname(v):
    return "absent" if v == ABS else type(v).__name__


def keyshape(d, prefix=""):
    out = set()
    if isinstance(d, dict):
        for k, v in d.items():
            out.add(prefix + k + ":" + type(v).__name__)
            out |= keyshape(v, prefix + k + ".")
    return out


def analyze(out):
    caps, marks = load(out)
    good = [c for c in caps if c["data"] is not None]
    R = {"n_captures": len(caps), "n_invalid": len(caps) - len(good), "invalid": [c["err"] for c in caps if c["err"]]}
    if not good:
        return R, caps, marks
    t0 = good[0]["t"]
    # Q1 rate_limits
    q1 = {"present_in": sum(1 for c in good if "rate_limits" in c["data"]), "of": len(good), "windows": {}}
    for w in ("five_hour", "seven_day", "spend_limit"):
        has = [c for c in good if isinstance(c["data"].get("rate_limits"), dict) and w in c["data"]["rate_limits"]]
        q1["windows"][w] = {"present_in": len(has), "first_at_capture_index": (good.index(has[0]) + 1) if has else None,
                            "first_after_s": round(has[0]["t"] - t0, 1) if has else None}
    first_rl = next((c for c in good if "rate_limits" in c["data"]), None)
    q1["first_rate_limits_capture_index"] = (good.index(first_rl) + 1) if first_rl else None
    q1["rate_limits_null_or_empty"] = sum(1 for c in good if "rate_limits" in c["data"] and not c["data"]["rate_limits"])
    R["Q1"] = q1
    # Q2 resets_at
    q2 = {}
    now = time.time()
    for w in ("five_hour", "seven_day", "spend_limit"):
        vals = [get(c["data"], "rate_limits", w, "resets_at") for c in good]
        vals = [v for v in vals if v != ABS]
        if not vals:
            continue
        types = sorted({type(v).__name__ for v in vals})
        v = vals[-1]
        kind = "n/a"
        if isinstance(v, (int, float)) and not isinstance(v, bool):
            kind = "epoch_ms" if v > 1e11 else ("epoch_s" if 1e9 < v < 4e9 else "other-number")
            kind += " (integral)" if float(v).is_integer() else " (fractional)"
        elif isinstance(v, str):
            kind = "string"
        q2[w] = {"python_types": types, "last_value": v, "interpretation": kind,
                 "seconds_until_reset_at_last_capture": round(v - good[-1]["t"]) if isinstance(v, (int, float)) else None}
        up = [get(c["data"], "rate_limits", w, "used_percentage") for c in good]
        up = [x for x in up if x != ABS]
        q2[w]["used_percentage_types"] = sorted({type(x).__name__ for x in up})
        q2[w]["used_percentage_range"] = [min(x for x in up if isinstance(x, (int, float))), max(x for x in up if isinstance(x, (int, float)))] if any(isinstance(x, (int, float)) for x in up) else None
    R["Q2"] = q2
    # Q3 context_window.used_percentage
    seq = [get(c["data"], "context_window", "used_percentage") for c in good]
    R["Q3"] = {"first_value": None if seq[0] == ABS else seq[0], "first_type": tname(seq[0]),
               "null_count": sum(1 for v in seq if v is None), "absent_count": sum(1 for v in seq if v == ABS),
               "first_5": [("<absent>" if v == ABS else v) for v in seq[:5]], "total": len(seq),
               "first_non_null_at_capture_index": next((i + 1 for i, v in enumerate(seq) if isinstance(v, (int, float))), None)}
    # Q4 refreshInterval honoured when idle
    stops = [t for t, e in marks if e == "Stop"]
    idle_from = stops[-1] if stops else good[-1]["t"] - 60
    tail = [c["t"] for c in good if c["t"] >= idle_from]
    gaps = [round(b - a, 2) for a, b in zip(tail, tail[1:])]
    allgaps = [round(b["t"] - a["t"], 2) for a, b in zip(good, good[1:])]
    idle_span = (tail[-1] - tail[0]) if tail else 0
    med = statistics.median(gaps) if gaps else None
    R["Q4"] = {"idle_from_last_Stop_mark": bool(stops), "idle_window_s": round(idle_span, 1), "captures_in_idle": len(tail),
               "gaps_s": gaps, "median_gap_s": med, "max_gap_s": max(gaps) if gaps else None, "configured_refreshInterval_s": 5,
               "honoured": bool(gaps) and len(tail) >= 5 and med is not None and 3 <= med <= 8,
               "all_gaps_median_s": statistics.median(allgaps) if allgaps else None}
    # Q5 COLUMNS/LINES
    def envvals(k):
        return sorted({c["env"].get(k, "<no-sidecar>") for c in good})
    R["Q5"] = {k: envvals(k) for k in ("COLUMNS", "LINES", "TERM", "TERM_PROGRAM")}
    R["Q5"]["CLAUDE_vars_seen"] = sorted({k for c in good for k in c["env"] if k.startswith("CLAUDE")})
    R["Q5"]["set"] = any(v not in ("<unset>", "<no-sidecar>") for k in ("COLUMNS", "LINES") for v in R["Q5"][k])
    # key inventory
    inv = {}
    for c in good:
        for k in keyshape(c["data"]):
            inv[k] = inv.get(k, 0) + 1
    R["keys"] = dict(sorted(inv.items()))
    R["session_ids"] = sorted({str(c["data"].get("session_id")) for c in good})
    R["span_s"] = round(good[-1]["t"] - good[0]["t"], 1)
    R["mark_events"] = [e for _, e in marks]
    # Q6 / Q7
    pp = os.path.join(out, "passthrough-report.json")
    R["Q6"] = json.load(open(pp)) if os.path.exists(pp) else None
    up = os.path.join(out, "user-statusline.json")
    R["Q7"] = json.load(open(up)) if os.path.exists(up) else "not-run (run spikes/S3/user_statusline.sh)"
    return R, caps, marks


def verdicts(R):
    v = {}
    q1 = R.get("Q1")
    if q1:
        v["Q1"] = ("PRESENT" if q1["present_in"] else "ABSENT") + f" in {q1['present_in']}/{q1['of']} captures; windows: " + \
                  ", ".join(f"{w}={d['present_in']}" for w, d in q1["windows"].items())
    q2 = R.get("Q2")
    v["Q2"] = "; ".join(f"{w}: {d['python_types']} {d['interpretation']}" for w, d in q2.items()) if q2 else "n/a (no resets_at seen)"
    q3 = R.get("Q3")
    if q3:
        v["Q3"] = f"first={q3['first_value']!r} ({q3['first_type']}); null in {q3['null_count']}/{q3['total']}, absent in {q3['absent_count']}; first numeric at capture #{q3['first_non_null_at_capture_index']}"
    q4 = R.get("Q4")
    if q4:
        v["Q4"] = f"{'HONOURED' if q4['honoured'] else 'NOT honoured / inconclusive'}: {q4['captures_in_idle']} idle captures over {q4['idle_window_s']}s, median gap {q4['median_gap_s']}s"
    q5 = R.get("Q5")
    if q5:
        v["Q5"] = f"COLUMNS={q5['COLUMNS']} LINES={q5['LINES']}"
    q6 = R.get("Q6")
    if q6:
        bi = all(x["byte_identical"] and x["tee_exact"] for x in q6["byte_identity"].values())
        lat = q6["latency"]
        v["Q6"] = f"byte-identical on {len(q6['byte_identity'])} fixtures: {bi}; added median {lat['added_median_ms']:.1f} ms, added p95 {lat['added_p95_ms']:.1f} ms (budget 40) ; kill: " + \
                  ", ".join(f"{k} partial_final={d['final_files']} leftover_tmp={d['leftover_tmp']}" for k, d in q6["kill"].items())
    else:
        v["Q6"] = "passthrough_test.sh not run"
    v["Q7"] = json.dumps(R.get("Q7"))[:300]
    if q1:
        v["DECISION"] = ("rate_limits PRESENT -> proceed as indexed (usage ring from statusline rate_limits)." if q1["present_in"]
                         else "rate_limits ABSENT -> usage ring renders '—' with hint 'Not reported by Claude Code on this plan/version'; issue CHANGE note (C3 acceptance, U3 state).")
        if q1["present_in"] and not all(d["present_in"] for d in q1["windows"].values()):
            v["DECISION"] += " Note: some windows absent -> render each window independently."
    return v


HOME_RE = re.compile(r"/Users/[^/\s\"']+")


def scrub_str(s):
    s = s.replace(REPO, "/Users/me/Dev/ledge")
    s = s.replace(os.path.expanduser("~"), "/Users/me")
    s = HOME_RE.sub("/Users/me", s)
    # Claude encodes cwd as a dir name ("/" -> "-"): scrub "-Users-<name>-" too.
    return re.sub(r"-Users-[^-/\s\"']+-", "-Users-me-", s)


def scrub(o, key=""):
    if isinstance(o, dict):
        return {k: scrub(v, k) for k, v in o.items()}
    if isinstance(o, list):
        return [scrub(x, key) for x in o]
    if isinstance(o, str):
        if re.search(r"^(prompt|message|text|.*_prompt|.*_message|prompt_.*)$", key, re.I):
            return "<prompt>"
        if key == "session_id" and re.fullmatch(r"[0-9a-f-]{36}", o):
            return "00000000-0000-4000-8000-000000000000"
        return scrub_str(o)
    return o


def write_fixtures(out, fixdir):
    caps, _ = load(out)
    good = [c for c in caps if c["data"] is not None]
    if not good:
        print("no captures to scrub"); return
    pick, seen = [], set()
    def add(label, c):
        if c and c["path"] not in seen:
            seen.add(c["path"]); pick.append((label, c))
    add("first", good[0])
    add("first-with-rate-limits", next((c for c in good if "rate_limits" in c["data"]), None))
    add("last", good[-1])
    shapes = {}
    for c in good:
        shapes.setdefault(frozenset(keyshape(c["data"])), c)
    for i, c in enumerate(shapes.values()):
        add(f"shape{i}", c)
    os.makedirs(fixdir, exist_ok=True)
    for i, (label, c) in enumerate(pick[:8], 1):
        p = os.path.join(fixdir, f"statusline-{i:02d}-{label}.json")
        json.dump(scrub(c["data"]), open(p, "w"), indent=2, ensure_ascii=False); open(p, "a").write("\n")
        print("wrote", p)
    up = os.path.join(out, "user-statusline.json")
    if os.path.exists(up):
        p = os.path.join(fixdir, "user-statusline-config.json")
        json.dump(scrub(json.load(open(up))), open(p, "w"), indent=2, ensure_ascii=False); open(p, "a").write("\n"); print("wrote", p)
    so = os.path.join(out, "user-statusline.stdout")
    if os.path.exists(so):
        p = os.path.join(fixdir, "user-statusline-output.bin")
        data = open(so, "rb").read().decode("utf-8", "replace")
        open(p, "wb").write(scrub_str(data).encode()); print("wrote", p, "(raw output bytes, home scrubbed)")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(HERE, "out"))
    ap.add_argument("--md", action="store_true", help="print markdown answer table")
    ap.add_argument("--scrub", action="store_true")
    ap.add_argument("--fixtures", default=os.path.join(REPO, "docs", "spikes", "S3-fixtures"))
    a = ap.parse_args()
    R, caps, marks = analyze(a.out)
    if a.scrub:
        write_fixtures(a.out, a.fixtures); return
    if not R.get("Q1"):
        print(f"NO VALID CAPTURES in {a.out} (found {R['n_captures']} files, invalid: {R['invalid']}). Run RUNBOOK step 0/1."); sys.exit(1)
    V = verdicts(R)
    if a.md:
        print("| # | Question | Answer |\n|---|---|---|")
        qs = {"Q1": "rate_limits present / which windows", "Q2": "`resets_at` type", "Q3": "`context_window.used_percentage` null early?",
              "Q4": "`refreshInterval` honoured when idle", "Q5": "`COLUMNS`/`LINES` set", "Q6": "wrapper byte-identical + latency", "Q7": "existing user statusLine"}
        for k, q in qs.items():
            print(f"| {k[1]} | {q} | {V.get(k, '')} |".replace("\n", " "))
        print(f"\n**Decision:** {V.get('DECISION', '')}")
        return
    print(f"captures={R['n_captures']} invalid={R['n_invalid']} span={R['span_s']}s sessions={R['session_ids']} marks={R['mark_events']}\n")
    for k in ("Q1", "Q2", "Q3", "Q4", "Q5", "Q6", "Q7"):
        print(f"--- {k}: {V.get(k)}")
        if R.get(k) is not None and k not in ("Q6", "Q7"):
            print("    " + json.dumps(R[k], default=str)[:1200])
    print("\n--- key inventory (key:type -> #captures)")
    for k, n in R["keys"].items():
        print(f"    {k:60s} {n}")
    print(f"\nDECISION: {V.get('DECISION')}")


if __name__ == "__main__":
    main()
