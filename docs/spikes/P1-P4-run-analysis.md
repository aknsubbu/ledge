# P1 / P4 run analysis

Date: 2026-12-02. Host: macOS 27.0.1 (build 26A434), Apple M2 Max, separate Spaces on.
Raw logs are gitignored under `spikes/**/out/`. This file is the record, because those logs are not in git.

The runs are real and usable. They are not complete. P1 run B answers the display, pointer, and clean-removal questions. P1 runs A and C do not. P4 answers pencil, HTTP Wake Lock, Safari cookie, foreground SSE, and latency. P4 does not answer lock/background SSE, the installed PWA, or the keep-awake technique.

`docs/spikes/P1-sidecar-pointer.md` and `docs/spikes/P4-ipad-safari-lan.md` were written before these logs existed and still say the human run is pending. Read this file instead of those TBD tables.

## What to do with it

| Area | Working, keep it | Fix or decide before building | Still needs a rerun |
|---|---|---|---|
| I5 display target | Sidecar is an `NSScreen`. Exact name `Sidecar Display (AirPlay)`. | Match that name. The point frame is 1259×918, not 2518×1836. Place the window when the screen appears, not only at launch. | Fullscreen-while-disconnect, abrupt drop, reconnect, `--reattach`. |
| U7 canvas on the Mac window | `pressureToWidth` already draws 2.5 px for `mouse`. Clicks arrive. | Sidecar never delivers `pen`, pressure, tilt, or touch to JS. No pressure UI on the Mac window. | A finger tap with the Pencil out of range was not isolated. |
| U7 canvas in iPad Safari | Pencil is `pointerType: pen`. Pressure 0–0.80, 73 distinct values. Tilt moves. Finger is `touch`. | Nothing in the width formula. | — |
| L1 pairing host | Raw IP `192.168.1.204:47890` loaded from `192.168.1.208`. User says `.local` loaded. | Treat `.local` as attested, not logged. Default `pairingHost = .hostnameThenIP` can stay. | One request whose `Host` is `*.local` in `server.log`. |
| L3 SSE | A foreground stream delivered 32 events over ~32 s. Cookie was sent. | Keep `onResume`. Do not make the order mandatory from this log, and do not delete it. | 60 s lock and 60 s background with the stream open. |
| L3 credential | Safari held the cookie (`cookie=0` then `cookie=1`). | Leave `acceptBearerDeviceToken = false` until the PWA rows exist. | Add to Home Screen, force-quit, relaunch. |
| L3 Wake Lock | API is missing on HTTP (`wakeLockApi: false`). | Ship a video fallback and have L2 recommend TLS. | Which technique keeps the screen on. HTTPS (no mkcert, no tailscale). |
| L2 / I6 | p50 10 ms, p95 17 ms on 5 GHz. No Local Network prompt (user). | Do not detect the iPad from the user agent. It reports Macintosh. | Firewall prompt, landscape standalone insets. |

## P1 — Sidecar window and pointer

### Logs

| Run | File | What it actually is |
|---|---|---|
| A | `spikes/P1/out/p1-20261201-233850-A-list.jsonl` (9 lines) | Sidecar was not connected. Screens are HP Z27n G2 (2560×1440, primary) and G276HL (1080×1920). Clean quit. |
| B | `spikes/P1/out/p1-20261201-233910-B-sidecar.jsonl` (1476 lines, 04:39:10Z–04:44:21Z) | The real run. Sidecar joined at 17.2 s, left at 258.8 s. Clean `quit` from `./run.sh cmd quit`. App did not crash. |
| C | `spikes/P1/out/p1-20261201-234435-C-reattach.jsonl` (25 lines) | Started with `--screen sidecar --fullscreen --reattach` after Sidecar was already gone. `screen-target-miss` at 0.93 s. Quit at 40 s. No reconnect, no `reattach`, no `fullscreen-result`. |

`system_profiler` snapshots beside the logs (`*.env.txt`) were taken at process start, so runs A, B, and C all list only the two monitors. The Sidecar record is in the JSONL `screens` events, not in those files.

### Display (answered)

Sidecar shows up as its own `NSScreen` once connected. From the first `screens` event that contains it (`B` line 431, t=48.5 s):

| Field | Value |
|---|---|
| `localizedName` | `Sidecar Display (AirPlay)` |
| `displayID` | 33 |
| frame (points) | 1259 × 918 at x=−1259, y=522 |
| `backingScaleFactor` | 2 |
| `framePixels` (frame × scale) | 2518 × 1836 |
| `CGDisplayPixelsWide/High` | 1259 × 918 (this is the point size; do not use it) |
| `is2518x1836` | true, via frame × scale |
| `visibleFrame` | 1259 × 888 (30 pt shorter than the frame) |
| flags | not primary, not builtin, not mirrored, max 60 Hz |
| vendor / model | 1633775724 / 1766875492 |

`screensHaveSeparateSpaces` is true.

Fullscreen on that display did happen, briefly. `WillEnterFullScreen` at 212.37 s, `DidEnterFullScreen` at 213.19 s. The window frame became the full 1259×918, and the WKWebView reported `devicePixelRatio=2`, `innerWidth=1259`, `innerHeight=918`, `screen=1259×918`. A second `fullscreen` command at 214.43 s exited it (`DidExitFullScreen` at 215.03 s). So the fullscreen measurement is real, and it was not held.

`CGDisplayPixelsWide` reporting 1259 instead of 2518 is the trap in the probe. `DisplayChooser` and I5 must not compare the point frame, or CoreGraphics' pixel counters, to 2518×1836. The existing fixture in `Tests/LedgeCoreTests/HelperTests.swift` uses the name `Sidecar` and a frame of 2518×1836 points. That is a synthetic largest-screen fixture. It does not describe this iPad. `DisplayChooser.pick` matches the name with `==`, so the settings string has to be the full literal `Sidecar Display (AirPlay)`. There is no size fallback in `pick` today. If I5 adds the planned 2518×1836 fallback, it has to compare frame × `backingScaleFactor`.

Launch placement failed for a second, independent reason. Run B was started with `--screen sidecar --fullscreen` before Sidecar existed (`screen-target-miss` at 0.91 s) and without `--reattach`. Nothing in the log is a `place-request`. The window was still the default 1000×733 on the HP at t=18 s, then on the iPad at t=20 s, then dragged and resized again (1295×865 at t=116 s). That move was manual. I5 has to place the window when the target screen appears, not only at launch.

### Pointer (answered)

Every trusted JS pointer event in run B is `pointerType: mouse` (436 events). With the button down, pressure is the constant `0.5` (one distinct value) and tilt is `0`. `pen` was never seen. `touch*` count is 0. `maxTouchPoints` is 0. `TouchEvent` is false. The WKWebView on Sidecar is a mouse surface.

AppKit sees the Pencil. While the window was on the Sidecar display:

- `tabletProximity` × 93, `tabletPoint` × 118, `pointingDevice: 1`
- `leftMouseDragged` subtype 1: 117 events, 58 distinct pressures, 0.067 to 0.796
- native tilt on `tabletPoint`: x 0.022..0.400, y −0.289..−0.022
- subtype 0 drags (plain mouse): pressure constant 1

This is the third U7 row in the P1 decision table: pressure varies in AppKit and is constant in JS. Mac-window strokes stay 2.5 px. `ui/src/screens/canvas/geometry.ts` already returns 2.5 for anything that is not `pen` with pressure > 0, and the tests cover `mouse` at 0.5. No Mac-window pressure slider. A native `NSEvent` to JS bridge is a later improvement, not v1.

iPad Safari is the opposite, and that is where pressure width belongs. See P4-10 below.

Clicks: 62 trusted `click` events, all `pointerType: mouse`, from t=30.3 s to t=233.6 s. The first click is after the first `tabletProximity` (t=29.45 s). There is no click in the log from before the Pencil came into range, so a finger tap was not isolated from the Pencil. Both would be `mouse` here anyway. The firm result is: clicks fire, touch events do not, so the UI keeps Pointer Events and does not listen for `touch*`. A `pointerup` fallback is not justified by this log.

### Disconnect (partially answered)

Sidecar was removed at 258.77–258.86 s (`cg-display-reconfig` begin, then `remove` + `disabled`, `screen-removed` for display 33). The window was windowed on the iPad at that moment, not fullscreen. Fullscreen had ended 44 s earlier.

Within 0.25 s the window was on the HP Z27n G2, frame back to 1000×733 at (689, 390), visible, not fullscreen, not miniaturized, on the active Space. Same frame at +1 s, +3 s, +8 s, and at the manual `state` command at t=291.9 s. The app was still running and quit only when asked, at t=310 s.

`NSApplicationDidChangeScreenParameters` fired on connect (17.21 s, added display 33) and on disconnect (258.85 s, 258.86 s, 259.09 s, removed 33). It also fired for arrangement changes that were not add/remove (22 s, 116 s, 213 s, 214 s). `NSWindow.didChangeScreenNotification` also fired. I5 can observe `didChangeScreenParametersNotification` alone for connect and disconnect.

What this does **not** answer:

- Disconnect while the window is fullscreen. The runbook required that. The user toggled fullscreen off before disconnecting.
- Abrupt cable or Wi-Fi drop. Only one removal, and it looks like a clean display removal (flags `remove`, `disabled`).
- Reconnect. Sidecar never came back. macOS was not given a chance to restore the window, and `--reattach` never ran.
- Whether an orphan fullscreen Space is left behind. The window was not fullscreen, and the logs cannot show a leftover black Space.

I5 should treat "already off the vanished display, windowed, on the main screen" as the path that happened: do not fight it, clamp the frame. The "still fullscreen on a vanished display → `exitFullScreen`, wait, then `setFrame`" path is untested. Do not pick a timeout for it from this log. Do not implement reattach timing, and do not skip reattach on the theory that macOS restores the window. That was not observed.

## P4 — iPad Safari over the LAN

### Logs

`spikes/p4/out/preflight.json`, `server.log` (26 lines), `client.jsonl` (69 lines). No `manual.json`. The server bound only `192.168.1.204:47890` (`en0`), TLS off, and logged `server-stop`. Firewall was already enabled (`State = 1`). `mkcert` and `tailscale` are absent.

The client is a second machine at `192.168.1.208`. It is the iPad in desktop-class Safari, not the Mac:

- user agent: `Macintosh; Intel Mac OS X 10_15_7` … `Version/27.2 Safari`. iPadOS Safari in desktop mode sends this. Do not detect the iPad from the UA.
- `maxTouchPoints: 5`, safe-area bottom `20px` (home indicator), Pencil events with `pointerType: pen`.
- `screen` 954×1373, `inner` 1373×822, `dpr` 2, orientation `landscape`, context `safari` for every event. `navStandalone` and `displayModeStandalone` stay false. No Home Screen launch exists in the log.

`node spikes/p4/analyze.mjs --out spikes/p4/out` was run on these files. Its table is below, with corrections where the analyzer is ahead of the evidence.

### Analyzer table

| Probe | Result | What the log actually shows |
|---|---|---|
| P4-1 `.local` vs raw IP | analyzer: **pass** | Raw IP is logged (`server.log` line 2, `Host: 192.168.1.204:47890`). `.local` is only `manual.localName=loaded` (`client.jsonl` line 23). No request with a `.local` Host reached the server. |
| P4-2 SSE after lock | untested | `arm` label `lock` twice (lines 39–40). No `visibility: hidden`. No `sse-resume`. |
| P4-3 SSE after background | untested | `arm` label `background` (line 53). Page stayed `visible`. |
| P4-4 cookie copied into standalone | untested | Cookie was set in Safari only. No `ctx: standalone` load. |
| P4-5 cookie survives force-quit | untested | No cookie set inside standalone. |
| P4-6 `localStorage` in standalone | untested | `ls-set` succeeded in Safari (`safari.d79b8e6e`, line 13). Never read back from a standalone launch. |
| P4-7 Wake Lock on HTTP | **fail** | `wakeLockApi: false` on every `env`. `wakelock` result `absent` (lines 4, 6, 33). The API is missing, not a rejected `request()`. |
| P4-8 Wake Lock on HTTPS | untested | No cert tooling. |
| P4-9 video keeps the screen on | untested | `captureStream` reached `playing` (line 34), then `AbortError: The operation was aborted` 7.8 s later (line 37). Keep-awake heartbeats continued (`left` 115 down to 15). The 120 s test never emitted `keepawake-test`. No `keepawakeScreenOn` answer. Server stopped while `left` was 15. |
| P4-10 Pencil | **pass** | 213 `pen` samples. Pressure min 0, max 0.801, 73 distinct. tiltX 15..20, tiltY −4..10. One earlier stroke was a finger: 37 samples of `pointerType: touch`, touch type `direct`, force 0 (lines 17–18). The analyzer's touch summary only quotes the later stylus batch. |
| P4-11 safe area, landscape standalone | untested | Last Safari env: visual viewport 1373×822, safe-area T/R/B/L `0 / 0 / 20px / 0`. Not standalone. |
| P4-12 firewall prompt | untested | Firewall is on. No fwprobe result. |
| P4-13 latency | info | 50 pings, p50 10 ms, p95 17 ms, max 97 ms (two slow samples at 97 ms). 5 GHz, as reported. Under the 100 ms note threshold. |
| P4-14 Local Network prompt | info | User answered `not shown`. |

### SSE, in detail

The page opened five streams and closed all of them itself (`client-close`). Streams 1–3 were opened and closed within about a second and sent 0 events. Stream `b14b5d80-4` stayed open ~32 s and sent 32 events, then the client replaced it. Stream 5 sent 5 and was closed by the client. So LAN SSE works while Safari is in the foreground, and the client reconnects by opening a new stream. Nothing in the log is iPadOS killing the stream because the screen locked or Safari was backgrounded.

### Decisions against the W5 rules

- **(a)** Leave `LANPolicy.pairingHost` at `.hostnameThenIP` (`.local` first, IP second). The user says the name loaded, and the IP definitely works. Do not flip the default to IP-only on this evidence. Confirm with one `*.local` request in `server.log` when someone is next to the iPad.
- **(b)** Undecided. Keep the `onResume` path that refetches the snapshot and then reopens SSE. Do not mark it mandatory, and do not drop it.
- **(c)** Undecided. Cookie and `localStorage` work inside the Safari tab. The standalone copy and the force-quit are the rows that would turn on the bearer fallback. Leave `acceptBearerDeviceToken = false` and `PWA_BEARER_FALLBACK` off.
- **(d)** Wake Lock is absent on HTTP. L3 ships a video keep-awake fallback. L2's "This device" panel recommends TLS. The technique is not chosen: `captureStream` started playing, then aborted, and nobody recorded whether the screen stayed on. Do not vendor `keepawake.mp4` yet, and do not claim `captureStream` is proven.
- **(e)** Pencil pressure varies, and tilt is present. `pressureToWidth` stays as written for the iPad client. No "Pencil width fixed" note.
- **(f)** p95 17 ms. No I6 latency note.

No frozen contract field moves. Rule (d) is an implementation choice the plan already allows. Do not add `docs/spikes/CHANGE-P4.md` for it. The analyzer prints "contract lines move for rule (d)" because it flags any failing Wake Lock row; that flag is wider than a schema change.

## Rerun, only the missing rows

P1, from `spikes/P1`, with Sidecar connected first:

1. `./run.sh start --label B2-fullscreen-drop --screen sidecar --fullscreen`. Confirm the window is fullscreen (`fs=True` in `./run.sh summary`) and leave it there. Disconnect Sidecar. Wait 10 s. Reconnect. Wait 10 s. Then `./run.sh summary` and `./run.sh stop`.
2. `./run.sh start --label C-reattach --screen sidecar --fullscreen --reattach`. Abrupt drop (Wi-Fi off or cable), then reconnect. The existing C log does not count.

P4, from a still-running `node spikes/p4/server.mjs --lan --iface en0`, on the iPad:

1. Open `http://Anandkumars-MacBook-Pro.local:47890` and check that `server.log` shows that Host. The checkbox alone is not enough.
2. Start SSE, arm lock, lock the iPad for a full 60 s, unlock, wait for bytes. Then arm background, leave Safari for 60 s, come back.
3. Set the cookie, add to Home Screen, open the icon, check the cookie. Set the cookie again inside the icon, force-quit, reopen.
4. Let the keep-awake test run the full two minutes and answer whether the screen stayed on.
5. Landscape standalone is the safe-area row. The firewall signed-vs-unsigned probe is still open. HTTPS waits on mkcert or tailscale.

Until those exist, L1 can start (its defaults match the decided rows). L3 should not lock reconnect order, the bearer token, or the keep-awake file. I5 should not lock reattach.
