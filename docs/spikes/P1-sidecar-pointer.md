# P1: Sidecar window and pointer behaviour

Status: PENDING HUMAN RUN. Prepared 2026-11-26 (macOS 27.0.1, arm64, Swift 6.4.2). Spike code: `spikes/P1/` (run it with `spikes/P1/RUNBOOK.md`), raw evidence: `spikes/P1/out/`.

Fill in the `TBD` cells after the human run, then pick the outcome rows in the Decision section. I5 and U7 read this file; the Answer table is the contract.

## Question

1. Does the Sidecar iPad show up as a separate `NSScreen`, and what are its exact name, frame, scale and pixel size (the 2518x1836 display)? What do `devicePixelRatio`, `innerWidth` and `innerHeight` report in a `WKWebView` fullscreen on it?
2. Does Apple Pencil pressure (and tilt) reach JavaScript in a `WKWebView` over Sidecar? As which `pointerType`?
3. Does a finger tap on the iPad produce a `click`? Do any `touch*` events fire in the `WKWebView`?
4. When the Sidecar display disconnects while the window is fullscreen on it, what happens to the window (stays, moves, leaves fullscreen, hides) and to the app (survives or crashes)? Does it differ between a clean disconnect and an abrupt drop?
5. Does `NSApplication.didChangeScreenParametersNotification` fire on disconnect and on reconnect? Does macOS bring the window back on reconnect by itself?

## Procedure

`spikes/P1/LedgeP1` is a minimal AppKit + `WKWebView` app (`build.sh`, signed `Ledge Dev Local`, bundle ID `dev.ledge.spike-p1`). Its page logs `pointerType/pressure/tiltX/tiltY/twist`, mouse, touch and click events, `devicePixelRatio` and viewport sizes. Natively it logs `NSScreen.screens`, AppKit mouse/tablet events (pressure, subtype, tilt), screen-parameter and CoreGraphics display reconfiguration events, and window frame, fullscreen state and screen at 0.25/1/3/8 seconds after every change, as JSON lines in `spikes/P1/out/`. Options: `--screen index|main|sidecar|name`, `--fullscreen`, `--reattach`, `--list`.

Runs (full steps in `spikes/P1/RUNBOOK.md`):

| Run | Command | Covers |
|---|---|---|
| A | `./run.sh start --label A-list --list` | Q1 |
| B | `./run.sh start --label B-sidecar --screen sidecar --fullscreen`, then finger, Pencil light/hard/tilt, then clean Sidecar disconnect and reconnect | Q1-Q5 (macOS default behaviour, no app intervention) |
| C | `./run.sh start --label C-reattach --screen sidecar --fullscreen --reattach`, then abrupt drop (cable/Wi-Fi) and reconnect | Q4-Q5, app-driven reattach |

Self-test before handing over (not Sidecar): a normal 1000x700 window on the primary display (HP Z27n G2), `--selftest --auto-quit 12`, no fullscreen. The committed log `out/p1-20261126-204303-selftest.jsonl` shows launch, screens, synthetic pen events (`isTrusted:false`), AppKit events and a clean `quit` line. It also contains trusted `mouse` pointer events, 5 clicks and 2 `command` entries: those came from someone using the Mac while the window was open, not from `--selftest`, so ignore them as Sidecar evidence. The self-test ran twice: the first log was discarded because numeric JS values (1, 0) were logged as booleans; fixed in `Log.swift`. The Mac has no built-in display and two external monitors (2560x1440 primary, 1080x1920), so no 2518x1836 screen was present yet.

## Evidence

TBD after the human run. Paste here:

- `out/` file names for runs A, B, C.
- The `./run.sh summary` output for each run (screens, pointer, native, display/window blocks).
- The paste-back table from the runbook section 5.
- Anything seen on screen that the logs cannot show (leftover black Space, menu bar behaviour).

## Answer

| # | Question | Answer | Evidence (file / line kind) |
|---|---|---|---|
| 1 | Sidecar display name (exact literal) | TBD | `screens` |
| 1b | Frame / scale / pixels | TBD | `screens` |
| 1c | JS `devicePixelRatio`, `innerWidth` x `innerHeight` when fullscreen on it | TBD | `js-env` |
| 2 | Pencil `pointerType` in JS | TBD (`pen` / `mouse` / `touch`) | `js-pointer` |
| 2b | Pencil pressure reaches JS with more than 2 distinct values while drawing | TBD (yes / no / constant 0.5) | `js-summary.verdict`, `js-pointer` |
| 2c | Tilt reaches JS | TBD | `js-pointer` |
| 2d | AppKit sees tablet events / varying pressure | TBD | `native-event` |
| 3 | Finger tap fires `click` (pointerType) | TBD | `js-click` |
| 3b | `touch*` events fire in the WKWebView | TBD | `js-touch` |
| 4 | Clean disconnect: window result | TBD (stays fullscreen / moved to main / left fullscreen / hidden / crash) | `window-state` seq N |
| 4b | Abrupt drop: window result | TBD | `window-state` seq N |
| 4c | App survives both | TBD | `quit` / `./run.sh status` |
| 5 | `didChangeScreenParameters` fires on disconnect / reconnect | TBD | `NSApplicationDidChangeScreenParameters` |
| 5b | macOS returns the window on reconnect by itself | TBD | `window-state` after `screen-added` |
| 5c | App-driven `--reattach` returns it to fullscreen on the iPad, after N s | TBD | `reattach`, `fullscreen-result` |

## Decision

Rules, picked by the Answer rows above. Fill in "Chosen" with the matching option and copy it into the I5/U7 task notes.

### U7 (canvas): pressure optional or fixed width

| Condition (rows 2, 2b, 2d) | Choice for U7 |
|---|---|
| `pointerType` is `pen` and pressure has more than 2 distinct values | Keep `pressureToWidth` as specified (`1 + pressure*4`) for the Mac window too. |
| Pencil arrives as `mouse` or pressure is constant (0.5) in JS | Fixed width 2.5 in the Mac window over Sidecar (`pressureToWidth` already returns 2.5 for non-pen). Pressure width stays enabled for the iPad Safari client (verify in P4). Record that no pressure UI (slider, "pressure" label) ships in the Mac window. |
| Pressure is varying at AppKit (`native-event` pressures vary or tablet events fire) but constant in JS | Same fixed width in v1. Note a native `NSEvent` to JS bridge as a possible later improvement (P2 priority), not part of v1. |

Chosen for U7: TBD.

### U7 and U1 (touch input): row 3 and 3b

| Condition | Choice |
|---|---|
| Finger tap fires `click` | No change; 44 px touch targets stand. |
| Finger tap fires no `click` (or only `mousedown`/`pointerdown`) | Add a `pointerup` fallback for primary buttons in the Mac window, and list the affected controls in I5 notes. |
| `touch*` events never fire | Never use touch events in the UI; use Pointer Events only (already the plan). |

Chosen: TBD.

### I5 (display targeting, reattach on reconnect): rows 1, 4, 5

| Condition | Choice for I5 |
|---|---|
| Row 1 | Copy the display-name literal exactly into `testSidecarNameFromP1` (frame 2518x1836 as measured). `DisplayChooser` targets by name first, then by size 2518x1836 as fallback. |
| macOS itself leaves fullscreen and moves the window to the main display (rows 4, 4b) | `WindowPlacer.screenParametersChanged` stays idempotent: if the window is already off the vanished display, only apply `clampFrame`. Keep `testWindowOnVanishedDisplayMovesToMainAndLeavesFullscreen` for the case where it is still marked fullscreen. |
| Window stays fullscreen in an orphan Space, hidden, or off-screen (rows 4, 4b) | `WindowPlacer` must call `exitFullScreen()` first, wait for `didExitFullScreen`, then `setFrame` onto the main display. Record the measured delay as the timeout. |
| App crashes on disconnect | Blocker: do not enter fullscreen on a secondary display until fixed; open an issue with the crash report from `~/Library/Logs/DiagnosticReports/LedgeP1*`. |
| `didChangeScreenParameters` fires on both disconnect and reconnect (row 5) | I5 observes `NSApplication.didChangeScreenParametersNotification` only. |
| It fires on neither, or only on one (row 5) | I5 also observes `NSWindow.didChangeScreenNotification` and a CoreGraphics `CGDisplayRegisterReconfigurationCallback`, which this probe logs as `cg-display-reconfig`. |
| macOS does not restore the window on reconnect (row 5b) and `--reattach` works (row 5c) | I5 implements reattach exactly as the probe does: when a screen matching the configured target appears, wait the measured delay (probe used 2 s), then move to it and re-enter fullscreen. Setting: `settings.display.target`. |
| macOS restores it by itself (row 5b) | I5 skips custom reattach, or keeps it as a no-op when the window is already on the target. |
| Reattach fails or fullscreen does not re-enter (row 5c) | I5 reattaches in windowed mode only and shows a "Press hotkey to re-enter fullscreen" notification. |

Chosen for I5: TBD.
