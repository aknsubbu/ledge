# P4: iPad Safari over the LAN

Status: **PENDING HUMAN RUN.** Probe prepared (Phase A); the iPad session (Phase B) has not happened.
Runbook: `spikes/p4/RUNBOOK.md`. Server: `spikes/p4/server.mjs`. Analyzer: `spikes/p4/analyze.mjs`.
Raw evidence (gitignored): `spikes/p4/out/{client.jsonl,server.log,preflight.json,manual.json}`.

**Question:** which assumptions in index §3.8/§3.7 hold on a real iPad: `.local` resolution, SSE survival
across lock/background, cookie persistence in Safari vs Home-Screen standalone, Wake Lock on HTTP vs
HTTPS, Pencil pressure, macOS firewall prompt, latency?

## Environment (preflight, recorded by the agent; nothing was bound to the LAN)

| Item | Value |
|---|---|
| Mac | macOS 27.0.1, Node v26.5.0 |
| `mkcert` / `tailscale` | absent / absent (HTTPS testing not possible; P4-8 `untested`) |
| macOS firewall | enabled (State = 1); block-all off; stealth off; Homebrew `node` already "Allow incoming connections" |
| Signing identity | `Ledge Dev Local` present |
| Private LAN address(es) detected | `en0` only (RFC1918 IPv4); global IPv6 and link-local rejected by the same table as L1 `isPrivate` |
| iPad model / iPadOS | _pending_ |
| Wi-Fi band / router | _pending_ |

Self-test (agent, loopback only): all endpoints, bind refusals (`0.0.0.0`, `::`, public, global IPv6,
`fe80::`), SSE ping and close logging, the real page driven in a desktop browser on `127.0.0.1`
(events reached `client.jsonl`), and `node spikes/p4/fixtures/selftest.mjs` (every branch of rules (a)-(f)).
No LAN-bound server was started by the agent.

## Answer table

Paste the output of `node spikes/p4/analyze.mjs` here (replace the placeholder rows).

| Probe | Observation | Evidence path | Rule hit |
|---|---|---|---|
| P4-1 `.local` vs raw IP | _pending_ | | (a) |
| P4-2 SSE after lock | _pending_ | | (b) |
| P4-3 SSE after backgrounding | _pending_ | | (b) |
| P4-4 Cookie set in Safari present in standalone | _pending_ | | (c) |
| P4-5 Cookie set in standalone persists across force-quit | _pending_ | | (c) |
| P4-6 `localStorage` persistence in standalone | _pending_ | | (c) |
| P4-7 Wake Lock on HTTP | _pending_ | | (d) |
| P4-8 Wake Lock on HTTPS | untested (mkcert and tailscale absent) | `spikes/p4/out/preflight.json` | - |
| P4-9 Video fallback keeps screen awake | _pending_ | | (d) |
| P4-10 Pencil `pressure` > 0 and varies, `tiltX` | _pending_ | | (e) |
| P4-11 Safe-area insets and `visualViewport` (landscape standalone) | _pending_ | | - |
| P4-12 Firewall prompt unsigned vs signed | _pending_ | | - |
| P4-13 Latency p50/p95 | _pending_ | | (f) |
| P4-14 Local Network prompt | _pending_ | | - |

## Decisions

One line per rule; copy the analyzer's "Decisions" list and write a `docs/spikes/CHANGE-P4.md` if a
contract line moves.

- **(a)** _pending_: `.local` fails (P4-1) → pairing URL and QR use the raw IP (`LANPolicy.pairingHost = .ip`), Settings card shows both URLs, IP first. Works → `.local` first, IP second.
- **(b)** _pending_: SSE does not survive lock or backgrounding (P4-2/3) → L3 `onResume` reconnect mandatory, order: snapshot refetch, then SSE reopen. Survives → same code path, banner delay 3 s unchanged.
- **(c)** _pending_: cookie lost in standalone (P4-4 and/or P4-5) → bearer fallback (`LANPolicy.acceptBearerDeviceToken = true`, `PWA_BEARER_FALLBACK = true`); only P4-4 failing → keep cookie, "Add to Home Screen first, then pair inside the installed app".
- **(d)** _pending_: Wake Lock absent over HTTP (P4-7) → L3 ships the video fallback (technique per P4-9), L2 recommends TLS. Present → no recommendation.
- **(e)** _pending_: Pencil `pressure` absent or constant (P4-10) → note to U7 owner, "Pencil width fixed" in `ipad-checklist.md`.
- **(f)** _pending_: p95 latency > 100 ms (P4-13) → informational note for I6.

## Notes for the reader

- Rows marked `untested` need a reason (done by the analyzer). HTTPS rows stay `untested` until mkcert or tailscale is available; the server supports `--cert/--key`.
- "Wake Lock absent" means the API is missing or `request()` rejects.
