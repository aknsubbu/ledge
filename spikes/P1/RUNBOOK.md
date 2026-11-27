# P1 runbook: Sidecar window and pointer behaviour (human, about 10 minutes)

You need the iPad, an Apple Pencil, and this Mac. Everything below runs from Terminal in `spikes/P1`. Nothing here touches the main Ledge package, and the probe app (`dev.ledge.spike-p1`) never goes fullscreen unless you tell it to.

```
cd /Users/anandkumarnuranisubramanian/Dev/ledge/spikes/P1
```

The app is already built and signed with `Ledge Dev Local` at `build/LedgeP1.app`. To rebuild: `./build.sh`.

## What the probe does

- Opens a window with a test page. The page logs every pointer event (pointerType, pressure, tiltX/Y, twist, buttons, isTrusted), touch events, clicks, `devicePixelRatio`, `innerWidth/innerHeight`, and the media-query pointer capabilities.
- Lists `NSScreen.screens` (name, frame, scale, pixel size) and flags the 2518x1836 one.
- Logs the AppKit-level mouse/tablet events too, so we can tell "pressure never left AppKit" from "WebKit dropped it".
- Logs `NSApplication.didChangeScreenParametersNotification`, display add/remove (also from CoreGraphics), and the window frame, fullscreen state, screen, and visibility at 0.25, 1, 3 and 8 seconds after each change.
- Everything goes to one JSON-lines file per run in `out/`. After a disconnect it never moves the window itself unless you started it with `--reattach`.

## 0. Setup

1. Connect Sidecar as a **separate display**, not mirrored: System Settings > Displays > `+` > your iPad > "Use as Separate Display" (or Control Center > Display). Wait until the iPad shows a desktop.
2. Check Mission Control "Displays have separate Spaces" is ON (System Settings > Desktop & Dock > Mission Control). It is on by default and was on when this was prepared. Native fullscreen on the iPad needs it.
3. Keep the Pencil connected to the iPad (it should draw in Notes if you open it, then go back).

## 1. Identify the Sidecar display (about 1 minute)

```
./run.sh start --label A-list --list
./run.sh summary
```

`--list` logs the screens and quits after one second. In the summary's "screens at launch" block, one display should show `2518x1836=True`. Write down its exact `name` (the literal goes into an I5 test) and its frame/scale/pixels.

If none shows `2518x1836=True`, copy the whole screens block into the table anyway and use the index of the iPad display as `--screen N` below instead of `sidecar`.

## 2. Pointer test on the iPad, fullscreen (about 4 minutes)

```
./run.sh start --label B-sidecar --screen sidecar --fullscreen
```

The window should move to the iPad and enter native fullscreen after about 1.5 seconds. On the iPad:

1. **Finger tap:** tap the big blue `TAP ME` button 5 times, one tap at a time. The counter should go up. If it does not move, that is the answer to row 3: write it down, then use the Pencil or `./run.sh cmd ...` from Terminal instead of finger taps for every other button below. Also tap `Log summary now` once (the page also logs a summary every 3 seconds when something changed, so a missed tap loses nothing).
2. **Finger draw:** drag a finger across the canvas for about 3 seconds.
3. **Pencil light:** draw 3 strokes with very light pressure.
4. **Pencil hard:** draw 3 strokes pressing as hard as you can.
5. **Pencil tilt:** draw 2 strokes with the Pencil nearly flat, then 2 held upright.
6. **Pencil tap:** tap the `TAP ME` button 3 times with the Pencil.
7. Tap `Log summary now` again.

While you do this, read the "Last pointer event" panel on the iPad: does `pointerType` say `pen`, `touch` or `mouse`? Does `pressure` change between light and hard? Do `tiltX/tiltY` move off 0? Does the line get thicker when you press harder (the page uses the U7 width rule)? Note the answers.

Then in Terminal:

```
./run.sh summary
```

Check the table lines under "JS: pointer events", "clicks" and "native (AppKit) events". If the JS panel and the native block disagree (for example AppKit shows pressures but JS shows a constant 0.5), say so in the notes. That is exactly the decision for U7.

## 3. Disconnect while fullscreen, macOS default behaviour (about 3 minutes)

Keep run B's app running with its window fullscreen on the iPad. Do not touch the Mac mouse, keyboard or the window for the waits below.

```
./run.sh cmd state          # logs the window state just before
```

1. **Disconnect cleanly:** click the Display/Screen Mirroring item in the menu bar (or Control Center) and choose Disconnect for the iPad, or use the disconnect button in the Sidecar sidebar on the iPad.
2. Wait 10 seconds. Without touching anything, look at the Mac and note: did the probe window disappear, move to the Mac display, stay fullscreen in its own Space, or hide? Is the menu bar showing the probe's menu?
3. Run:
   ```
   ./run.sh status
   ./run.sh cmd state
   ```
   `status` must say `RUNNING`. If it says `NOT running` and there is no quit line, the app crashed: send the file listed under "crash reports".
4. **Reconnect Sidecar** (same menu, choose the iPad). Wait 10 seconds and note: did the window come back to the iPad on its own? Or stay on the Mac display?
5. `./run.sh cmd state`.
6. `./run.sh stop`.
7. `./run.sh summary`

## 4. Abrupt disconnect with reattach (about 2 minutes)

This tests an unclean drop (cable pulled or iPad Wi-Fi/Bluetooth off) and the app's reattach logic, which is what I5 will implement.

```
./run.sh start --label C-reattach --screen sidecar --fullscreen --reattach
```

1. Wait until the window is fullscreen on the iPad.
2. **Drop the connection abruptly:** unplug the cable if wired, or turn Wi-Fi off on the iPad. Do not use the Disconnect menu this time.
3. Wait 10 seconds. Note what happened to the window (same notes as step 3.2) and run `./run.sh status`.
4. **Reconnect** (re-plug, or turn Wi-Fi back on and choose the iPad in the display menu).
5. Wait 15 seconds. With `--reattach`, the app should move back to the iPad display and re-enter fullscreen about 2 seconds after the display reappears. Note whether it did.
6. `./run.sh stop`, then `./run.sh summary`.

## 5. Table to paste back

Fill in the right column (copy the `summary` lines where asked) and paste the table into the chat, plus the list of files in `out/`:

| # | Question | Observed |
|---|---|---|
| 1 | Sidecar display name literal (exact) | |
| 1b | Sidecar frame, backingScaleFactor, pixel size, 2518x1836 flag | |
| 1c | JS `devicePixelRatio`, `innerWidth` x `innerHeight` when fullscreen on the iPad | |
| 2 | Pencil: `pointerType` seen in JS (pen / mouse / touch) | |
| 2b | Pencil: distinct pressure values while drawing; min..max (light vs hard) | |
| 2c | Pencil: `tiltX/tiltY` ever non-zero? `twist`, `altitudeAngle` varying? | |
| 2d | Pencil: native AppKit events (tabletPoint/tabletProximity count; leftMouseDragged pressures) | |
| 2e | Line thickness visibly changed with pressure on the iPad? | |
| 3 | Finger tap on the button: `click` fired? `lastPointerdownType` and `clickPointerType` | |
| 3b | Finger drag: pointerType, pressure values, any `touch*` events (`touchEvents` count)? | |
| 3c | Pencil tap on the button: `click` fired? pointerType? | |
| 4 | Clean disconnect: did `NSApplicationDidChangeScreenParameters` fire? how many times? | |
| 4b | Clean disconnect: was a `screen-removed` event logged (and `cg-display-reconfig` remove flag)? | |
| 4c | Clean disconnect: window after 0.25s / 1s / 3s / 8s: isFullScreen, screen name, frame, visible | |
| 4d | Clean disconnect: app survived (status RUNNING, no crash report)? | |
| 4e | Clean disconnect: what you saw on the Mac (window gone / moved / fullscreen Space left behind / other) | |
| 4f | Reconnect (no reattach): did macOS put the window back on the iPad? did `screen-added` fire? | |
| 5 | Abrupt drop: same as 4 through 4e (events, window state, survived, what you saw) | |
| 5b | Abrupt drop + reconnect with `--reattach`: did `reattach` log, window return, fullscreen restored? how many seconds after reconnect? | |
| 6 | Anything odd (menu bar, Dock, a leftover black Space, mouse stuck on the iPad, etc.) | |

## Troubleshooting

- App never appears: `./run.sh status`; `./run.sh start --label X` with no screen flags opens a normal window on the primary display.
- Window did not go to the iPad: run `./run.sh cmd sidecar`, or use the menu Probe > "Move to Sidecar 2518x1836 + fullscreen". If the log has `screen-target-miss`, no display matched; use `--screen N` with the index from step 1.
- Commands while the iPad shows the window fullscreen: the iPad page has buttons (`Next screen`, `Exit fullscreen`, ...). Same via Terminal: `./run.sh cmd fullscreen|windowed|main|sidecar|next|list|state|quit`.
- Live tail: `tail -f out/<latest>.jsonl | jq -c 'select(.kind!="heartbeat" and .kind!="native-event" and .kind!="js-pointer")'`.
- To finish up: `./run.sh stop`. The raw `.jsonl` and `.env.txt` files in `out/` are the evidence. Keep them.
