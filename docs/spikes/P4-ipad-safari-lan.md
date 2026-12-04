# P4: iPad Safari over the LAN

Status: **PARTIAL.** An iPad session on 2026-12-01 produced `spikes/p4/out/{client.jsonl,server.log,preflight.json}`. The table below is `node spikes/p4/analyze.mjs` on those files. What is safe to build on, and which rows are still empty: `docs/spikes/P1-P4-run-analysis.md`.
Runbook: `spikes/p4/RUNBOOK.md`. Server: `spikes/p4/server.mjs`. Analyzer: `spikes/p4/analyze.mjs`.
Raw evidence (gitignored): `spikes/p4/out/{client.jsonl,server.log,preflight.json,manual.json}`.

**Question:** which assumptions in index §3.8/§3.7 hold on a real iPad: `.local` resolution, SSE survival
across lock/background, cookie persistence in Safari vs Home-Screen standalone, Wake Lock on HTTP vs
HTTPS, Pencil pressure, macOS firewall prompt, latency?

## Environment

Preflight was recorded before the human run. The run itself bound `192.168.1.204:47890` and was stopped (`server-stop` in `server.log`).

| Item | Value |
|---|---|
| Mac | macOS 27.0.1, Node v26.5.0 |
| `mkcert` / `tailscale` | absent / absent (HTTPS testing not possible; P4-8 `untested`) |
| macOS firewall | enabled (State = 1); block-all off; stealth off; Homebrew `node` already "Allow incoming connections" |
| Signing identity | `Ledge Dev Local` present |
| Private LAN address(es) detected | `en0` only (RFC1918 IPv4); global IPv6 and link-local rejected by the same table as L1 `isPrivate` |
| iPad model / iPadOS | not in the log. Client `192.168.1.208`, UA is desktop Safari 27.2 (`Macintosh`), `maxTouchPoints` 5, safe-area bottom 20px, Pencil `pointerType: pen`. |
| Wi-Fi band / router | 5 GHz (page form). Router not recorded. |

Self-test (agent, loopback only, before this run): all endpoints, bind refusals (`0.0.0.0`, `::`, public, global IPv6,
`fe80::`), SSE ping and close logging, the real page driven in a desktop browser on `127.0.0.1`,
and `node spikes/p4/fixtures/selftest.mjs` (every branch of rules (a)-(f)).
The LAN server in `out/` is the later human run, not that self-test.

## Answer table

From `node spikes/p4/analyze.mjs --out spikes/p4/out` on the 2026-12-01 logs. P4-1's `.local` half is the page checkbox only; `server.log` never saw a `.local` Host.

| Probe | Observation | Evidence path | Rule hit |
|---|---|---|---|
| P4-1 `.local` vs raw IP | **pass** (raw IP logged; `.local` user-attested only) | `spikes/p4/out/server.log:2`; `manual.localName=loaded` | (a) .local first, IP second |
| P4-2 SSE after lock | untested (armed, page never hidden) | - | (b) undecided |
| P4-3 SSE after backgrounding | untested (armed, page never hidden) | - | (b) undecided |
| P4-4 Cookie set in Safari present in standalone | untested (no standalone launch) | - | (c) undecided |
| P4-5 Cookie set in standalone persists across force-quit | untested | - | (c) undecided |
| P4-6 `localStorage` persistence in standalone | untested (write succeeded in Safari only) | `client.jsonl:13` | - |
| P4-7 Wake Lock on HTTP | **fail** API missing (`wakeLockApi: false`, result `absent`) | `spikes/p4/out/client.jsonl:4,6,33` | (d) video fallback + recommend TLS |
| P4-8 Wake Lock on HTTPS | untested (mkcert and tailscale absent) | `spikes/p4/out/preflight.json` | - |
| P4-9 Video fallback keeps screen awake | untested (playing, then AbortError at 8 s; 120 s test not finished) | `client.jsonl:34,37` | (d) technique undecided |
| P4-10 Pencil `pressure` > 0 and varies, `tiltX` | **pass** 213 pen samples, pressure 0–0.801 (73 values), tiltX 15..20, tiltY −4..10. Finger stroke was `touch`. | `spikes/p4/out/client.jsonl:17,19,20` | (e) pressure ok |
| P4-11 Safe-area insets and `visualViewport` (landscape standalone) | untested. Safari landscape: vv 1373×822, safe-area bottom 20px | `client.jsonl:44` | - |
| P4-12 Firewall prompt unsigned vs signed | untested (firewall on, fwprobe not reported) | - | - |
| P4-13 Latency p50/p95 | **info** p50 10 ms, p95 17 ms, max 97 ms, 5 GHz | `spikes/p4/out/client.jsonl:9` | (f) none |
| P4-14 Local Network prompt | **info** not shown | manual | - |

## Decisions

No `CHANGE-P4.md`. Rule (d) is the video fallback the plan already allows; it does not change a contract field. The analyzer's "contract lines move" line is that flag, not a schema edit.

- **(a)** Keep `.local` first, IP second (`pairingHost = .hostnameThenIP`). Raw IP works. `.local` is the user's checkbox, not a logged Host.
- **(b)** Undecided. Keep `onResume` (snapshot, then SSE). Do not mark the order mandatory.
- **(c)** Undecided. Safari kept the cookie. Leave `acceptBearerDeviceToken = false` until a standalone launch exists.
- **(d)** Wake Lock is absent on HTTP. L3 ships a video fallback and L2 recommends TLS. Technique is undecided (P4-9 did not finish).
- **(e)** Pencil pressure varies, tilt is present. No change to `pressureToWidth` for the iPad client.
- **(f)** p95 17 ms. No I6 note.

## Notes for the reader

- Rows marked `untested` need a reason (done by the analyzer). HTTPS rows stay `untested` until mkcert or tailscale is available; the server supports `--cert/--key`.
- "Wake Lock absent" means the API is missing or `request()` rejects.
