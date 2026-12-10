# Apple-Style Widgets Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Restyle Ledge to look like iOS home-screen widgets (direction A) and add a weather forecast.

**Architecture:** New stylesheets load after `wireframe.css` and override it; widget components are rewritten and pick their layout from the grid span. Only the weather slice changes on the Swift side.

**Tech Stack:** Vite, React 19, TypeScript, plain CSS, zustand, vitest; Swift 6 with Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-09-apple-widgets-design.md`. Visual reference: `docs/design/apple-widgets/mockups.html` (direction A views only) and `design-notes.md` (§3 tokens, §5 sky table, §6 per-size layouts, §7 screens). **Copy CSS values from the mockup's direction-A rules; do not invent a second look.**

## Global Constraints

- Never edit `ui/src/styles/wireframe.css`, `ui/src/widgets/registry.ts`, `ui/src/screens/index.ts`, `Composition.swift`, `Routes.swift` or `Package.swift`. Under `contracts/`, only Task 5 may edit, and only weather files.
- Never read or write the real `~/.claude`, `~/.ledge` or `~/Library/Application Support/Ledge`. Never lock the screen, run the user's Shortcuts, or send keystrokes to a real Terminal.
- No new runtime dependencies, web fonts or remote images. No `@font-face` in product code.
- Missing data shows `—` or is left out. It never shows as `0`, `0%` or `0°`.
- 24-hour time everywhere. The clock widget's main time has an unpadded hour (`9:05`); other times use `fmtClock` (`09:05`). Mockup "PM" labels do not ship.
- Temperatures follow `settings.units`, defaulting to `'F'`.
- Every new control is a real `button` or `input`, at least 44 px to touch, and on view-only devices is `disabled` with `title="View-only device"`.
- No `backdrop-filter` or continuous animation in the widget layer. The only looping animation is the edit-mode jiggle, off under `prefers-reduced-motion`.
- These strings stay in the DOM as written (capitals via `text-transform`): "5-hour limit", "Resets in", "Weekly limit", "Needs you", "Working", "Done", "Review request", "Allow once", "Deny".
- Existing tests query these; keep them: `.w.s[data-status]`, `.chip`, `.l` card titles inside `.w`, `.li` rows with `<b>`, `.r` rows, `.screen`, `.dock img`, `.ring` with `--p`, `pre`, `pre.detail`, `data-testid="gate-loading"`, `#gal`, `#home .h[data-k]`.
- Never give a Home frame the class `l`, `s1` or `m2` (wireframe CSS resizes `.h.l`).
- `ls` is aliased on this machine; use `command ls`.
- Commit after each task, ending the message with `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **City in another time zone from the iPad:** hour, day and sunset labels show the city's time. (Task 7)
2. **Stale or partial forecast** (all hours past, current values only, null entries): the strip or rows disappear; nothing shows `0°`. (Tasks 6, 8)
3. **Tapping a checkbox or timer button on Home** does the action and does not open the Day screen. (Task 11)
4. **A reminder tick that the server rejects** flips back. (Task 11)
5. **Overlapping calendar events** on the Day view sit side by side, not on top of each other. (Task 16)

## Shared interfaces

```ts
// ui/src/widgets/shared/size.ts
export type Size = 's' | 'm' | 'w' | 't' | 'l' | 'xl'   // 1x1, 2x1, 3+x1, 1x2+, 2x2+, 3+x2+
export function sizeOf(rect: Rect): Size
// ui/src/widgets/shared/Gauge.tsx
export function Gauge(p: { pct: number | null; color: string; stroke?: number; className?: string; children?: ReactNode }): JSX.Element
```

Every widget is `export function Component({ rect = defaultRect }: Partial<WidgetProps>)`, returns content only (the frame draws the face), chooses *what* to show from `sizeOf(rect)`, and leaves spacing and type to its own `widgets/<name>/<name>.css`. Root element: `<div className="wg wg-<name>" data-size={size}>`.

---

# Stage 1: Foundation

### Task 1: Tokens, wallpaper, night selector

**Files:** Modify `ui/src/styles/tokens.css`, `ui/src/app/FitStage.tsx`, `ui/src/main.tsx`; Create `ui/src/styles/apple.css`, `ui/src/app/FitStage.test.tsx`

**Produces:** CSS variables from notes §3 (`--red` … `--claude`, `--label`, `--label2`, `--label3`, `--sep`, `--fill2`, `--bg1`, `--bg2`, `--bg3`, `--sf`, `--sfr`, `--mono`); `#wall` element; `apple.css` imported after `app.css`.

- [ ] **Step 1: Failing test**

```tsx
test('stage has a wallpaper element behind the content', () => {
  renderScreen(<Fit><span /></Fit>)
  expect(document.querySelector('#pad > #wall:first-child')).toBeTruthy()
})
```

- [ ] **Step 2:** `npm --prefix ui test -- FitStage` → FAIL.
- [ ] **Step 3:** Add `<div id="wall" aria-hidden="true" />` as the first child of `#pad`. Add the tokens (keep existing names). In `apple.css`: the wallpaper gradient (notes §3), restyled `.w` cards (`--bg1`, radius 24, widget shadow), capsule buttons, type scale, `font-variant-numeric: tabular-nums`, and the night rule `.night #wall,.night section,.night nav,.night #mini,.night #media,.night #ap,.night #etools,.night #gal{filter:grayscale(1) sepia(1) hue-rotate(-50deg) saturate(7) brightness(.6)}`. Nothing in the app sets `.night` today; do not add a toggle.
- [ ] **Step 4:** `npm --prefix ui test` → all pass.
- [ ] **Step 5:** Commit `feat(ui): add Apple design tokens and wallpaper`.

### Task 2: Widget frame, size helper, gauge

**Files:** Modify `ui/src/screens/home/Frame.tsx`, `home.css`; Create `ui/src/widgets/shared/{size.ts,Gauge.tsx,shared.css,shared.test.tsx}`; Test `ui/src/screens/home/home.test.tsx`

**Produces:** `sizeOf`, `Gauge` (above). Frame markup `div.w.h[data-k][data-n][data-w][data-h] > div.face > Component`, then `.rm`, `.rz`.

- [ ] **Step 1: Failing tests**

```tsx
test.each([[[0,0,1,1],'s'],[[0,0,2,1],'m'],[[0,0,3,1],'w'],[[0,0,6,1],'w'],[[0,0,1,2],'t'],[[0,0,2,2],'l'],[[0,0,3,2],'xl'],[[0,0,6,4],'xl']])('sizeOf(%j)=%s', (r, s) => expect(sizeOf(r as Rect)).toBe(s))
test('gauge with no value draws only the track', () => {
  const { container } = render(<Gauge pct={null} color="red" />)
  expect(container.querySelectorAll('circle')).toHaveLength(1)
})
test('gauge clamps to 0..100', () => {
  const { container } = render(<Gauge pct={140} color="red" />)
  expect(container.querySelector('.gauge')!.getAttribute('data-pct')).toBe('100')
})
// home.test.tsx
test('frames carry their span and wrap the widget in a face', () => {
  renderScreen(<Home />)
  const clock = document.querySelector<HTMLElement>('[data-k=clock]')!
  expect([clock.dataset.w, clock.dataset.h]).toEqual(['3', '2'])
  expect(clock.querySelector(':scope > .face')).toBeTruthy()
})
```

- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement. CSS: the frame keeps `overflow:visible` and no padding or background (the − badge sits outside it); `.face` owns radius 24, background, shadow, `overflow:hidden`, 16 px inset and `container-type:size`. Jiggle animates `.face`, never the frame (the frame's inline `translate` moves it while dragging).
- [ ] **Step 4:** `npm --prefix ui test` → pass.
- [ ] **Step 5:** Commit `feat(ui): widget frame, size helper and gauge`.

### Task 3: Widget loading, permission and unavailable states

**Files:** Modify `ui/src/components/StatusGate.tsx`, `StatusGate.test.tsx`, `PermissionPrompt.tsx` (class names only), `shared.css`

**Produces:** `StatusGate` gains `variant?: 'widget'` and `unavailable?: (message: string) => ReactNode`. Without `variant`, markup is unchanged.

- [ ] **Step 1: Failing tests**

```tsx
test('widget loading is a skeleton with no digits', () => {
  renderScreen(<StatusGate variant="widget" label="Battery" slice={{ ...base, status: 'loading' } as SliceState<'power'>}>{() => 'X'}</StatusGate>)
  const el = screen.getByTestId('gate-loading')
  expect(el.className).toContain('skel')
  expect(el.textContent).not.toMatch(/\d/)
})
test('widget unavailable names the widget and shows the reason', () => {
  renderScreen(<StatusGate variant="widget" label="Battery" slice={{ ...base, status: 'unavailable', message: 'Offline' } as SliceState<'power'>}>{() => 'X'}</StatusGate>)
  expect(screen.getByText('Battery')).toBeTruthy()
  expect(screen.getByText('Offline')).toBeTruthy()
})
test('a custom unavailable body replaces the default', () => {
  renderScreen(<StatusGate variant="widget" unavailable={(m) => <p>--° {m}</p>} slice={{ ...base, status: 'error', message: 'Offline' } as SliceState<'weather'>}>{() => 'X'}</StatusGate>)
  expect(screen.getByText('--° Offline')).toBeTruthy()
})
```

- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement. Permission state keeps its copy and buttons; add a lock glyph with CSS.
- [ ] **Step 4:** `npm --prefix ui test` → pass, including the existing StatusGate and PermissionPrompt tests.
- [ ] **Step 5:** Commit `feat(ui): widget states`.

### Task 4: Sidebar and mini player

**Files:** Modify `ui/src/app/Nav.tsx` (only if CSS is not enough), `ui/src/components/media/{MiniBar.tsx,shared.ts*,media.css}`, `apple.css`; Create `ui/src/components/media/icons.tsx`; Test `media.test.tsx`

**Produces:** `useNowSec(enabled: boolean, ms = 250)`; `MediaIcon({ name: 'prev'|'play'|'pause'|'next'|'shuffle'|'repeat'|'chevron' })`.

- [ ] **Step 1: Failing tests** (use the file's existing render helpers)

```tsx
test('mini player shows progress only when position and length are known', () => {
  // media {state:'paused', title:'T', elapsed:50, duration:200}
  expect(document.querySelector<HTMLElement>('#mini .prog i')!.style.width).toBe('25%')
})
test('mini player has no progress line without a duration', () => {
  // media {state:'playing', title:'T'}
  expect(document.querySelector('#mini .prog')).toBeNull()
})
```

- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement: SVG transport icons (play when paused, pause when playing; `aria-label`s unchanged), 3 px progress line via `useNowSec(m.state === 'playing', 1000)`. Style sidebar pill and mini player per notes §7.
- [ ] **Step 4:** `npm --prefix ui test` and `npm --prefix ui run build` → pass.
- [ ] **Step 5:** Screenshot check: `node scripts/mock-server.mjs --scenario=default --port=47899`, capture Home at 1152×792 with headless Brave (script: `/private/tmp/claude-501/s/807491385400/scratchpad/shot.mjs <outDir> http://localhost:47899/ home:-`), compare with mockup `#a!`. Stop the server you started.
- [ ] **Step 6:** Commit `feat(ui): sidebar and mini player`.

---

# Stage 2: Weather and Clock

### Task 5: Weather contract, Swift types, mock times

**Files:** Modify `contracts/schema/slices/weather.json`, `contracts/fixtures/slices/weather/ok.json`, `ui/src/contract/{types.ts,fixtures.ts}` (generated), `Sources/LedgeProto/Slices.swift` (WeatherSlice), `scripts/mock-server.mjs`

**Produces:**
```swift
public struct WeatherHour: Codable, Sendable, Equatable { var time: Int; var tempC, tempF: Double; var code: Int; var isDay: Bool }
public struct WeatherDay: Codable, Sendable, Equatable { var day: Int; var hiC, hiF, loC, loF: Double; var code: Int }
// WeatherSlice gains, all optional and defaulting to nil in init:
// hiC, hiF, loC, loF: Double?; isDay: Bool?; sunrise, sunset, utcOffsetSec: Int?; hourly: [WeatherHour]?; daily: [WeatherDay]?
```
TS: the same optional fields on `WeatherSlice`, with `$defs` titled `WeatherHour` and `WeatherDay`.

- [ ] **Step 1:** Add the forecast to `ok.json`: `hiC 15.6, hiF 60.1, loC 8.2, loF 46.8, isDay true, utcOffsetSec 3600, sunrise 1795677600, sunset 1795707000`; 12 `hourly` entries at `1795698000 + n*3600`; 5 `daily` entries at `1795647600 + n*86400`. Keep existing values.
- [ ] **Step 2:** `npm run contract:check` → FAIL (additional properties).
- [ ] **Step 3:** Extend the schema (new properties not in `required`; item objects `additionalProperties:false` with all their fields required; `hourly maxItems 12`, `daily maxItems 5`). Run `npm run contract:types`. Add the Swift types. In `mock-server.mjs`, after loading, shift weather times to now: `fetchedAt` and `hourly[].time` by whole hours, `sunrise`, `sunset` and `daily[].day` by whole days.
- [ ] **Step 4:** `npm run contract:check && npm run contract:selftest && swift test --filter FixtureRoundTrip` → pass.
- [ ] **Step 5:** Commit `feat(contract): optional weather forecast fields`.

### Task 6: Fetch and parse the forecast

**Files:** Modify `Sources/LedgeSystem/{WeatherParsing.swift,WeatherService.swift}`, `Tests/LedgeSystemTests/{WeatherServiceTests.swift,WeatherServiceFakes.swift}`

**Produces:** `WeatherParser.parse(_:) throws -> WeatherReading`, where `WeatherReading` has `tempC: Double`, `code: Int`, `isDay: Bool?`, `hiC, loC: Double?`, `sunrise, sunset, utcOffsetSec: Int?`, `hourly: [WeatherReading.Hour]` (`time, tempC, code, isDay`), `daily: [WeatherReading.Day]` (`day, hiC, loC, code`).

- [ ] **Step 1: Failing tests.** Change `testURLBuilder` to expect exactly:

`https://api.open-meteo.com/v1/forecast?latitude=37.7749&longitude=-122.4194&current=temperature_2m,weather_code,is_day&hourly=temperature_2m,weather_code,is_day&daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset&timezone=auto&timeformat=unixtime&forecast_hours=12&forecast_days=5`

Add fixture `forecast` (`utc_offset_seconds: -18000`; `current` with `is_day: 1`; `hourly` of three entries at 1000, 4600, 8200 with `temperature_2m: [10.0, null, 12.0]`, `weather_code: [0,1,2]`, `is_day: [1,1,0]`; `daily` with `time:[0,86400]`, `weather_code:[3,61]`, `temperature_2m_max:[15.0,16.0]`, `temperature_2m_min:[5.0]` (short on purpose), `sunrise:[100,86500]`, `sunset:[200,86600]`), and:

```swift
@Test func testParsesForecastDroppingIncompleteEntries() throws {
    let r = try WeatherParser.parse(WeatherFixtures.forecast)
    #expect(r.hourly.map(\.time) == [1000, 8200])
    #expect(r.hourly.last?.isDay == false)
    #expect(r.daily.count == 1)            // shortest array wins
    #expect(r.hiC == 15.0 && r.loC == 5.0)
    #expect(r.sunrise == 100 && r.sunset == 200)
    #expect(r.utcOffsetSec == -18000)
    #expect(r.isDay == true)
}
@Test func testCurrentOnlyResponseHasNoForecast() throws {
    let r = try WeatherParser.parse(WeatherFixtures.overcast)
    #expect(r.hiC == nil && r.hourly.isEmpty && r.daily.isEmpty)
}
@Test func testMalformedForecastKeepsCurrent() throws {
    let r = try WeatherParser.parse(Data(#"{"current":{"temperature_2m":3,"weather_code":0},"hourly":"nope","daily":{"time":null}}"#.utf8))
    #expect(r.tempC == 3 && r.hourly.isEmpty && r.daily.isEmpty)
}
@Test func testServicePublishesForecastInBothUnits() async throws { /* serve forecast; slice.hiF == 59.0, hourly?[0].tempF == 50.0; with `overcast`, slice.hourly == nil && slice.hiC == nil */ }
```

- [ ] **Step 2:** `swift test --filter WeatherService` → FAIL.
- [ ] **Step 3:** Implement. Each forecast section decodes independently with `try?`; an index with any null or missing value is skipped. The service converts with the existing `fahrenheit(_:)` and publishes empty arrays as `nil`.
- [ ] **Step 4:** `swift test --filter WeatherService` → pass.
- [ ] **Step 5:** Commit `feat(weather): fetch hourly and daily forecast`.

### Task 7: Weather logic and icons

**Files:** Create `ui/src/widgets/weather/{logic.ts,logic.test.ts,icons.tsx}`

**Produces:**
```ts
export type SkyPhase = 'day' | 'night' | 'dawn' | 'dusk'
export function skyPhase(code: number, isDay: boolean | undefined, now: number, sunrise?: number, sunset?: number): SkyPhase
export function skyGradient(code: number, phase: SkyPhase): string          // CSS linear-gradient, table in notes §5
export type IconName = 'sun'|'moon'|'cloud'|'suncloud'|'mooncloud'|'rain'|'drizzle'|'snow'|'bolt'|'fog'|'sunset'|'sunrise'
export function iconFor(code: number, isDay: boolean): IconName
export function fmtHour(epoch: number, utcOffsetSec: number): string        // "17"
export function fmtCityClock(epoch: number, utcOffsetSec: number): string   // "16:29"
export function weekdayShort(epoch: number, utcOffsetSec: number): string   // "Thu"
export type Slot = { key: number; label: string; icon: IconName; temp: number | null; kind: 'now' | 'hour' | 'sunset' | 'sunrise' }
export function stripSlots(d: WeatherSlice, units: 'C' | 'F', now: number, count: number): Slot[]
export function rangeBar(lo: number, hi: number, min: number, max: number): { left: number; width: number }  // percentages
export function WeatherIcon(p: { name: IconName; className?: string }): JSX.Element  // icons.tsx; SVG paths from the mockup's <symbol id="w-*">
```

- [ ] **Step 1: Failing tests**

```ts
const T = 1795698000 // 13:00 UTC
test('labels use the city offset, not the device zone', () => {
  expect(fmtHour(T, 3600)).toBe('14'); expect(fmtHour(T, -18000)).toBe('08')
  expect(fmtCityClock(T + 1740, -18000)).toBe('08:29')
  expect(weekdayShort(1795651200 + 82800, 7200)).toBe('Fri')  // Thu 23:00 UTC is Fri in UTC+2
})
test('dusk only near sunset with clear-ish sky', () => {
  expect(skyPhase(0, true, 10_000 - 1800, 0, 10_000)).toBe('dusk')
  expect(skyPhase(3, true, 10_000 - 1800, 0, 10_000)).toBe('night')
  expect(skyPhase(0, true, 50_000 + 1800, 50_000, 90_000)).toBe('dawn')
  expect(skyPhase(0, false, 200_000, 0, 10_000)).toBe('night')
  expect(skyPhase(0, undefined, 200_000)).toBe('day')
})
test('icons by code and daylight', () => {
  expect([iconFor(0,true), iconFor(0,false), iconFor(2,false), iconFor(3,true), iconFor(45,true), iconFor(53,true), iconFor(81,true), iconFor(75,true), iconFor(95,true), iconFor(1234,true)])
    .toEqual(['sun','moon','mooncloud','cloud','fog','drizzle','rain','snow','bolt','cloud'])
})
const base = { tempC: 5, tempF: 41, code: 2, condition: 'Partly cloudy', city: 'X', fetchedAt: T, utcOffsetSec: 0, isDay: true }
const hour = (n: number) => ({ time: T + n * 3600, tempC: n, tempF: 30 + n, code: 0, isDay: true })
test('strip starts with Now and skips past hours', () => {
  const s = stripSlots({ ...base, hourly: [hour(-1), hour(1), hour(2)] }, 'F', T + 60, 6)
  expect(s.map((x) => [x.label, x.temp])).toEqual([['Now', 41], ['14', 31], ['15', 32]])
})
test('sunset is inserted in time order and counts toward the limit', () => {
  const s = stripSlots({ ...base, hourly: [hour(1), hour(2)], sunset: T + 5400 }, 'C', T, 4)
  expect(s.map((x) => x.kind)).toEqual(['now', 'hour', 'sunset', 'hour'])
  expect(s[2]!.temp).toBeNull()
})
test('no future hours means no strip', () => {
  expect(stripSlots(base, 'F', T, 6)).toEqual([])
  expect(stripSlots({ ...base, hourly: [hour(-3)] }, 'F', T, 6)).toEqual([])
})
test('range bar', () => {
  expect(rangeBar(2, 6, 0, 10)).toEqual({ left: 20, width: 40 })
  expect(rangeBar(5, 5, 5, 5)).toEqual({ left: 0, width: 100 })
})
```

- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement. City time is `new Date((epoch + utcOffsetSec) * 1000)` read with `getUTC*`. With no `utcOffsetSec`, use the device offset.
- [ ] **Step 4:** Run → pass.
- [ ] **Step 5:** Commit `feat(ui): weather sky, icon and forecast logic`.

### Task 8: Weather widget

**Files:** Rewrite `ui/src/widgets/weather/index.tsx`; Create `weather.css`; Modify `weather.test.tsx`

**Consumes:** Task 7, `sizeOf`, `StatusGate variant="widget"`.

Content by size: `s` city, temp, icon, condition, H/L · `m` header + 6-slot strip · `w` header with sunset time + 8-slot strip · `t` header + 4 day rows · `l`, `xl` header + 6-slot strip + 5 day rows (`xl` side by side). The sky gradient is the root element's background and fills the face. Unavailable: `--°`, the message, and "Updated HH:MM" when old data exists.

- [ ] **Step 1: Failing tests** (keep the three existing ones)

```tsx
const rich = fx('weather').data as WeatherSlice   // forecast fixture
const at = rich.fetchedAt
const render = (rect: Rect, data: unknown = rich) => renderScreen(<Component rect={rect} />, { slices: { weather: env(data), settings: env({ units: 'C' }) }, now: at })
test('1x1 has no strip or day rows', () => { render([0,0,1,1]); expect(document.querySelector('.wx-strip')).toBeNull(); expect(document.querySelector('.wx-days')).toBeNull(); expect(screen.getByText(rich.city)).toBeTruthy() })
test('2x1 shows high/low and six slots', () => { render([0,0,2,1]); expect(screen.getByText('H:16° L:8°')).toBeTruthy(); expect(document.querySelectorAll('.wx-slot')).toHaveLength(6) })
test('3x2 shows strip and five days', () => { render([0,0,3,2]); expect(document.querySelectorAll('.wx-day')).toHaveLength(5) })
test('current values only: no strip, no H/L, no zeros', () => { render([0,0,3,2], weather); expect(document.querySelector('.wx-strip')).toBeNull(); expect(document.querySelector('.wx-days')).toBeNull(); expect(document.body.textContent).not.toMatch(/H:|(^|\D)0°/) })
test('unavailable shows dashes and the reason', () => { renderScreen(<Component />, { slices: { weather: env(undefined, 'unavailable', 'Offline') } }); expect(screen.getByText('--°')).toBeTruthy(); expect(screen.getByText('Offline')).toBeTruthy() })
```

- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement. Re-render each minute so past hours drop off.
- [ ] **Step 4:** `npm --prefix ui test` → pass.
- [ ] **Step 5:** Commit `feat(ui): Apple-style weather widget`.

### Task 9: Clock widget

**Files:** Rewrite `ui/src/widgets/clock/index.tsx`; Create `Dial.tsx`, `clock.css`; Modify `clock.test.tsx`

**Produces:** `handAngles(d: Date): { hour: number; minute: number; second: number }` (degrees), `Dial({ date })`.

Layouts per notes §6: dial plus digital time, weekday and date; `l` stacks them.

- [ ] **Step 1: Failing tests** (keep `clock.formatsUnpaddedHour`)

```tsx
test('hand angles', () => {
  expect(handAngles(new Date(2027,0,1,3,0,0))).toEqual({ hour: 90, minute: 0, second: 0 })
  expect(handAngles(new Date(2027,0,1,21,5,30))).toEqual({ hour: 272.5, minute: 33, second: 180 })
})
test('shows dial, weekday and date', () => {
  vi.useFakeTimers({ toFake: ['Date'] }); vi.setSystemTime(new Date(2027,0,15,21,5))
  render(<Component />)
  expect(screen.getByText('21:05')).toBeTruthy(); expect(screen.getByText('Friday')).toBeTruthy(); expect(screen.getByText('15 January')).toBeTruthy()
  expect(document.querySelector('svg.dial')).toBeTruthy()
})
```

- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement. The second hand steps on the existing 1 s tick with no CSS transition.
- [ ] **Step 4:** `npm --prefix ui test`, `npm --prefix ui run build` → pass.
- [ ] **Step 5:** Screenshot Home and compare clock and weather with mockup `#a!` / `#sizes-weather`.
- [ ] **Step 6:** Commit `feat(ui): analog clock widget`.

---

# Stage 3: Other widgets

### Task 10: Up next and Claude widgets

**Files:** Rewrite `ui/src/widgets/{next,claude}/index.tsx`; Create `next.css`, `claude.css`; Modify both tests

**Up next:** weekday + day number column; "Up next · in N min"; title; time as `<span>{fmtClock(start)}</span> – <span>{fmtClock(end)}</span>`; Join if `joinUrl`. Later events (timed, starting after `next`, excluding it): `w` 2, `l` 3, `xl` 3 plus an all-day chip. Empty: "No more events today".

**Claude:** gauge in `--claude` with `{pct}` or `—` and caption "5-hour limit", live only while `now < resetsAt`; headline "All quiet", "1 needs you" or "N need you"; sub-line "Resets HH:MM · weekly N%" (omit parts that are missing; "not reported" if both are). Session rows (dot, project, status text from `CHIP`): `w` 3, `l` 4, `xl` 5, needs-you first. `xl` adds an inner weekly ring and the first session's activity.

- [ ] **Step 1: Failing tests.** Existing Up next tests stay unchanged. Add:

```tsx
test('wide layout lists later events, not the next one again', () => { /* next=Standup@+600, today=[Standup, Review@+3600, Gym@+7200, Late@+9000], rect [0,0,3,1] */ expect(screen.getAllByText('Standup')).toHaveLength(1); expect(screen.getByText('Review')).toBeTruthy(); expect(screen.getByText('Gym')).toBeTruthy(); expect(screen.queryByText('Late')).toBeNull() })
```
Claude: replace `2 waiting` with `2 need you`; replace the two limit assertions with `getByText('—')` + `getByText('5-hour limit')`, and `getByText('38%')`. Add:
```tsx
test('an expired window shows a dash, not the old percent', () => { /* resetsAt: NOW - 1 */ expect(screen.queryByText('38%')).toBeNull(); expect(screen.getByText('—')).toBeTruthy() })
test('wide layout lists sessions with status words', () => { /* rect [0,0,3,1] */ expect(screen.getAllByText('Needs you')).toHaveLength(2); expect(screen.getByText('Working')).toBeTruthy() })
```

- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** `npm --prefix ui test` → pass.
- [ ] **Step 5:** Commit `feat(ui): Up next and Claude widgets`.

### Task 11: Tasks and Focus widgets, with controls

**Files:** Create `ui/src/lib/useReminderToggle.ts`; Modify `ui/src/screens/day/Tasks.tsx` (use the hook); Rewrite `ui/src/widgets/{tasks,focus}/index.tsx`; Create `tasks.css`, `focus.css`; Modify both tests, `home.test.tsx`

**Produces:** `useReminderToggle(): { isDone(r: ReminderItem): boolean; toggle(r: ReminderItem): Promise<void> }` — optimistic, rolls back when `reminders.toggle` fails.

**Tasks:** list glyph, `openCount`, "Today", then rows as `<button role="checkbox" aria-checked aria-label={title}>` (circle + title + due time). Open items first. Rows: `s` 2, `m` 3, `w` 4 in two columns, `t` 5, `l` 5, `xl` 10; done items only in `l`/`xl`, dimmed.

**Focus:** orange gauge = remaining ÷ duration; time from `fmtTimer(remainingFrom(t, useNow()))`; status "Ready" (idle), "Ends HH:MM" (running), "Paused", "Done". Buttons labelled "Start"/"Pause" and "Reset" (`timer.start`, `timer.pause`, `timer.reset`) at every size except `s`.

- [ ] **Step 1: Failing tests.** Tasks: `left today` → `Today`; add:

```tsx
const item = { id: 'r1', title: 'Water plants', done: false }
test('tapping a row completes the reminder', async () => {
  const { actCalls } = renderScreen(<Component />, { slices: { reminders: env({ openCount: 1, today: [item] }) } })
  fireEvent.click(screen.getByRole('checkbox', { name: 'Water plants' }))
  expect(screen.getByRole('checkbox', { name: 'Water plants' }).getAttribute('aria-checked')).toBe('true')
  await waitFor(() => expect(actCalls).toEqual([{ name: 'reminders.toggle', params: { id: 'r1', done: true } }]))
})
test('a rejected tick flips back', async () => {
  renderScreen(<Component />, { slices: { reminders: env({ openCount: 1, today: [item] }) }, respond: () => ({ ok: false, error: { code: 'unavailable', message: 'no' } }) })
  fireEvent.click(screen.getByRole('checkbox', { name: 'Water plants' }))
  await waitFor(() => expect(screen.getByRole('checkbox', { name: 'Water plants' }).getAttribute('aria-checked')).toBe('false'))
})
test('view-only disables the rows', () => { /* add appinfo: fx('appinfo','lan-view') */ expect((screen.getByRole('checkbox') as HTMLButtonElement).disabled).toBe(true) })
```
Focus: `remaining` → `` `Ends ${fmtClock(NOW + 600)}` ``; `tap to start` → `Ready`; add:
```tsx
test.each([['idle','Start','timer.start'],['running','Pause','timer.pause'],['paused','Start','timer.start']])('%s: %s sends %s', async (state, label, action) => { /* click getByRole('button',{name:label}); actCalls[0].name === action */ })
test('reset sends timer.reset', async () => { /* … */ })
test('1x1 has no buttons', () => { /* rect [0,0,1,1] */ expect(screen.queryByRole('button')).toBeNull() })
test('view-only disables both buttons', () => { /* every getAllByRole('button') disabled with title 'View-only device' */ })
```
Home:
```tsx
test.each([['checkbox', 'Water plants'], ['button', 'Start']])('pressing a %s inside a widget does not open another screen', async (role, name) => {
  renderScreen(<Home />, { slices: { reminders: /* one item */, timer: fx('timer', 'idle') } })
  const el = await screen.findByRole(role, { name })
  fireEvent.pointerDown(el); fireEvent.pointerUp(window)
  expect(useUi.getState().screen).toBe('home')
})
```

- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** `npm --prefix ui test` → pass, including the unchanged Day tests.
- [ ] **Step 5:** Commit `feat(ui): interactive Tasks and Focus widgets`.

### Task 12: Battery, System, Countdown, Note widgets

**Files:** Rewrite `ui/src/widgets/{battery,system,countdown,note}/index.tsx`; Create their `.css`; Modify `countdown.test.tsx`, `system.test.tsx`

**Battery:** green gauge (red at ≤20 and not charging), `fmtPct(percent)`, and the existing sub-line in an element with class `m`. Existing tests unchanged.

**System:** gauges CPU (green), Mem (orange), Disk (blue), plus Net (purple, `netBarPct`) at `w`/`xl`; net up/down text at `m`; per-core bars at `xl`. Any missing section shows `—`.

**Countdown:** label, big number in its own element, unit "days"/"day"; `0` → "Today"; past or unparseable → "—"; none configured → "—" and "Set a countdown in Settings". `m` and up add a calendar page with the target date.

**Note:** yellow "Note" header above the existing textarea. No edited time (the data has none).

- [ ] **Step 1: Failing tests.** Countdown table becomes `[12, ['12','days']], [1, ['1','day']], [0, ['Today']], [-1, ['—']]`, plus no-countdown → "Set a countdown in Settings". System add: `test('missing sections show dashes', …)` with only `cpu` at rect `[0,0,3,1]`: three `—`, `34%`, and no `0%`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** `npm --prefix ui test` → pass.
- [ ] **Step 5:** Commit `feat(ui): Battery, System, Countdown and Note widgets`.

### Task 13: New default layout

**Files:** Modify `ui/src/lib/grid/engine.ts`, `engine.test.ts`, `ui/src/widgets/{system,countdown}/index.tsx` (`defaultRect`)

- [ ] **Step 1:** In `engine.test.ts`, copy today's seven-widget `DEF` into a local `GEO` constant and use it in the geometry tests (`firstFreeSpot`, `moveOrSwap`, `resize`). Add:

```ts
test('default layout fills the grid', () => {
  expect(DEF.system).toEqual([2, 3, 2, 1]); expect(DEF.countdown).toEqual([4, 3, 2, 1])
  expect(firstFreeSpot(DEF, 1, 1)).toBeNull()
})
test('a saved layout is not given the new widgets', () => {
  expect(validateLayout({ version: 1, placed: GEO }, KNOWN)).toEqual(GEO)
})
```

- [ ] **Step 2:** Run → FAIL. **Step 3:** Add both to `DEF`; set the two `defaultRect`s to match. **Step 4:** `npm --prefix ui test`, `npm --prefix ui run build` → pass.
- [ ] **Step 5:** Screenshot Home with the `default` and `denied` scenarios; compare with `#a!`, `#sizes`, `#states`.
- [ ] **Step 6:** Commit `feat(ui): add System and Countdown to the default Home`.

---

# Stage 4: Screens

Each task: restyle to its mockup view, keep every control and value, keep that screen's existing tests passing unchanged, then screenshot beside the mockup.

### Task 14: Claude and Dev screens

**Files:** Modify `ui/src/screens/claude/{claude.css,LimitCard.tsx,SessionCard.tsx,PromptStrip.tsx,index.tsx}`, `ui/src/screens/dev/{Stats.tsx,Procs.tsx,Servers.tsx,Repos.tsx}`; Create `dev/dev.css`

- [ ] Claude per `#claude` and notes §7: limit card with ring and a count summary ("1 needs you · 2 working · 1 done"), three-column cards, status chip, selected blue ring. Cards size to content and the grid scrolls, so the second row is never clipped.
- [ ] Add a failing test first for the summary: sessions with statuses `needsYou, working, working, done` → `getByText('1 needs you · 2 working · 1 done')`. Zero counts are left out.
- [ ] Dev per `#dev`: stat tiles use `Gauge` (no gauge when the value is missing), inset lists that scroll, server buttons in an equal four-column row.
- [ ] `npm --prefix ui test` → pass; screenshot both. Commit `feat(ui): restyle Claude and Dev screens`.

### Task 15: Mac screen

**Files:** Modify `ui/src/screens/mac/{mac.css,Tiles.tsx,VSlider.tsx,WindowMap.tsx,Dock.tsx,Actions.tsx}`

- [ ] Per `#mac`: segmented control, Control Center tiles (round glyph, name), tall fill sliders with the glyph at the bottom, windows with traffic-light title bars, snap buttons with layout glyphs (keep each button's accessible name), dock, action capsules. The camera tile's text content stays exactly "Camera in use" / "Camera idle".
- [ ] `npm --prefix ui test` → pass; screenshot. Commit `feat(ui): restyle Mac screen`.

### Task 16: Day screen

**Files:** Create `ui/src/screens/day/{dayLayout.ts,dayLayout.test.ts,day.css}`; Modify `Schedule.tsx`, `Tasks.tsx`, `FocusTimer.tsx`, `index.tsx`

**Produces:** `dayBlocks(events: CalendarEvent[], hourPx: number): { startHour: number; endHour: number; blocks: { event: CalendarEvent; top: number; height: number; lane: number; lanes: number }[] }` — timed events only; `height` at least 44.

- [ ] **Step 1: Failing tests**

```ts
const at = (h: number, m = 0) => new Date(2027, 0, 15, h, m).getTime() / 1000
const ev = (id: string, s: number, e: number, allDay = false) => ({ id, title: id, start: s, end: e, allDay })
test('overlapping events share the width', () => {
  const { blocks } = dayBlocks([ev('a', at(10), at(11)), ev('b', at(10, 30), at(11, 30)), ev('c', at(13), at(14))], 60)
  expect(blocks.map((b) => [b.event.id, b.lane, b.lanes])).toEqual([['a',0,2],['b',1,2],['c',0,1]])
})
test('short events stay tappable and do not cover the next one', () => {
  const { blocks } = dayBlocks([ev('a', at(10), at(10, 5)), ev('b', at(10, 15), at(11))], 60)
  expect(blocks[0]!.height).toBe(44); expect(blocks[0]!.lanes).toBe(2)
})
test('all-day events are not placed on the hour grid', () => {
  expect(dayBlocks([ev('x', at(0), at(23), true)], 60).blocks).toEqual([])
})
```

- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. Overlap is measured on rendered heights.
- [ ] **Step 4:** Schedule per `#day`: all-day chip, hour grid, event blocks (class `r`, start time in its own element, past ones keep inline `opacity: 0.5`), red now-line, "Show earlier (N)". Tasks keep `input type=checkbox`, styled as circles. Focus timer becomes a thin orange ring with round buttons.
- [ ] **Step 5:** `npm --prefix ui test` → pass; screenshot. Commit `feat(ui): calendar day view and restyled Day screen`.

### Task 17: Media sheet and approval alert

**Files:** Create `ui/src/components/media/{tint.ts,tint.test.ts}`; Modify `Sheet.tsx`, `media.css`, `ui/src/components/approval/{ApprovalModal.tsx,approval.css}`

**Produces:** `tintFrom(rgba: Uint8ClampedArray): [string, string] | null` (top and bottom colour, darkened so white text reads); `useArtworkTint(url: string | undefined): [string, string] | null`.

- [ ] **Step 1: Failing tests**

```ts
test('no opaque pixels means no tint', () => { expect(tintFrom(new Uint8ClampedArray(16))).toBeNull(); expect(tintFrom(new Uint8ClampedArray(0))).toBeNull() })
test('white art is darkened', () => { const [top] = tintFrom(new Uint8ClampedArray(16).fill(255))!; const [r] = top.match(/\d+/g)!.map(Number); expect(r).toBeLessThanOrEqual(130) })
```

- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement with an 8×8 canvas, once per artwork URL; any error falls back to `#2c2c2e`.
- [ ] **Step 4:** Sheet per `#media` (icons from Task 4; Close stays a button named "Close"; selected output filled white with ✓ via CSS). Approval per `#approval`: 640 px card, countdown ring beside the existing sentence, 58 px buttons; all text and the risk warning unchanged.
- [ ] **Step 5:** `npm --prefix ui test` → pass; screenshot both. Commit `feat(ui): restyle media sheet and approval alert`.

### Task 18: Edit mode, gallery, final checks, handoff

**Files:** Modify `ui/src/screens/home/{Gallery.tsx,index.tsx,home.css,home.test.tsx}`, `apple.css`, `docs/HANDOFF.md`

**Produces:** `Gallery` gains `mods: Record<string, WidgetModule>`.

- [ ] **Step 1: Failing test**

```tsx
test('gallery shows a preview that is hidden from assistive tech beside each Add button', async () => {
  renderScreen(<Home />)
  fireEvent.click(screen.getByRole('button', { name: 'Edit Home' }))
  fireEvent.click(screen.getByRole('button', { name: 'Remove Weather' }))
  fireEvent.click(screen.getByRole('button', { name: 'Add widget' }))
  const gal = document.getElementById('gal')!
  await waitFor(() => expect(gal.querySelector('.gprev[aria-hidden="true"]')).toBeTruthy())
  expect(within(gal).getByRole('button', { name: 'Weather' })).toBeTruthy()
})
```

- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement per `#edit`: dot grid, jiggle, − badge (28 px glyph, 44 px hit area), resize arc, green drop ghost, gallery cards (preview is `inert`, rendered only while open; the button is a sibling with `aria-label={name}`).
- [ ] **Step 4:** Check Canvas, Settings and Pair pick up the new cards and buttons without clipping; fix in `apple.css`.
- [ ] **Step 5:** Run `swift test`, `npm --prefix ui test`, `npm --prefix ui run build`, `npm run contract:check`, `npm run contract:selftest` → all pass.
- [ ] **Step 6:** Screenshot Home at 1152×792, 1920×1080 and 1366×1024, plus every screen; fix clipping or empty tiles.
- [ ] **Step 7:** In `docs/HANDOFF.md` record: the mockups replace the wireframe as the visual reference and the 2% pixel gate is retired; the weather slice moved past `contract-v1`; `.night` styles exist but nothing turns night mode on.
- [ ] **Step 8:** Commit `feat(ui): edit mode, gallery and handoff notes`.
- [ ] **Step 9:** Ask the owner to look at it in the real app (`scripts/build-app.sh`; the owner opens it). The work is not done until they have seen it.
