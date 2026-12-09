# Apple-widget redesign: design notes

Companion to `mockups.html` in this folder. Open it in a browser. The top bar switches between directions and views. Each view also has a URL hash, so a view can be linked directly:

| Hash | View |
|---|---|
| `#a` `#b` `#c` | Full Home for each direction at 1152 × 792 |
| `#compare` | All three Homes stacked |
| `#sizes`, `#sizes-<widget>`, `#sizes-sky` | Direction A size sheets and the weather sky table |
| `#screens` | Every Direction A screen stacked |
| `#claude` `#mac` `#day` `#dev` | Individual screens |
| `#media` `#approval` `#edit` `#states` | Sheets, modal, edit mode and the state board |

- Add `!` to the end of any hash (for example `#a!`) to get the bare stage at scale 1, with no captions. Screenshots use this mode.
- Add `?night` to the query string to apply the real night filter. The same filter is behind the "Night filter" checkbox.

The scene is fixed at Wed 9 Dec 2026, 4:12 PM, New York, °F. Every value comes from the contract fixtures. The only exceptions are the new weather fields listed in §4.

---

## 1. Recommendation: Direction A (iOS widgets)

A is the owner's literal request: "look more like the apple widgets … like the time and the weather". Four reasons it wins:

1. **Each widget looks like its Apple app.** Each one borrows the face of the matching Apple app: analog Clock, Calendar "Up Next", the Weather sky, Reminders, the Clock-app Timer and Batteries. That is the recognisable part of iOS widgets.
2. **It is cheap on an iPad that is always on.** Faces are opaque `#1c1c1e` cards on a static wallpaper, with no `backdrop-filter` anywhere in the widget layer. Only the mini player and the sheets use translucency.
3. **It survives the night filter.** Hierarchy comes from luminance (white / 62 % / 32 % labels, black dial, bright rings), not hue. Under `grayscale → sepia → hue-rotate → saturate` everything stays readable (see `?night#a!`).
4. **The size model matches iOS.** iOS small / medium / large are the same as Ledge 1×1 / 2×1 / 2×2, so the iOS layouts carry over. Ledge's extra 3×1 and 3×2 sizes get "medium plus a side list" layouts.

The screens (Claude, Mac, Day, Dev), the media sheet, the approval alert, edit mode and the states were all drawn in A.

## 2. The three directions

**A · iOS home-screen widgets.**
- Opaque dark cards, 24 px radius, and an app colour per widget.
- SF Pro for text and SF Rounded for big numerals.
- Content is dense: each widget is a small app.
- Trade-off: it is the busiest of the three, and every widget needs its own layout at five or six sizes. That is the most CSS to maintain. It also reads less "ambient" across a room than B.

**B · StandBy.**
- Pure black with no cards. Widgets are separated only by space.
- Huge SF Rounded numerals in one accent (orange) plus white, with almost no chrome.
- Best across a room and the most OLED-friendly. With no translucency at all, it costs the least to draw.
- Trade-offs:
  - Without card edges, edit mode, resize handles and tap targets lose their visible boundaries.
  - Dense widgets (Claude sessions, the hourly forecast, task lists) get cramped at 2×1. Lists also lose their row structure.
  - It is a bedside-clock look, not the "widgets" the owner named.

**C · macOS Tahoe glass.**
- A vivid gradient wallpaper with "Liquid Glass" panels: a light tint, a top highlight and a hairline inner stroke.
- Thin SF numerals, small grey headers with glyphs, and white controls.
- It is the closest match to the Mac the app runs on, and it photographs beautifully.
- Trade-offs:
  - Real glass needs `backdrop-filter`, and the night filter on `section` makes a backdrop root, so a real build would blur the wrong thing. The mock fakes glass with tinted fills. That loses the depth, and the look depends on the wallpaper.
  - White text on light glass has the weakest contrast of the three, and the night filter flattens the tinted panels into one red wash.
  - Blur is costly on an always-on iPad.

## 3. Design tokens (Direction A)

### Colour

Apple dark-mode system colours. Red, orange, green, blue and `#1c1c1e` match `ui/src/styles/tokens.css`. The rest are new.

| Token | Value | Use |
|---|---|---|
| `--red` | `#ff453a` | Calendar weekday, now-line, event bars, destructive buttons |
| `--orange` | `#ff9f0a` | Timer, needs-you, Keep awake, memory gauge |
| `--yellow` | `#ffd60a` | Note header, sun |
| `--green` | `#30d158` | Battery, done, Join, CPU gauge, servers up |
| `--blue` | `#0a84ff` | Reminders, working, selection, Allow, disk gauge |
| `--indigo` | `#5e5ce6` | Focus tile on |
| `--purple` | `#bf5af2` | Weekly limit, network gauge |
| `--claude` | `#e07a5f` | 5-hour ring, Claude header |
| `--label` / `--label2` / `--label3` | `#fff` / `rgba(235,235,245,.62)` / `.32` | Text hierarchy |
| `--sep` | `rgba(84,84,88,.6)` at 0.5 px | List separators |
| `--fill2` | `rgba(120,120,128,.24)` | Capsule buttons, ring tracks |
| `--bg1` / `--bg2` / `--bg3` | `#1c1c1e` / `#2c2c2e` / `#3a3a3c` | Widget face / modal / pressed state |

Status colours are taken from the `SCOL` map: needsYou orange, working blue, done green, idle `#8e8e93`.

### Gradients

- **Wallpaper.** Three soft radial glows (navy top-left `#1d2a48`, plum bottom-right `#2e1a3c`, a centre `#0f1626`) over `#06070b`. It is static and sits under the night filter.
- **Claude face.** `linear-gradient(160deg,#2c211c,#1d1816 70%)`, a warm tint taken from the Claude coral.
- **Weather face.** The sky table in §5.
- **Media sheet.** A vertical gradient taken from the artwork. The mock uses `#3d3b6e → #5a3a62 → #6e4058`. In the build, sample the two dominant artwork colours once per track (in Swift or on a canvas) and send them with media. If none are available, use `#2c2c2e`.

### Radii

| Element | Radius |
|---|---|
| Widget | 24 px. iOS uses about 22 at 158 px; Ledge cells are 160 px. |
| Inner tiles and code blocks | 12–14 px |
| Capsules | 99 px |
| Sidebar pill | 34 px |
| Mini player | 22 px |
| Sheets | 40 px at the top, 26 px at the bottom |
| Alert | 28 px |
| App icons | 22.5 % of their size |

### Shadows

| Element | Shadow |
|---|---|
| Widget | `0 0 0 .5px #ffffff12, 0 8px 24px #0006` (the hairline replaces a border) |
| Mini player | `0 0 0 .5px #ffffff1f, 0 10px 30px #0008` |
| Alert | `0 30px 80px #000a` |

Use no inner glows and no blur in the widget layer.

### Type scale

Families:
- `--sf`: `-apple-system, BlinkMacSystemFont, system-ui`.
- `--sfr`: `ui-rounded, "SF Pro Rounded", …`. WebKit resolves `ui-rounded` natively.
- `--mono`: `ui-monospace, SFMono-Regular, Menlo`.

Numerals always use `font-variant-numeric: tabular-nums`.

| Role | Size / weight / family |
|---|---|
| Digital time (clock) | 46 (2×1) to 66 (3×2) / 600 / sfr, PM at 17–22 / label2 |
| Timer, battery, countdown numerals | 44–136 / 600–700 / sfr (scaled per size, see §6) |
| Weather temperature | 44–46 / 300 / sf. Thin, as in Apple Weather. |
| Widget title (event, "1 needs you") | 20–22 / 700 / sf |
| Row text | 15–17 / 400–500 / sf |
| Secondary | 13–15 / 400 / sf / label2 |
| Caps caption (WEDNESDAY, UP NEXT) | 12 / 700 / sf / +0.02em / uppercase |
| Code (session activity, approval) | 13–17 / 400 / mono |

### Touch and motion

- Every control is at least 44 px. `.cap-btn.sm` is 36 px tall and gets a 4 px invisible `::after` hit extension.
- The remove badge is a 28 px glyph inside a 44 px hit area.
- Jiggle is a transform-only keyframe (±0.6°), turned off under `prefers-reduced-motion`.
- Rings animate `stroke-dasharray` only. There are no animated filters or blur.

## 4. New weather fields (the only addition to the contract)

Today the `weather` slice has `tempC, tempF, condition, code, city, fetchedAt`. The forecast design needs the fields below, and nothing else. All of them come from the same Open-Meteo call (`daily=…&hourly=…&timezone=auto`).

| Field | Type | Used by |
|---|---|---|
| `hiC`, `hiF`, `loC`, `loF` | number | "H:44° L:33°" at every size ≥ 2×1 |
| `isDay` | boolean | Sun or moon glyph, day or night sky |
| `sunrise`, `sunset` | integer (unix seconds) | Sunset or sunrise slot inserted into the hourly strip, dusk/dawn sky, "Sunset 4:29 PM" in the 3×1 view |
| `hourly[]` | array of `{ time: int (unix s), tempC, tempF, code: int, isDay: bool }`, next 6 hours (up to 8) | Hourly strip ("Now" is the current values, not an entry) |
| `daily[]` | array of `{ day: int (unix s, local midnight), hiC, hiF, loC, loF, code: int }`, up to 5 days | Daily rows at 2×2 / 3×2. Range bars are drawn from the min and max across these rows. |

The design does **not** use precipitation chance, feels-like, wind, UV, humidity or alerts. None of them should be added for this design.

## 5. Sky and icon mapping (WMO code + time of day)

**Phase:**
- `dawn` or `dusk` when the time is within ±40 min of `sunrise` or `sunset` and `code ≤ 2`.
- Otherwise `day` when `isDay`, else `night`.
- Cloudy dusk falls back to night, and cloudy dawn to day.

The gradients run top to bottom (`linear-gradient(180deg, …)`):

| WMO code | Condition | Day gradient | Night gradient | Icon (day / night) |
|---|---|---|---|---|
| 0, 1 | Clear, mostly clear | `#2a7fd4 → #5aa9ea` | `#0a1430 → #1f2d57` | sun / crescent moon |
| 2 | Partly cloudy | `#3f7fc0 → #7ba9d6` | `#121a30 → #2a3554` | sun + cloud / moon + cloud |
| 3 | Overcast | `#5a6d82 → #8396aa` | `#22272e → #3a424c` | cloud |
| 45, 48 | Fog | `#6f7880 → #959ca3` | `#2a2e33 → #44494f` | fog bars |
| 51–57 | Drizzle | rain gradient | rain gradient | cloud + short drops |
| 61–67, 80–82 | Rain, showers | `#425366 → #687a8e` | `#19202a → #2c3644` | cloud + drops |
| 71–77, 85, 86 | Snow | `#6f86a2 → #9db0c6` | `#273142 → #424e60` | cloud + flakes |
| 95–99 | Thunderstorm | `#262838 → #45475a` | same | cloud + yellow bolt |
| ≤ 2 near sunset | Dusk | `#2f3f72 → #8b6688 → #d68f6c` | n/a | (current icon) |
| ≤ 2 near sunrise | Dawn | `#3b4a7a → #a07a9c → #f0b48a` | n/a | (current icon) |

Icons are multicolour inline SVG symbols (`w-sun`, `w-moon`, `w-cloud`, `w-suncloud`, `w-mooncloud`, `w-rain`, `w-drizzle`, `w-snow`, `w-bolt`, `w-fog`, `w-sunset`):
- sun: `#ffd60a` with an orange core;
- cloud: white to `#d6dbe4`;
- drops: `#64d2ff`;
- bolt: `#ffd60a`.

The sunset slot in the hourly strip uses the `w-sunset` glyph and the label "Sunset" in place of a temperature. All twelve cases are shown at `#sizes-sky`.

## 6. Per-widget layout rules

The mock marks sizes with classes `w1–3 h1–2`. In the build, **pick the layout from the grid engine's exact span, not from the frame's shape.** The frame already knows `w` and `h`, so render `data-w` / `data-h` on it:

```css
.frame { container-type: size; }          /* for cq units inside a layout */
.frame[data-w="1"][data-h="1"] { /* small   */ }
.frame[data-w="2"][data-h="1"] { /* medium  */ }
.frame[data-w="3"][data-h="1"] { /* wide    */ }
.frame[data-w="1"][data-h="2"] { /* tall    */ }
.frame[data-w="2"][data-h="2"] { /* large   */ }
.frame[data-w="3"][data-h="2"] { /* x-large */ }
```

Do not switch layouts on aspect-ratio container queries. `fit.ts` grows the stage along the spare axis, so cell shapes drift with the window, and no pair of thresholds works for every shape:
- **16:9 display (1920×1080).** The logical width becomes about 1408, so a 2×1 widget is about 420 × 160 (ratio about 2.63). That reads as "wide" when it is a 2×1.
- **4:3 iPad or Sidecar (1366×1024).** The logical height becomes about 863, so a 3×2 widget is about 510 × 370 (ratio about 1.38). That reads as "square" when it is a 3×2.

Inside each layout, use container units so a stretched stage scales the content instead of leaving empty space:
- size numerals in `cqh`, for example `font-size: clamp(46px, 30cqh, 80px)` for the digital time;
- size rings in `min(cqw, cqh)`;
- size hourly columns with `1fr` grid tracks.

Every frame keeps a 16 px inset, which is the iOS content margin.

| Widget (min) | 1×1 | 2×1 | 3×1 | 2×2 | 3×2 |
|---|---|---|---|---|---|
| **Clock** (2×1) | n/a | Dial left, digital time + weekday + date right | Bigger dial; time 64 | Dial centred, time under it | Dial left, 62–66 px time, weekday and date right |
| **Up next** (2×1) | n/a | Red weekday + day number column, next event with red bar, Join if `joinUrl` | Adds a "Later" column (2 events) | Date header, next event, then a list of later events | Date column, next event, Later list, all-day chip |
| **Claude** (2×1) | n/a | 5-hour ring + headline ("1 needs you" / "All quiet") + reset time | Adds a session list (dot, project, status), up to 3 | Ring top, headline, 4 sessions | Concentric ring (outer 5-hour, inner weekly), headline, activity line, 5 sessions |
| **Weather** (1×1) | City, temp, icon, condition, H/L | City / temp left, condition / H/L right, hourly strip of 6 | Large temp, condition, sunset; hourly strip of 8 | Hourly strip + 5 daily rows with range bars | Hourly + daily side by side |
| **Tasks** (1×1) | Glyph + count + "Today", 2 rows | Count column left, 3 rows right | Count column, 2 columns × 2 rows | Header, 5 rows (done at the end, dimmed) | Header, 2 columns |
| **Focus** (1×1) | Orange ring with time inside | Reset + Pause circles left, big time right | Ring, label, 62 px time, buttons | Big ring centred, buttons below | Ring left, time and buttons right |
| **Battery** (1×1) | Green ring, Mac glyph, % below | Ring + 78 % + "Battery · 3:20 left" | Same, wider spacing | Large ring, % inside | Ring + % + status + time left |
| **System** (1×1) | 3 small gauges (CPU, Mem, Disk) | 3 gauges + net up and down | 4 gauges in a row | 2×2 gauges | 4 gauges + per-core bars |
| **Countdown** (1×1) | Label, number, "days", date | Number + "days to go" left, calendar page right | Number + "days" inline, weeks, page right | Big number, "days to go", weeks / date bottom-left, page bottom-right | Same, bigger |
| **Note** (2×1) | n/a | Yellow header with edited time, 4 lines | More lines | Full text | Full text |

1×2 also works for every widget except Clock, Up next, Claude and Note. Each widget's size sheet shows all of these, and a dashed "Below the N×M minimum" placeholder where a size is not allowed.

**Default layout.** The mock keeps the current default, so row 3, columns 2–5 is empty. Suggestion: fill it with System 2×1 at `[2,3,2,1]` and Countdown 2×1 at `[4,3,2,1]`. Both fit their 2×1 layouts with no changes.

## 7. Screens, sheets and states (Direction A)

Every existing control and value is kept. The changes are to layout and idiom.

- **Sidebar.** Floating pill, 68 px, 7 items. The active item is a filled 52 px circle. The edit pencil sits at the bottom left; in edit mode it becomes ✓ with ＋ above.
- **Mini player.** 64 px. It has a grip handle, 44 px art, title and artist, a 3 px progress line, and 52 px transport buttons. Tap it to open the media sheet.
- **Media sheet.**
  - Tinted from the artwork, with a grip and a chevron Close button.
  - Scrubber with elapsed and remaining time; transport row: shuffle, previous, play/pause (largest), next, repeat.
  - Volume row and output capsules (the selected one is filled white with a ✓).
- **Claude.**
  - Limit card: 5-hour ring, "Resets in", weekly bar and a summary of the counts.
  - Session cards in a 3-column grid. Each card has a status chip, branch · age · tokens, model, a monospace activity block, a context bar and the buttons for its status.
  - The selected card has a 2 px blue ring.
  - Prompt strip with icon capsules; "New session" stays disabled.
  - Fixed: second-row cards are no longer clipped.
- **Mac.**
  - Mode segmented control.
  - Control Center toggle tiles: round glyph, then name and state.
  - Tall fill sliders for Volume and Brightness, with the glyph at the bottom.
  - Window map: tiny windows with traffic-light title bars, app · title, selection in blue, snap buttons with layout glyphs.
  - Dock, and action capsules. "Hold to sleep" shows a progress ring.
- **Day.**
  - Calendar day view: red weekday, all-day chip, hour grid, opaque event blocks with a red bar, red now-line with the time, "Show earlier (N)".
  - Fixed: the schedule is no longer empty.
  - Reminders list with 26 px circle checkboxes; done items are dimmed.
  - Clock-app timer: thin orange ring, round Reset and Pause buttons.
- **Dev.**
  - Four stat tiles with gauges.
  - Inset lists: processes (Quit, disabled for system processes), servers and repos.
  - Server actions sit in one equal 4-column row, so labels never wrap. Logs and Restart appear only when `canLogs` and `canRestart` are set.
  - Fixed: long lists fade and scroll instead of overflowing.
- **Approval.**
  - Alert card (640 px) over a 55 % scrim.
  - Contents: tool icon, "{project} wants to use {tool}", a countdown ring with "Falls back to your terminal in N s" (or "auto-deny"), the summary and detail in monospace, the cwd, a risk warning when set, and 58 px Deny and Allow once buttons.
- **Edit mode.**
  - Dot grid and jiggle.
  - Each widget gets a − badge at the top left and a resize arc at the bottom right.
  - Gallery sheet: live 36 % previews, minimum size and an Add capsule.
  - Green dashed drop ghost.
- **States** (`#states`). Every state keeps the widget's face and size.
  - **Loading.** Redacted skeleton shapes. Never a 0.
  - **Permission.** App-tinted icon with a lock badge, an explanation and "Grant access" (`permissions.request`). When access was denied, the button is "Open Settings" instead.
  - **Unavailable.** "--°" with the reason and the last `fetchedAt`; battery on AC shows "—" and "Power adapter"; Claude says "Limits not reported…".
  - **Empty or idle.** "No more events today", Focus "25:00 · Ready" with Start, mini player "No supported player" with the controls disabled.

## 8. Data limits and what the mock does not invent

- **Clock format.** `fmtClock` is 24-hour `HH:MM`, and the clock widget uses `en-GB`. The mock shows 12-hour times ("4:12 PM", "5PM") to match the owner's example. That is a formatter change, or a 12/24 setting; no new data is needed.
- **Units.** `settings.units` is `"C"` in the fixture. The mock shows °F because the owner asked for it. The slice already carries both `tempC` and `tempF`.
- **Calendar colours.** The calendar slice has no colours, so every event uses the red accent. Calendar colours would need a new field.
- **Batteries.** `power` reports one battery, so there are no per-device rings (AirPods, iPad). `percent` and `minutesRemaining` are optional; when missing, the widget shows "—".
- **Reminders.** `reminders.openCount` (4) is independent of the `today` list. The badge shows `openCount`; the rows show the list.
- **Device names.** Output names in the media sheet ("MacBook Pro Speakers") come from the existing audio outputs. No device name is used elsewhere.
- **Images.**
  - Dock icons come from `/api/assets/icon`, and artwork from the existing media art endpoint. The mock draws stand-ins because it cannot load anything remote.
  - Artwork tint colours (media sheet) are derived on the client, not sent by the contract.
- **Claude counts.** "1 needs you · 2 working · 1 done" is derived from `sessions[].status`. When the weekly or 5-hour limit is missing, the widget shows "—" with "not reported".
- **Derived values, all from existing fields.** The mock shows several values that are not stored as-is. Each comes from a field the contract already has:
  - The Network gauge is `system.net.downBps` on a client-side log scale (1 KB/s is empty, 1 GB/s is full), so 1 MB/s draws at 50 %. The contract has no network percentage, and the build must not invent one.
  - "Pressure normal" is `system.mem.pressure`.
  - Server "up 1h" is `servers.rows[].upSec`.
  - Disabled Quit buttons are `procs.rows[].killable === false`.
  - The album line is `media.album`.
  - The approval subtitle "Session on main · Opus 4.7" joins `approval.sessionId` to that session's `branch` and `model`.
- **Percentages.** `fmtPct` rounds (37.5 → 38 %, 12.5 → 13 %). The mock uses those rounded values.
- **Weather.** Only the fields in §4 are new.
- **Fonts and images in the mock.** The mock uses no web fonts and no remote images. There are two `url(…)` references:
  - SVG `url(#mCres)` for the moon mask;
  - a mock-only `@font-face` fallback (`local(".SF NS Rounded")` / `file:///System/Library/Fonts/SFNSRounded.ttf`). Headless Chromium ignores `ui-rounded`, so the screenshots need it. WebKit (the app and iPad Safari) does not.
- **Night filter.** Wallpaper, sections, nav and mini player are under the filter. Today, `#media`, `#ap`, `#etools` and `#gal` are not filtered. The build should add them so sheets don't stay full-colour at night.
