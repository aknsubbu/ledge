#!/usr/bin/env python3
"""S1 analysis: turn spikes/S1/out/ into the answer table for docs/spikes/S1-permission-request.md.

Usage:
  analyze.py                      # analyse spikes/S1/out
  analyze.py --out DIR            # analyse another dir
  analyze.py --fixtures DIR       # also write scrubbed fixtures (home -> /Users/me, prompt -> <prompt>)
  analyze.py --selftest           # build a synthetic out/ in a temp dir and analyse it

Everything printed is Markdown. "AUTO" verdicts come from probe evidence; "HUMAN" ones come from the
obs.sh observations the runbook asks you to record. Missing evidence prints MISSING, never a guess.
"""
import argparse, json, os, re, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
HOME_RE = re.compile(r"/Users/[^/\"\s]+")
# Claude encodes cwd as a dir name by turning "/" into "-": "-Users-<name>-Dev-..." must be scrubbed too.
HOME_DASH_RE = re.compile(r"-Users-[^-/\"\s]+-")
EXPECTED_ORDER = ["UserPromptSubmit", "PreToolUse", "PermissionRequest", "Notification", "Stop"]


def kv(path):
    d = {}
    try:
        with open(path) as f:
            for line in f:
                line = line.rstrip("\n")
                if "=" in line:
                    k, v = line.split("=", 1)
                    d[k] = v
    except OSError:
        pass
    return d


def short(path_or_id):
    return os.path.basename(path_or_id)


def load(out):
    files = sorted(os.listdir(out)) if os.path.isdir(out) else []
    ev, kills, scen, obs = [], [], [], []
    for f in files:
        m = re.match(r"^(\d+)-([A-Za-z]+)\.json$", f)
        if m:
            ns, event = int(m.group(1)), m.group(2)
            ident = f"{ns}-{event}"
            try:
                with open(os.path.join(out, f)) as fh:
                    payload = json.load(fh)
            except Exception:
                payload = {"_parse_error": True}
            anc = []
            try:
                with open(os.path.join(out, ident + ".ancestors.txt")) as fh:
                    for line in fh:
                        p = line.rstrip("\n").split("|", 4)
                        if len(p) == 5:
                            anc.append(dict(pid=p[0], ppid=p[1], tty=p[2], comm=p[3].strip(), cmd=p[4]))
            except OSError:
                pass
            exe = []
            try:
                with open(os.path.join(out, ident + ".exe.txt")) as fh:
                    exe = [l.strip() for l in fh if l.strip()]
            except OSError:
                pass
            ev.append(dict(ns=ns, event=event, id=ident, file=f, payload=payload, anc=anc, exe=exe,
                           meta=kv(os.path.join(out, ident + ".meta.txt")),
                           end=kv(os.path.join(out, ident + ".end"))))
            continue
        m = re.match(r"^(\d+)-KILLED-([A-Z]+)$", f)
        if m:
            d = kv(os.path.join(out, f)); d.update(ns=int(m.group(1)), sig=m.group(2), file=f)
            kills.append(d); continue
        m = re.match(r"^(\d+)-SCENARIO-(.+)$", f)
        if m:
            d = kv(os.path.join(out, f)); d.update(ns=int(m.group(1)), label=m.group(2), file=f)
            scen.append(d); continue
        m = re.match(r"^(\d+)-OBS-(.+)$", f)
        if m:
            d = kv(os.path.join(out, f)); d.update(ns=int(m.group(1)), label=m.group(2), file=f)
            obs.append(d); continue
    ev.sort(key=lambda e: e["ns"]); scen.sort(key=lambda s: s["ns"]); obs.sort(key=lambda o: o["ns"])
    return ev, kills, scen, obs


def ms(a, b):
    return (b - a) / 1e6


def sleep_secs(mode):
    m = re.match(r"sleep:(\d+)", mode or "")
    return int(m.group(1)) if m else 0


def build_windows(ev, kills, scen, obs):
    wins = []
    for i, s in enumerate(scen):
        end = scen[i + 1]["ns"] if i + 1 < len(scen) else float("inf")
        w = dict(label=s["label"], mode=s.get("mode", "?"), start=s["ns"], end=end, events=[], perm=[],
                 obs={}, obs_list=[], marker=s["file"])
        wins.append(w)
    for e in ev:
        for w in wins:
            if w["start"] <= e["ns"] < w["end"]:
                w["events"].append(e)
                if e["event"] == "PermissionRequest":
                    w["perm"].append(e)
    for o in obs:
        for w in wins:
            if w["start"] <= o["ns"] < w["end"] and w["label"] == o["label"]:
                w["obs_list"].append(o)
                for k, v in o.items():
                    if k not in ("ns", "label", "file", "scenario"):
                        w["obs"][k] = v
    killmap = {k.get("id"): k for k in kills}
    now = time.time_ns()
    for w in wins:
        for p in w["perm"]:
            p["outcome"] = outcome(p, killmap, now)
    return wins


def outcome(p, killmap, now):
    k = killmap.get(p["id"])
    if k:
        return dict(kind="KILLED", sig=k["sig"], at=k["ns"], elapsed_ms=int(k.get("elapsed_ms", 0)),
                    text=f"KILLED-{k['sig']} after {k.get('elapsed_ms','?')} ms", file=k["file"])
    if p["end"]:
        e = p["end"]
        if e.get("ppid_at_end") == "1" and p["meta"].get("probe_ppid") not in (None, "", "1"):
            return dict(kind="ORPHANED", at=int(e.get("end_ns", 0)), elapsed_ms=int(e.get("elapsed_ms", 0)),
                        text=f"ORPHANED (parent killed, probe survived; ran {e.get('elapsed_ms','?')} ms, ppid became 1)",
                        file=p["id"] + ".end")
        return dict(kind="COMPLETED", at=int(e.get("end_ns", 0)), elapsed_ms=int(e.get("elapsed_ms", 0)),
                    text=f"completed after {e.get('elapsed_ms','?')} ms (exit {e.get('exit_code')}, emitted {e.get('emitted')})",
                    file=p["id"] + ".end")
    mode = p["meta"].get("mode", "")
    n = sleep_secs(mode)
    if n and (now - p["ns"]) / 1e9 > n + 3:
        return dict(kind="VANISHED", text="no .end and no KILLED marker after the sleep window: SIGKILL (untrappable) or probe died", file="-")
    return dict(kind="UNKNOWN", text="no end marker yet (still running, or analysed too early)", file="-")


def fmt_rel(t0, t):
    return f"+{ms(t0, t)/1000:7.2f}s"


def section(title):
    print(f"\n## {title}\n")


def timeline(wins, ev):
    section("Timeline per scenario (t relative to scenario start)")
    for w in wins:
        print(f"### Scenario {w['label']}  (mode `{w['mode']}`)\n")
        print("| t | event | detail | evidence |\n|---|---|---|---|")
        rows = []
        for e in w["events"]:
            p = e["payload"]
            d = []
            if p.get("tool_name"): d.append("tool=" + str(p["tool_name"]))
            if p.get("notification_type"): d.append("notification_type=" + str(p["notification_type"]))
            if p.get("message"): d.append("message=" + json.dumps(p["message"])[:80])
            if e["event"] == "PermissionRequest" and "outcome" in e: d.append(e["outcome"]["text"])
            rows.append((e["ns"], e["event"], "; ".join(d), e["file"]))
        for o in w["obs_list"]:
            rows.append((o["ns"], "OBS", " ".join(f"{k}={v}" for k, v in o.items() if k not in ("ns", "label", "file", "scenario")), o["file"]))
        rows.sort()
        for ns, name, det, fl in rows:
            print(f"| {fmt_rel(w['start'], ns)} | {name} | {det} | {fl} |")
        print()


def last(wins, label):
    c = [w for w in wins if w["label"] == label]
    return c[-1] if c else None


def yn(v):
    return {"yes": True, "y": True, "no": False, "n": False}.get((v or "").lower())


def q_rows(wins, ev):
    rows = []  # (q, question, answer, evidence)
    auto = {}

    # Q1 dialog while hook pending
    c = last(wins, "C")
    if c and c["obs"].get("dialog_during_hook"):
        a = yn(c["obs"]["dialog_during_hook"])
        auto["dialog_during"] = a
        rows.append(("1", "Terminal dialog shows while hook pending (sleep:20)?", f"HUMAN: {c['obs']['dialog_during_hook']}", c["marker"]))
    else:
        rows.append(("1", "Terminal dialog shows while hook pending (sleep:20)?", "MISSING (scenario C obs dialog_during_hook)", "-"))

    # Q2 none
    b = last(wins, "B")
    if b:
        a = yn(b["obs"].get("dialog_during_hook"))
        ran = b["obs"].get("tool_ran")
        auto["none_dialog"] = a
        notes = []
        if b["perm"]:
            notes.append("probe " + b["perm"][-1]["outcome"]["text"])
        rows.append(("2", "mode none: normal dialog appears? anything in transcript?",
                     f"HUMAN: dialog={b['obs'].get('dialog_during_hook','MISSING')}, tool_ran={ran}, claude_said={b['obs'].get('claude_said','MISSING')}; AUTO: {'; '.join(notes) or 'no PermissionRequest logged'}",
                     b["marker"]))
    else:
        rows.append(("2", "mode none: normal dialog appears?", "MISSING (scenario B)", "-"))

    # Q3 allow / deny / interrupt
    for lab, text in (("E", "allow: tool runs with no dialog?"), ("F", "deny: Claude receives message?"), ("G", "deny+interrupt:true stops the turn?")):
        w = last(wins, lab)
        if not w:
            rows.append(("3" + {"E": "a", "F": "b", "G": "c"}[lab], text, f"MISSING (scenario {lab})", "-")); continue
        o = w["obs"]
        det = f"HUMAN: dialog={o.get('dialog_during_hook','MISSING')}, tool_ran={o.get('tool_ran','MISSING')}"
        if lab == "F": det += f", claude_said={o.get('claude_said','MISSING')} (look for LEDGE-S1-DENY-MARKER)"
        if lab == "G": det += f", turn_stopped={o.get('turn_stopped','MISSING')}, claude_said={o.get('claude_said','MISSING')}"
        if w["perm"]: det += "; AUTO: probe " + w["perm"][-1]["outcome"]["text"]
        rows.append(("3" + {"E": "a", "F": "b", "G": "c"}[lab], text, det, w["marker"]))

    # Q4 killed on terminal answer
    c4 = c
    if c4 and c4["perm"]:
        p = c4["perm"][-1]; o = p["outcome"]
        ans = [x for x in c4["obs_list"] if x.get("answered") == "yes"]
        n_sleep = sleep_secs(p["meta"].get("mode", ""))
        if ans:
            # obs.sh is typed AFTER the key press, so its timestamp lags the answer. Use the probe's own
            # fate (killed early vs ran the full sleep) as the evidence, never obs-minus-kill latency.
            if o["kind"] == "KILLED":
                early = n_sleep and o["elapsed_ms"] < n_sleep * 1000 - 500
                a = (f"AUTO: probe KILLED with SIG{o['sig']} at {fmt_rel(c4['start'], o['at']).strip()} "
                     f"({o['elapsed_ms']} ms after it started; sleep was {n_sleep}s; "
                     f"{'killed EARLY, i.e. by Claude when you answered' if early else 'NOT early: possibly the timeout, not your answer'})")
                auto["killed_on_answer"] = bool(early)
            elif o["kind"] == "COMPLETED":
                a = (f"AUTO: probe NOT killed; ran to completion after {o['elapsed_ms']} ms "
                     f"(you answered earlier than that; obs at {fmt_rel(c4['start'], ans[0]['ns']).strip()})")
                auto["killed_on_answer"] = False
            elif o["kind"] == "ORPHANED":
                a = (f"AUTO: {o['text']}. Claude signalled only the intermediate shell; a Ledge shim would see this as "
                     f"not-killed unless it polls getppid")
                auto["killed_on_answer"] = "orphaned"
            elif o["kind"] == "VANISHED":
                a = "AUTO: probe vanished with no marker: SIGKILL (not trappable) is the likely cause"
                auto["killed_on_answer"] = True
            else:
                a = "UNKNOWN: " + o["text"]
        else:
            a = "MISSING (no obs C answered=yes; or dialog was not visible so nothing to answer)"
        rows.append(("4", "Hook killed when user answers in terminal (which signal)?", a, o.get("file", "-")))
    else:
        rows.append(("4", "Hook killed when user answers in terminal?", "MISSING (scenario C)", "-"))

    # Q1b: scenario D (no answer; hook returns empty after 20 s)
    d = last(wins, "D")
    if d:
        o = d["obs"]
        a = yn(o.get("dialog_after_hook"))
        auto["after_hook_dialog"] = a
        det = f"HUMAN: dialog_during_hook={o.get('dialog_during_hook','MISSING')}, dialog_after_hook={o.get('dialog_after_hook','MISSING')}, tool_ran={o.get('tool_ran','MISSING')}"
        if d["perm"]: det += "; AUTO: probe " + d["perm"][-1]["outcome"]["text"]
        rows.append(("1b/2b", "sleep:20 then exit 0 empty, user never answers: dialog after hook ends?", det, d["marker"]))
    else:
        rows.append(("1b/2b", "sleep:20 then exit 0 empty, user does not answer", "MISSING (scenario D)", "-"))

    # exit1 / exit2
    for lab, text in (("H", "exit 1 (non-blocking error): falls through to dialog?"), ("I", "exit 2 without decision: falls through to dialog?")):
        w = last(wins, lab)
        if not w:
            rows.append(("2" + {"H": "c", "I": "d"}[lab], text, f"MISSING (scenario {lab})", "-")); continue
        o = w["obs"]
        det = f"HUMAN: dialog={o.get('dialog_during_hook','MISSING')}, tool_ran={o.get('tool_ran','MISSING')}, claude_said={o.get('claude_said','MISSING')}"
        auto["exit1_dialog" if lab == "H" else "exit2_dialog"] = yn(o.get("dialog_during_hook"))
        rows.append(("2" + {"H": "c", "I": "d"}[lab], text, det, w["marker"]))

    # Q5 hook timeout shorter than sleep
    j = last(wins, "J")
    if j and j["perm"]:
        p = j["perm"][-1]; o = p["outcome"]
        det = f"AUTO: probe {o['text']}"
        det += f"; HUMAN: dialog_during_hook={j['obs'].get('dialog_during_hook','MISSING')}, dialog_after_hook={j['obs'].get('dialog_after_hook','MISSING')}, tool_ran={j['obs'].get('tool_ran','MISSING')}"
        auto["timeout_dialog"] = yn(j["obs"].get("dialog_after_hook"))
        rows.append(("5", "settings timeout(10) < sleep(20): dialog afterwards? probe fate?", det, o.get("file", "-")))
    else:
        rows.append(("5", "settings timeout(10) < sleep(20): dialog afterwards?", "MISSING (scenario J)", "-"))

    # Q6 ancestor chain
    starts = [e for e in ev if e["event"] in ("SessionStart", "PermissionRequest") and e["anc"]]
    if starts:
        e = next((x for x in starts if x["event"] == "SessionStart"), starts[0])
        found = []
        for a in e["anc"]:
            argv0 = os.path.basename(a["cmd"].split(" ")[0]) if a["cmd"] else ""
            if os.path.basename(a["comm"]) == "claude": found.append(f"pid {a['pid']} via ps comm basename=claude")
            elif argv0 == "claude": found.append(f"pid {a['pid']} via argv[0] basename=claude")
        exes = "; ".join(e["exe"]) or "no exe.txt (SessionStart probe missing?)"
        exe_base = ""
        m = re.search(r"exe_path=(\S+)", exes)
        if m: exe_base = os.path.basename(m.group(1))
        warn = ""
        if exe_base and exe_base != "claude":
            warn = f" WARNING: proc_pidpath basename is `{exe_base}`, not `claude`: the shim must match argv[0]/ps comm, or the path, not the exe basename."
        chain = " > ".join(f"{a['pid']}({os.path.basename(a['comm']) or a['comm']},{a['tty']})" for a in e["anc"][:6])
        tty = next((a["tty"] for a in e["anc"] if a["tty"] not in ("??", "")), "??")
        a = (f"AUTO: claude found by ppid-walk: {'; '.join(found) or 'NO'}; chain {chain}; first real tty `{tty}`; "
             f"TERM_PROGRAM=`{e['meta'].get('env.TERM_PROGRAM','?')}`; TERM_SESSION_ID=`{e['meta'].get('env.TERM_SESSION_ID','?')}`; exe: {exes}.{warn}")
        rows.append(("6", "claude found by walking ppid? tty? TERM_PROGRAM?", a, e["file"].replace(".json", ".ancestors.txt")))
    else:
        rows.append(("6", "claude found by walking ppid?", "MISSING (no SessionStart/PermissionRequest events)", "-"))

    # Q7 order, Q8 notification
    inv, nots = [], []
    for w in wins:
        if not w["perm"]: continue
        first = {}
        for e in w["events"]:
            first.setdefault(e["event"], e["ns"])
        seq = [x for x in EXPECTED_ORDER if x in first]
        got = sorted(seq, key=lambda x: first[x])
        if got != seq:
            inv.append(f"{w['label']}: observed {' < '.join(got)} (expected {' < '.join(seq)})")
        else:
            inv.append(f"{w['label']}: in order ({' < '.join(f'{x}@{fmt_rel(w['start'], first[x]).strip()}' for x in seq)})")
        for e in w["events"]:
            if e["event"] == "Notification":
                pr = w["perm"][0]["ns"]
                nots.append(f"{w['label']}: type=`{e['payload'].get('notification_type')}` at {ms(pr, e['ns'])/1000:+.1f}s vs PermissionRequest; payload keys {sorted(k for k in e['payload'] if k not in ('session_id','transcript_path','cwd'))}; message={json.dumps(e['payload'].get('message'))[:100]}")
    rows.append(("7", "Event order with async hooks (inversions?)", "AUTO: " + (" | ".join(inv) or "MISSING"), "timeline above"))
    rows.append(("8", "Notification payload / type at ~6 s", "AUTO: " + (" | ".join(nots) or "no Notification events logged"), "*-Notification.json"))
    return rows, auto


def decision(auto):
    section("Decision rule (SUGGESTION: verify against the table, then write the final choice into the doc)")
    during = auto.get("dialog_during"); killed = auto.get("killed_on_answer")
    after = auto.get("after_hook_dialog"); none_dlg = auto.get("none_dialog")
    e1 = auto.get("exit1_dialog")
    if during is None:
        print("INCOMPLETE: need scenario C observation (dialog_during_hook)."); return
    if during and killed is True:
        print("Rule 1: dialog shows during hook AND hook killed on terminal answer -> keep long-poll design; `resolvedElsewhere` = connection closed.")
    elif during and killed == "orphaned":
        print("Rule 1 (CONDITIONAL): dialog shows during hook; the probe was ORPHANED (parent shell killed, probe not signalled). "
              "Long-poll design holds only if the shim detects parent death (poll getppid()==1 or write failure) as resolvedElsewhere. Escalate to orchestrator.")
    elif during and killed is False:
        print("NO RULE MATCHES EXACTLY: dialog shows during hook but the hook is NOT killed when answered in the terminal. "
              "Long-poll still works for Ledge-side decisions, but `resolvedElsewhere` cannot be inferred from connection close "
              "(use PostToolUse/Notification or poll the tool result instead). Escalate to orchestrator.")
    elif during is False:
        fall = (after is True) or (none_dlg is True)
        if fall:
            print("Rule 2: dialog does NOT show during hook AND none/timeout falls through -> keep design; default approvalTimeoutSec 50.")
            if after is not True: print("  (note: scenario D after-hook dialog not confirmed yet; Rule 2 rests on B only)")
        elif e1 is True:
            print("Rule 3: `none` does NOT fall through cleanly but exit 1 does -> use exit 1 in the shim; update index 3.5 shim rules.")
        else:
            print("Rule 4: no fall-through found -> D2 becomes timeout-DENY with a prominent first-run warning; lower default timeout to 25 s.")
    else:
        print("INCOMPLETE")
    print(f"\nInputs: {json.dumps({k: v for k, v in auto.items()})}")


def scrub(obj):
    if isinstance(obj, str):
        return HOME_DASH_RE.sub("-Users-me-", HOME_RE.sub("/Users/me", obj))
    if isinstance(obj, list):
        return [scrub(x) for x in obj]
    if isinstance(obj, dict):
        out = {}
        for k, v in obj.items():
            if k == "prompt": out[k] = "<prompt>"
            elif k == "last_assistant_message": out[k] = "<assistant>"
            else: out[k] = scrub(v)
        return out
    return obj


def write_fixtures(ev, dest):
    os.makedirs(dest, exist_ok=True)
    seen = set(); n = 0
    for e in ev:
        p = e["payload"]
        key = (e["event"], p.get("notification_type"), p.get("tool_name") if e["event"] in ("PermissionRequest", "PreToolUse") else None)
        if key in seen or p.get("_parse_error"): continue
        seen.add(key)
        name = e["event"] + "".join("." + str(x) for x in key[1:] if x) + ".json"
        with open(os.path.join(dest, name), "w") as f:
            json.dump(scrub(p), f, indent=2, sort_keys=True); f.write("\n")
        n += 1
    print(f"\nwrote {n} scrubbed fixtures to {dest}")


def report(out, fixtures=None):
    ev, kills, scen, obs = load(out)
    print(f"# S1 analysis of `{out}`\n")
    print(f"{len(ev)} hook events, {len(kills)} KILLED markers, {len(scen)} scenarios, {len(obs)} observations.")
    if not any(e["event"] == "SessionStart" for e in ev):
        print("\n**STEP 0 FAILED: no SessionStart event logged. Project-scoped sandbox settings were not loaded. See RUNBOOK step 0 fallback.**")
    wins = build_windows(ev, kills, scen, obs)
    pre = [e for e in ev if not any(w["start"] <= e["ns"] < w["end"] for w in wins)]
    if pre:
        print(f"\n{len(pre)} events outside any scenario window (e.g. step 0): {', '.join(sorted({e['event'] for e in pre}))}")
    timeline(wins, ev)
    rows, auto = q_rows(wins, ev)
    section("Answer table (paste into docs/spikes/S1-permission-request.md)")
    print("| Q | Question | Answer | Evidence (file in spikes/S1/out/) |\n|---|---|---|---|")
    for q, qu, a, evd in rows:
        print(f"| {q} | {qu} | {a.replace('|','/')} | {evd} |")
    decision(auto)
    if fixtures:
        write_fixtures(ev, fixtures)
    return rows, auto


def selftest():
    d = tempfile.mkdtemp(prefix="s1-selftest-")
    out = os.path.join(d, "out"); os.makedirs(out)
    home = os.path.expanduser("~")
    base = time.time_ns() - 400 * 10**9
    t = [base]

    def tick(sec):
        t[0] += int(sec * 1e9); return t[0]

    def w(name, content):
        with open(os.path.join(out, name), "w") as f: f.write(content)

    def event(ns, ev, payload, mode="none", end_after=None, killed=None):
        ident = f"{ns}-{ev}"
        payload = dict(payload, hook_event_name=ev, session_id="s", cwd=home + "/x", transcript_path=home + "/.claude/p/s.jsonl")
        w(ident + ".json", json.dumps(payload))
        w(ident + ".ancestors.txt", f"100|90|??|/bin/bash|/bin/bash probe.sh {ev}\n90|80|ttys009|/bin/sh|/bin/sh -c probe\n80|70|ttys009|claude|claude\n70|60|ttys009|-zsh|-zsh\n")
        w(ident + ".meta.txt", f"start_ns={ns}\nevent={ev}\nmode={mode}\nenv.TERM_PROGRAM=Apple_Terminal\nenv.TERM_SESSION_ID=abc\n")
        if ev == "SessionStart":
            w(ident + ".exe.txt", f"claude_candidate_pid=80 exe_path={home}/.local/share/claude/versions/2.1.332\n")
        if end_after is not None:
            w(ident + ".end", f"id={ident}\nend_ns={ns+int(end_after*1e9)}\nelapsed_ms={int(end_after*1000)}\nexit_code=0\nemitted=nothing(exit0)\n")
        if killed is not None:
            k = ns + int(killed * 1e9)
            w(f"{k}-KILLED-TERM", f"id={ident}\nevent={ev}\nmode={mode}\nsignal=TERM\nkilled_ns={k}\nstart_ns={ns}\nelapsed_ms={int(killed*1000)}\n")

    event(tick(0), "SessionStart", {"source": "startup"})

    def scenario(label, mode):
        ns = tick(3); w(f"{ns}-SCENARIO-{label}", f"scenario={label}\nmode={mode}\nns={ns}\n"); return ns

    def obs(label, **kw):
        ns = tick(1)
        w(f"{ns}-OBS-{label}", f"scenario={label}\nns={ns}\ntool_ran={kw.pop('tool_ran','yes')}\n" + "".join(f"{k}={v}\n" for k, v in kw.items()))

    # C: dialog during hook, killed 0.2 s after answer
    scenario("C", "sleep:20")
    event(tick(1), "UserPromptSubmit", {"prompt": "Use Bash to run: date"})
    event(tick(0.2), "PreToolUse", {"tool_name": "Bash"})
    pr = tick(0.1); event(pr, "PermissionRequest", {"tool_name": "Bash", "tool_input": {"command": "date"}}, mode="sleep:20", killed=7.2)
    event(tick(6), "Notification", {"notification_type": "permission_prompt", "message": "Claude needs your permission"})
    t[0] = pr + int(7 * 1e9); obs("C", answered="yes", dialog_during_hook="yes")
    event(tick(3), "Stop", {"last_assistant_message": "done"})
    # B none
    scenario("B", "none")
    event(tick(1), "PermissionRequest", {"tool_name": "Bash"}, mode="none", end_after=0.05)
    obs("B", dialog_during_hook="yes", claude_said="ran")
    scenario("D", "sleep:20")
    event(tick(1), "PermissionRequest", {"tool_name": "Bash"}, mode="sleep:20", end_after=20.0)
    obs("D", dialog_during_hook="yes", dialog_after_hook="yes")
    scenario("J", "sleep:20")
    event(tick(1), "PermissionRequest", {"tool_name": "Bash"}, mode="sleep:20", killed=10.0)
    obs("J", dialog_after_hook="yes", dialog_during_hook="no")
    scenario("K", "sleep:20")
    kn = tick(1)
    event(kn, "PermissionRequest", {"tool_name": "Bash"}, mode="sleep:20", end_after=20.0)
    with open(os.path.join(out, f"{kn}-PermissionRequest.end"), "a") as f: f.write("ppid_at_end=1\n")
    with open(os.path.join(out, f"{kn}-PermissionRequest.meta.txt"), "a") as f: f.write("probe_ppid=90\n")
    obs("K", answered="yes", dialog_during_hook="yes")
    print("selftest dataset in", out)
    rows, auto = report(out, fixtures=os.path.join(d, "fixtures"))
    assert auto.get("dialog_during") is True and auto.get("killed_on_answer") is True, auto
    wk = [w for w in build_windows(*load(out)) if w["label"] == "K"][0]
    assert wk["perm"][0]["outcome"]["kind"] == "ORPHANED", wk["perm"][0]["outcome"]
    fx = os.listdir(os.path.join(d, "fixtures"))
    assert "PermissionRequest.Bash.json" in fx and "Notification.permission_prompt.json" in fx, fx
    txt = open(os.path.join(d, "fixtures", "UserPromptSubmit.json")).read()
    assert home not in txt and "<prompt>" in txt, txt
    print("\nSELFTEST OK")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(HERE, "out"))
    ap.add_argument("--fixtures")
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args()
    if a.selftest:
        selftest(); return
    if not os.path.isdir(a.out):
        print(f"no such dir: {a.out}"); sys.exit(1)
    report(a.out, a.fixtures)


if __name__ == "__main__":
    main()
