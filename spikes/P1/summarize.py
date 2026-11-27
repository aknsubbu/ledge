#!/usr/bin/env python3
"""Summarise a LedgeP1 JSONL log into the facts the P1 answer table needs.
Usage: python3 -I summarize.py out/p1-....jsonl"""
import json
import sys
from collections import Counter


def main(path):
    rows = []
    bad = 0
    with open(path) as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                rows.append(json.loads(line))
            except json.JSONDecodeError:
                bad += 1
    kinds = Counter(r["kind"] for r in rows)
    print(f"file: {path}")
    print(f"lines: {len(rows)} (unparseable: {bad})")
    print("kinds:", dict(kinds))
    last = rows[-1]["kind"] if rows else None
    print(f"last kind: {last}  -> {'clean exit (quit line present)' if 'quit' in kinds else 'NO quit line (still running, or crashed: check ./run.sh status)'}")

    launch = next((r for r in rows if r["kind"] == "launch"), {})
    print(f"\nmacOS: {launch.get('macOS')}  separate Spaces: {launch.get('screensHaveSeparateSpaces')}")

    scr = next((r for r in rows if r["kind"] == "screens"), None)
    print("\n== screens at launch ==")
    for s in (scr or {}).get("screens", []):
        fr = s["frame"]
        print(f"[{s['index']}] {s['name']!r} frame {fr['w']:.0f}x{fr['h']:.0f}@{fr['x']:.0f},{fr['y']:.0f} "
              f"scale {s['backingScaleFactor']} px {s['cgPixels']['w']:.0f}x{s['cgPixels']['h']:.0f} "
              f"primary={s['isPrimary']} builtin={s['isBuiltin']} 2518x1836={s['is2518x1836']}")

    print("\n== JS: environment (last 'env' per tag) ==")
    seen = {}
    for r in rows:
        if r["kind"] == "js-env":
            seen[r.get("tag")] = r
    for tag, r in seen.items():
        print(f"{tag}: dpr={r.get('devicePixelRatio')} inner={r.get('innerWidth')}x{r.get('innerHeight')} "
              f"screen={r.get('screenWidth')}x{r.get('screenHeight')} maxTouchPoints={r.get('maxTouchPoints')} "
              f"TouchEvent={r.get('hasTouchEvent')} pointerFine={r.get('pointerFine')} pointerCoarse={r.get('pointerCoarse')}")

    print("\n== JS: pointer events ==")
    ptr = [r for r in rows if r["kind"] == "js-pointer"]
    by = Counter((r.get("pointerType"), r.get("isTrusted")) for r in ptr)
    print("logged pointer events by (pointerType, isTrusted):", dict(by))
    for t in sorted({r.get("pointerType") for r in ptr if r.get("pointerType")}):
        down = [r for r in ptr if r.get("pointerType") == t and (r.get("buttons") or 0) > 0 and r.get("isTrusted")]
        p = sorted({r["pressure"] for r in down if r.get("pressure") is not None})
        tilt = max([max(abs(r.get("tiltX") or 0), abs(r.get("tiltY") or 0)) for r in down] or [0])
        print(f"  {t}: trusted events with button down={len(down)} distinct pressures={len(p)} "
              f"range={p[:1]}..{p[-1:]} maxTilt={tilt}")
    sums = [r for r in rows if r["kind"] == "js-summary"]
    if sums:
        print("last JS summary verdict:", json.dumps(sums[-1].get("verdict")))
        print("click pointerType:", sums[-1].get("clickPointerType"), "lastDownType:", sums[-1].get("clickLastDownType"))
        print("touch events:", sums[-1].get("touchEvents"), "touchTypes:", sums[-1].get("touchTypes"),
              "webkitForceMax:", sums[-1].get("webkitForceMax"))
    clicks = [r for r in rows if r["kind"] == "js-click"]
    print("clicks:", Counter((r.get("lastPointerdownType"), r.get("isTrusted")) for r in clicks))

    print("\n== native (AppKit) events ==")
    nat = [r for r in rows if r["kind"] == "native-event"]
    print(dict(Counter((r.get("typeName"), r.get("subtype")) for r in nat)))
    pr = sorted({r["pressure"] for r in nat if r.get("pressure") is not None and r.get("typeName") == "leftMouseDragged"})
    print(f"leftMouseDragged distinct pressures: {len(pr)} {pr[:8]}")
    print("tablet events (tabletPoint/tabletProximity/subtype 1,2):",
          sum(1 for r in nat if r.get("typeName", "").startswith("tablet") or r.get("subtype") in (1, 2)))

    print("\n== display / window events ==")
    for r in rows:
        k = r["kind"]
        if k in ("NSApplicationDidChangeScreenParameters", "screen-params-changed", "screen-removed", "screen-added",
                 "cg-display-reconfig", "place-request", "placed", "fullscreen-result", "reattach",
                 "screen-target-miss", "workspace-event", "uncaught-exception", "webcontent-process-terminated", "signal"):
            extra = {}
            if k == "cg-display-reconfig":
                extra = {"id": r.get("displayID"), "flags": r.get("flags")}
            elif k == "screen-params-changed":
                extra = {"count": r.get("count"), "removed": r.get("removedIDs"), "added": r.get("addedIDs")}
            elif k in ("screen-removed", "screen-added"):
                s = r.get("lastKnown") or r.get("screen") or {}
                extra = {"name": s.get("name"), "id": r.get("displayID") or s.get("displayID")}
            elif k in ("placed", "fullscreen-result", "place-request"):
                w = r.get("window") or r.get("before") or {}
                extra = {"fs": w.get("isFullScreen"), "screen": (w.get("screen") or {}).get("name"), "reason": r.get("reason")}
            print(f"{r['up']:8.2f}s {k} {json.dumps(extra)}")
    print("\n== window-state after each screen change ==")
    for r in rows:
        if r["kind"] == "window-state" and "seq" in r:
            w = r["window"]
            print(f"seq {r['seq']} +{r['afterSeconds']}s: fs={w.get('isFullScreen')} visible={w.get('isVisible')} "
                  f"screen={(w.get('screen') or {}).get('name')} frame={w.get('frame')} screens={w.get('screenCount')} "
                  f"occluded={w.get('occluded')}")
    ev = [r for r in rows if r["kind"] == "window-event"]
    print("\nwindow events:", dict(Counter(r["event"] for r in ev)))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
