# Apple-style widgets: design

Date: 2026-12-09. Status: approved by the owner on 2026-12-09.

## Intent

The owner wants Ledge's widgets, "like the time and the weather and most all elements", to look like Apple's widgets. Today almost every widget is the same grey card with a label, one number and a caption, and large tiles are mostly empty.

The owner reviewed three mocked-up directions and chose **A: iOS home-screen widgets**. They also chose to add a weather forecast rather than restyle the current reading only.

Visual reference, both in `docs/design/apple-widgets/`:
- `mockups.html`: views `#a`, `#sizes`, `#screens`, `#states`, `#edit`, `#media`, `#approval`. Ignore directions B and C.
- `design-notes.md`: tokens (§3), weather fields (§4), sky and icon table (§5), per-size layout rules (§6), screens and states (§7), data limits (§8).

Where this document and those two disagree, this document wins.

## Goals

1. Every Home widget has its own Apple-app face and a considered layout at every size it supports.
2. The weather widget shows city, temperature, condition, today's high and low, an hourly strip, and daily rows at large sizes.
3. The rest of the UI matches: wallpaper, sidebar, mini player, media sheet, Claude, Mac, Day and Dev screens, approval modal, edit mode, and the loading, permission and unavailable states.

## Non-goals

- No new data beyond the weather forecast. No calendar colours, per-device batteries, rain chance, wind or UV.
- No native SwiftUI or WidgetKit widgets.
- No layout redesign of Canvas, Settings or Pair. They were not mocked; they only pick up the shared tokens (cards, buttons, radii, type).
- No light mode.

## Anti-goals

The work has failed if any of these happen, even if it looks like the mockups:
- Missing data shows as `0`, `0%` or `0°`.
- A control or value that exists today disappears.
- The always-on iPad gets continuous animation or blur in the widget layer.
- Night mode becomes unreadable.

## Approaches considered

### Look (owner's decision)

| Direction | Trade-off |
|---|---|
| **A: iOS widgets (chosen)** | Each widget looks like its Apple app. Cheap to draw and holds up in night mode. Most layouts to maintain. |
| B: StandBy | Best from across a room. Weak edit mode, tap targets and lists. |
| C: Glass | Prettiest. Needs blur, weakest contrast, flattens in night mode. |

### Implementation (builder-side call)

| Approach | Trade-off |
|---|---|
| **New stylesheets over the wireframe CSS, widget components rewritten (chosen)** | `wireframe.css` and its parity test stay untouched. Some old rules need overriding. |
| Rewrite `wireframe.css` in place | Cleaner, but breaks the parity test and touches every screen at once. |
| Third-party component library | New dependency that still would not look like Apple's widgets. |

## Decisions

| Topic | Decision | Source |
|---|---|---|
| Direction | A | Owner |
| Weather forecast | Add it; the frozen contract is reopened for the weather slice only | Owner |
| Time format | Stay 24-hour. The mockups' "4:12 PM" and "5PM" become "16:12" and "17" | Proposed to owner, who did not ask to switch |
| Temperature units | Follow `settings.units` | Existing behaviour |
| Default Home layout | Add System at `[2,3,2,1]` and Countdown at `[4,3,2,1]`. Saved layouts are not changed | Proposed to owner |
| New Home controls | Focus gets start, pause and reset. Tasks rows get tappable round checkboxes. Both use existing actions (`timer.*`, `reminders.toggle`) | From the mockups; approved by owner |
| Night filter | Extend it to `#media`, `#ap`, `#etools`, `#gal`, which stay full colour today | Builder-side call |
| Media sheet tint | Sampled from the artwork in the browser, falling back to `#2c2c2e`. No contract change | Builder-side call |

## Weather data

Same host (`api.open-meteo.com`), same refresh schedule, one request:

```
/v1/forecast?latitude=…&longitude=…
  &current=temperature_2m,weather_code,is_day
  &hourly=temperature_2m,weather_code,is_day
  &daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset
  &timezone=auto&timeformat=unixtime&forecast_hours=12&forecast_days=5
```

New fields on the weather slice, **all optional**:

| Field | Type |
|---|---|
| `hiC`, `hiF`, `loC`, `loF` | number, today |
| `isDay` | boolean |
| `sunrise`, `sunset` | unix seconds, today |
| `utcOffsetSec` | integer, so hour and day labels show the city's local time |
| `hourly[]` | `{ time, tempC, tempF, code, isDay }`, up to 12 |
| `daily[]` | `{ day, hiC, hiF, loC, loF, code }`, up to 5 |

- Current temperature and code stay required. A response with them but without forecast data still publishes `ok`; the widget drops the parts it lacks.
- A null entry inside an hourly or daily array drops that entry. It never becomes zero.
- The UI shows only hours after now, so a stale fetch never shows past hours.

Files that change together (the schema has `additionalProperties: false`):
`contracts/schema/slices/weather.json`, `contracts/fixtures/slices/weather/ok.json`, the generated TS types (`npm run contract:types`), `Sources/LedgeProto/Slices.swift`, `Sources/LedgeSystem/WeatherParsing.swift`, `Sources/LedgeSystem/WeatherService.swift`, `Tests/LedgeSystemTests/WeatherService*.swift` (one test asserts the exact URL).

## UI structure

- New stylesheets load after `app.css`. `wireframe.css` is not edited.
- Each Home frame gets `data-w` and `data-h` from the grid engine. Layouts are chosen from those, not from aspect-ratio container queries, because the stage stretches with the window (notes §6). Container units scale content inside a layout.
- Shared pieces, each written once: widget frame and face, ring gauge, capsule button, weather icon set (inline SVG), widget states (loading, permission, unavailable).
- No new runtime dependencies, web fonts or remote images.

## Behaviour that must survive

- All data reads go through `StatusGate`. The permission state keeps calling `permissions.request`.
- View-only devices see every new control disabled.
- The Claude widget shows 5-hour usage only while `now < resetsAt`.
- These strings stay in the DOM as written (use CSS `text-transform` for capitals): "5-hour limit", "Resets in", "Weekly limit", "Needs you", "Working", "Done", "Review request", "Allow once", "Deny".
- Long-press edit mode still works: new controls must be real `button` or `input` elements so the frame ignores their presses.
- Touch targets are at least 44 px.
- Widget tests that assert old wording ("left today", "2 waiting", "tap to start") may be updated to the new wording. Their behaviour assertions stay.
- `engine.test.ts` and `layoutMerge.test.ts` depend on the default layout and are updated with it.

## Order of work

Each stage ends with a working app and green tests.

1. **Foundation:** tokens, wallpaper, widget frame, shared pieces, states, sidebar, mini player.
2. **Weather and Clock:** contract, Swift service, both widgets at all sizes.
3. **Other widgets:** Up next, Claude, Tasks, Focus, Battery, System, Countdown, Note, new default layout.
4. **Screens:** Claude, Mac, Day, Dev, media sheet, approval modal, edit mode and gallery, night filter.

## Done means

- `swift test`, `npm --prefix ui test`, `npm --prefix ui run build` and `npm run contract:check` pass.
- Screenshots of the built UI sit beside the matching mockup views and look right by eye: Home, each widget size, each screen, the states, and night mode.
- Home also checked at 16:9 (1920×1080) and 4:3 (1366×1024) window shapes.
- The owner has seen it running in the real app.
- `docs/HANDOFF.md` records that the mockups replace the wireframe as the visual reference (the old 2% pixel gate against the wireframe no longer applies) and that the weather slice moved past `contract-v1`.

## Left to the builder

CSS organisation, component boundaries, exact spacing where the mockup and a real window differ, the artwork sampling method, and layouts for 1×2 sizes beyond what the size sheets show.
