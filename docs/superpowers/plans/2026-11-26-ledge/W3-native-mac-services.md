# W3 — Native Mac Services (N1–N6)

Index: `../2026-11-26-ledge-mac-app.md` (read first: constraints, §1.4 matrix, §3 contract, §3.4 service signature). W0 format applies. All six tasks are **parallel** (disjoint files), each **Depends T0.3** (stub `LedgeService` files exist under `Sources/LedgeMac/`; **replace the stub's internals in your own file(s); never touch `Composition.swift`**). Tasks needing a TCC grant also depend on **S4** (Info.plist keys / entitlements); N5 on **P2**, N2 (lock, brightness) on **P3**.

## W3 conventions (apply to every task below)

1. **T0.3 amendment required (gap 1–2):** `LedgeCore` must export the following; N-tasks never define their own copies.
```swift
public protocol Clock: Sendable { func now() -> Date; func sleep(for seconds: TimeInterval) async throws }   // write `LedgeCore.Clock` (Swift.Clock exists)
public struct SystemClock: Clock {}; public final class ManualClock: Clock { public init(_ start: Date); public func advance(by: TimeInterval) async }  // advance resumes sleepers in order
public protocol CommandRunning: Sendable { func run(_ exe: String, _ args: [String], timeout: TimeInterval) async throws -> (status: Int32, stdout: Data, stderr: Data) }
public enum CommandError: Error { case timedOut, launchFailed(String) }   // ProcessCommandRunner kills the child on timeout
public struct LedgeError: Error { public init(_ code: ErrorCode, _ message: String) }   // codes: notFound invalidState denied unavailable unsupported badRequest internal
```
   plus `Hub.connectedClients: Int { get async }`.
2. **Adapter pattern.** Every OS call sits behind a small protocol in `<Domain>Adapters.swift` (real default) with a fake in `Tests/LedgeMacTests/<Domain>Fakes.swift`. Service `init()` = real; `init(<adapters…>, clock:)` = tests. **Fake type names carry the domain prefix** (`CalendarStoreFake`, `AudioControllerFake`, …) because all N-tasks share one test target.
3. **Lifecycle.** `start(hub:)` first publishes `loading` (`hub.publish(name, status: .loading, message: nil, data: Optional<T>.none)`), spawns tasks and returns before any OS call completes. `stop()` cancels tasks, removes listeners, releases assertions. Re-evaluate permission state on `NSApplication.didBecomeActiveNotification` (user returning from System Settings), not only on timers.
4. **Status rule.** TCC denied → `denied`, message `"<Permission> access denied — enable Ledge in System Settings › Privacy & Security › <Pane>"`; not asked yet / API or hardware absent / not configured → `unavailable` with an actionable message; in flight → `loading`. `ok` always carries data. Never `0`, never empty data standing in for missing data, never `fatalError`/force-unwrap on OS results.
5. **Actions.** Decode `params` with `JSONDecoder`; failure → `LedgeError(.badRequest, …)`; action not mine → return `nil`. Result `Data?` is encoded `{…}` or `nil` for `{ok:true}`.
6. **Tests.** Swift Testing. Real-OS tests are named `testLive…`, gated `@Test(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"))`, restore every changed system state in `defer`, and are the only tests allowed to touch the real OS. Run: `swift test --filter '<Suite>'`; live: `LEDGE_LIVE_TESTS=1 swift test --filter '<Suite>Live'`. Expected tail: `Test run with N tests … passed`.
7. **Privacy.** Never log calendar titles, clipboard text, OCR text or transcripts (log counts and error codes only).
8. **Settings access:** each task reads settings through its own 3-line protocol (`WindowsSettingsReading`, `FocusSettingsReading`) whose default reads `hub.config`; key paths per gap 3.

---

## N1 — CalendarService (calendar + reminders)
**Wave** 3 · **Depends** T0.3, S4 · **Model** sonnet (P0) · **Owns** `Sources/LedgeMac/Calendar*.swift`, `Tests/LedgeMacTests/Calendar*.swift`

**Files — Replace/Create:** `Sources/LedgeMac/CalendarService.swift` (stub → real), `CalendarAdapters.swift` (protocol + `EventKitStoreAdapter`), `CalendarJoinURL.swift`; tests `CalendarServiceTests.swift`, `CalendarJoinURLTests.swift`, `CalendarFakes.swift`, `CalendarLiveTests.swift`.

**Interfaces — Consumes:** `LedgeService`, `Hub.publish`, `CalendarSlice`/`RemindersSlice`, `LedgeCore.Clock`. **Produces:**
```swift
public struct CalEvent: Sendable, Equatable { public var id: String; title: String; start: Date; end: Date; allDay: Bool; url: URL?; location: String?; notes: String?; declined: Bool }
public struct CalReminder: Sendable, Equatable { public var id: String; title: String; due: Date?; completed: Bool; completedAt: Date? }
public enum CalAuth: Sendable { case notDetermined, denied, granted }          // .restricted maps to .denied
public struct CalAuthState: Sendable, Equatable { public var events: CalAuth; reminders: CalAuth }
public protocol EventStoreAdapter: Sendable {
  func authorization() -> CalAuthState
  func requestAccess() async -> CalAuthState                      // requestFullAccessToEvents / requestFullAccessToReminders
  func events(from: Date, to: Date) async throws -> [CalEvent]    // recurring instances expanded by EventKit
  func reminders(dueBefore: Date) async throws -> [CalReminder]   // every incomplete with due < dueBefore (nil due excluded) + completed with completedAt ≥ dueBefore − 26 h; service re-filters to the local day
  func setReminderCompleted(id: String, done: Bool) async throws
  var changes: AsyncStream<Void> { get }                          // EKEventStoreChanged
}
public protocol URLOpening: Sendable { func open(_ url: URL) async -> Bool }   // NSWorkspace.shared.open
public enum JoinURLExtractor { public static func extract(url: URL?, location: String?, notes: String?) -> URL? }
public enum CalendarEventID { public static func make(identifier: String, start: Date) -> String }   // "\(identifier)#\(Int(start.timeIntervalSince1970))": recurring instances share eventIdentifier
public final class CalendarService: LedgeService { public init(); public init(store: EventStoreAdapter, opener: URLOpening, clock: LedgeCore.Clock, calendar: Calendar = .current, activations: AsyncStream<Void>) }
```
**Permission:** Calendars (full access) for `calendar`, Reminders (full access) for `reminders`; the two slices degrade independently. The service never prompts itself; `unavailable "Grant access"` is the UI's cue to call `permissions.request` (I1).

**Rules (decisions):**
- Today = `[startOfDay(now), startOfDay(+1 day))` computed with the injected `calendar` (23 h / 25 h on DST days). Events are fetched for `[todayStart, max(todayEnd, now+12 h))`.
- `today` = non-declined events overlapping the local day, sorted all-day first, then `start`, then `title`.
- `next` = first non-declined, non-all-day event with `end > now` and `start ≤ now+12 h` (in-progress counts; may start after midnight).
- Reminders slice = incomplete with `due ≤ end of today` (overdue included) plus completed whose `due` or `completedAt` is today; `openCount` = incomplete in that list. Slice times are unix seconds (gap 4).
- Refresh on `changes`, on activation, and every 60 s (`clock.sleep`; also catches midnight and a fresh grant).
- `joinUrl` via `JoinURLExtractor`, source order url → location → notes, first match wins. All patterns are case-insensitive, require `https://`, strip trailing `.,;)>"'`:
| kind | regex (host anchored by `//` or `.`) | match | no match |
|---|---|---|---|
| zoom | `https://(?:[\w-]+\.)*zoom\.us/[^\s<>"']+` | `https://zoom.us/j/123456789?pwd=abc`, `https://us02web.zoom.us/j/987654321`, `https://acme.zoom.us/my/jane` | `https://zoom.us/` (no path), `https://notzoom.us/j/1`, `https://zoom.us.evil.com/j/1`, `http://zoom.us/j/1`, `zoom.us/j/1` |
| meet | `https://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}(?:\?[^\s<>"']*)?` | `https://meet.google.com/abc-defg-hij`, `…/abc-defg-hij?authuser=1` | `https://meet.google.com/landing`, `…/abc-defg` |
| teams | `https://teams\.microsoft\.com/l/meetup-join/[^\s<>"']+` and `https://teams\.live\.com/meet/[^\s<>"']+` | `https://teams.microsoft.com/l/meetup-join/19%3ameeting_x%40thread.v2/0?context=%7b%7d`, `https://teams.live.com/meet/9876543210?p=abc` | `https://teams.microsoft.com/l/channel/1` |
| webex | `https://(?:[\w-]+\.)*webex\.com/(?:(?:meet\|join)/[^\s<>"']+\|[^\s/]+/j\.php\?[^\s<>"']+)` | `https://acme.webex.com/meet/jane`, `https://acme.webex.com/acme/j.php?MTID=m123` | `https://www.webex.com/pricing.html` |

- [ ] **Step 1: Failing tests.** `CalendarJoinURLTests`:
  - `testExtractionTable` (every row above, positive and negative)
  - `testSourcePrecedenceUrlThenLocationThenNotes` (url=zoom, notes=meet → zoom; only notes → notes)
  - `testHtmlHrefInNotesExtractsWithoutQuote` (`<a href="https://zoom.us/j/1">` → `https://zoom.us/j/1`)
  - `testTrailingPunctuationStripped` (`…/j/1).` → `…/j/1`)

  `CalendarServiceTests` (fakes `CalendarStoreFake`, `CalendarOpenerFake`, `ManualClock`):
  - `testTodayRangeSpansDSTDays` (America/New_York: 2026-03-08 → exactly 23*3600 s, 2026-11-01 → 25*3600 s, local midnights at both ends)
  - `testAllDayEventNeverBecomesNext` (all-day today + timed in 3 h → next = timed; only all-day → next nil)
  - `testDeclinedEventExcludedFromTodayAndNext`, `testInProgressEventIsNext`, `testEndedEventIsNotNext`
  - `testEventBeyond12hIsNotNext` (start now+12 h+1 s → nil; now+12 h → next); `testNextLooksPastMidnight` (now 20:00, event 06:00 tomorrow → next)
  - `testRecurringInstancesGetDistinctIds`
  - `testRemindersFilterOverdueTodayAndCompletedToday` (overdue incomplete in; due tomorrow out; completed yesterday out; completed today in; `openCount` counts only incomplete)
  - `testReminderToggleRoundTrip` (`reminders.toggle {id:"r1",done:true}` → fake gets `("r1",true)`, republished slice has `done:true`, `openCount` decremented; `done:false` restores both); `testToggleUnknownIdIsNotFound`
  - `testCalendarJoinOpensExtractedUrl` (fake opener receives the zoom URL), `testJoinWithoutLinkIsInvalidState`, `testJoinUnknownEventIsNotFound`
  - `testNotDeterminedPublishesUnavailableGrantAccess` (both slices `unavailable`, message `"Grant access"`)
  - **`testDeniedPublishesDeniedNamingCalendars`** (status `denied`, message contains `Calendars`); `testRemindersDeniedWhileCalendarsGranted` (message contains `Reminders`, calendar slice `ok`)
  - `testStoreChangeTriggersRefresh`, `testSixtySecondTickRefreshesAndPicksUpGrant` (`ManualClock.advance(by: 60)` after the fake flips to granted → `ok`), `testStopCancelsRefreshLoop`
  - `CalendarLiveTests.testLiveAuthorizationMatchesEventKit` (read-only)
  - **Run** `swift test --filter 'CalendarServiceTests|CalendarJoinURLTests'` → FAIL (compile: `cannot find 'EventStoreAdapter'`).
- [ ] **Step 2: Implement** `JoinURLExtractor`, the rules above, `EventKitStoreAdapter` (one long-lived `EKEventStore`; `predicateForEvents`, `predicateForIncompleteReminders` + `predicateForCompletedReminders`; `declined` = current user's `EKParticipantStatus.declined`). **Run** same filter → PASS.
- [ ] **Step 3:** `LEDGE_LIVE_TESTS=1 swift test --filter CalendarLiveTests` → PASS; `swift build` clean. **Commit** `feat(mac): calendar and reminders service` on `task/N1`.

**Acceptance:** tests above green; with Calendars denied, both slices are `denied`/`unavailable`, no crash. **Review Focus pins:** failure mode 5 (denied/notDetermined tests); DST day test; `next` never all-day. **S4 dependence:** if S4 shows the Calendars entitlement is not needed under hardened runtime, nothing here changes (only `Ledge.entitlements`).

---

## N2 — AudioService, DisplayService, PowerActionsService

> **AMENDED (P3 findings) — DisplayServices Get/Set/CanChange symbols and login.framework `SACLockScreenImmediate` both dlopen/dlsym fine on this macOS. With the lid closed (clamshell) there is no built-in display: publish `display.builtIn=false`, omit brightness and return a typed `unavailable` error for `display.setBrightness` (external displays need DDC; `m1ddc` is not installed — untested, P2-priority). Real brightness set/restore and real screen lock were NOT exercised in P3: unit-test both behind injected `BrightnessControlling`/`ScreenLocking` fakes, and add manual opt-in checks (`LEDGE_LIVE_TESTS=1`, lid open; locking only after the user opts in). The Ctrl-Cmd-Q System Events fallback needs Accessibility (not trusted for the agent process tree).**

> **AMENDED — Resolution #5: `audio.outputVolume`/`outputMuted` are optional in the contract (nil when the output has no software volume); the slice stays `ok`.**
**Wave** 3 · **Depends** T0.3 (+ P3 for lock/brightness; S4 for the lock fallback) · **Model** sonnet (P0) · **Owns** `Sources/LedgeMac/{Audio*,Display*,PowerActions*}.swift`, `Tests/LedgeMacTests/{Audio*,Display*,PowerActions*}.swift`

**Files — Replace/Create:** `AudioService.swift`, `AudioCoreAudio.swift` (`CoreAudioController`), `AudioCoalescer.swift` (`WriteCoalescer`, shared with Display), `DisplayService.swift`, `DisplayServicesBrightness.swift`, `PowerActionsService.swift`, `PowerActionsAdapters.swift`; tests `AudioServiceTests.swift`, `AudioFakes.swift`, `DisplayServiceTests.swift`, `PowerActionsServiceTests.swift`, `PowerActionsLiveTests.swift`, `AudioLiveTests.swift`.

**Interfaces — Produces:**
```swift
public enum AudioTransport: Sendable { case builtIn, usb, bluetooth, airplay, displayPort, hdmi, aggregate, virtual, unknown }
public struct AudioDevice: Sendable, Equatable { public var id: String /*device UID*/; name: String; transport: AudioTransport; hasOutput: Bool }
public enum InputMuteSupport: Sendable { case settable, volumeOnly, none }
public protocol AudioControlling: Sendable {
  func outputVolume() throws -> Double?            // VirtualMainVolume; nil = device has no software volume
  func setOutputVolume(_ v: Double) throws
  func outputMuted() throws -> Bool?;  func setOutputMuted(_ m: Bool) throws
  func inputMuteSupport() -> InputMuteSupport      // kAudioDevicePropertyMute settable on default input? else volume scalar? else none
  func inputMuted() throws -> Bool?;   func setInputMuted(_ m: Bool) throws      // native mute only
  func inputVolume() throws -> Double?; func setInputVolume(_ v: Double) throws
  func outputDevices() throws -> [AudioDevice];  func defaultOutputID() throws -> String?
  func setDefaultOutput(id: String) throws
  var changes: AsyncStream<Void> { get }           // property listeners: default output, device list, volume/mute of default output + input
}
public final class WriteCoalescer<V: Sendable> { public init(minInterval: TimeInterval, clock: LedgeCore.Clock, write: @escaping @Sendable (V) async throws -> Void); public func submit(_ v: V) async }  // leading write immediately, then trailing-edge; consecutive writes ≥ minInterval apart; last value always lands
public protocol BrightnessControlling: Sendable { var isAvailable: Bool { get }; var hasBuiltInDisplay: Bool { get }; func brightness() -> Double?; func setBrightness(_ v: Double) -> Bool }
public protocol AssertionProviding: Sendable { func create(reason: String) throws -> AssertionHandle; func release(_ h: AssertionHandle) }   // IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString, kIOPMAssertionLevelOn, …)
public struct AssertionHandle: Sendable, Hashable { public let id: UInt32 }
public enum LockMethod: Sendable { case sacLockScreen, systemEvents }
public protocol ScreenLocking: Sendable { var method: LockMethod { get }; var isAvailable: Bool { get }; func lock() async throws }   // SacLocker (dlopen login.framework, dlsym SACLockScreenImmediate); SystemEventsLocker(script: LockScriptRunning) = keystroke "q" using {control down, command down}
public protocol LockScriptRunning: Sendable { func run(_ source: String) throws }   // NSAppleScript in-process (TCC attributed to Ledge)
public actor KeepAwakeState { public static let shared: KeepAwakeState; public var on: Bool { get }; public func set(_ on: Bool); public var changes: AsyncStream<Bool> { get } }
public final class AudioService: LedgeService   { public init(); public init(audio: AudioControlling, clock: LedgeCore.Clock) }
public final class DisplayService: LedgeService { public init(); public init(brightness: BrightnessControlling, keepAwake: KeepAwakeState, clock: LedgeCore.Clock) }
public final class PowerActionsService: LedgeService { public static let defaultLockOrder: [LockMethod] = [.sacLockScreen, .systemEvents]
  public init(); public init(assertions: AssertionProviding, lockers: [ScreenLocking], accessibilityTrusted: @escaping @Sendable () -> Bool, runner: CommandRunning, keepAwake: KeepAwakeState) }
```
**Decisions.**
- (a) `display.keepAwake` is published by `DisplayService`, but the state is owned by `PowerActionsService`; both default-init to `KeepAwakeState.shared` (gap 6) so Display republishes on every `changes` value; no other service publishes `display`.
- (b) `display.sleep` is **handled by `PowerActionsService`** (it owns pmset); `DisplayService.handle` returns `nil` for it.
- (c) `audio.setVolume` and `display.setBrightness`: clamp to 0…1, NaN → `badRequest`; both go through `WriteCoalescer(minInterval: 0.05)` (≤ 20 writes/s).
- (d) Input mute: `.settable` → native; `.volumeOnly` → remember `previousInputVolume` in memory (restore default 0.75 if it was 0), write 0 on mute, restore on unmute, `inputMuted` = volume == 0; `.none` → slice `inputMuted` nil and action `unsupported`.
- (e) Output list = devices with `hasOutput` and transport ∉ {aggregate, virtual, unknown}; `active` = default output.
- (f) Default output without software volume → slice `unavailable "Output device has no volume control"` until gap 5 is amended.
- (g) `pmset` argv: `("/usr/bin/pmset", ["displaysleepnow"])` and `["sleepnow"]`, timeout 5; non-zero status → `internal` with stderr first line.

**Permissions:** Audio output volume, brightness, keep-awake, pmset: **none**; input-mute property access is believed not to need Microphone TCC (**confirm in S4**; if it does, `AudioService` maps denied → status `denied` "Microphone access denied…" for `inputMuted` only). Lock fallback: Accessibility + Automation (System Events). Denied-path tests: `testLockFallbackWithoutAccessibilityIsUnsupported`; audio's absent-hardware equivalent `testNoOutputDevicePublishesUnavailable`.

**P3 dependence (lock, brightness):** default = both work. Lock: `lockers = defaultLockOrder.compactMap` with `SacLocker.isAvailable` (symbol found). If P3 says `SACLockScreenImmediate` is missing or does not lock → change only `defaultLockOrder` to `[.systemEvents]`; if the fallback is also unusable the action returns `unsupported "Enable Accessibility to lock"` and U6 hides the button via the unsupported error. Brightness: if P3 says DisplayServices fails on this OS, nothing in code changes — `isAvailable == false` already yields `brightness: nil`, status `ok`, and `display.setBrightness` → `unsupported`; U6 hides the slider on nil.

- [ ] **Step 1: Failing tests.** `AudioServiceTests` (`AudioControllerFake`, `ManualClock`):
  - `testSetVolumeClamps` (1.7 → write 1.0; −0.2 → 0.0; NaN → `badRequest`)
  - `testSetVolumeCoalescesToTwentyPerSecond` (100 calls, 10 ms apart over 1 s → ≤ 21 writes, consecutive writes ≥ 50 ms apart, final write == last submitted value)
  - `testMuteOutputRoundTrip`, `testInputMuteUsesNativeMuteWhenSettable`
  - `testInputMuteFallsBackToVolumeZeroAndRestores` (volume 0.62 → mute writes 0.0, slice `inputMuted == true`; unmute restores 0.62); `testInputMuteFallbackFromZeroRestoresDefault075`
  - `testInputMuteUnsupportedPublishesNilAndActionIsUnsupported`
  - `testOutputListExcludesAggregateVirtualUnknownAndInputOnly` (7 fixture devices → exactly the 3 builtIn/usb/bluetooth outputs)
  - `testSetOutputUnknownOrExcludedIdIsNotFound`, `testSetOutputSwitchesDefaultAndRepublishes`, `testPropertyChangePushesNewSlice`
  - `testNoOutputDevicePublishesUnavailable`, `testOutputWithoutVolumeControlPublishesUnavailable`

  `DisplayServiceTests`:
  - `testBrightnessPublishedAsFraction`
  - `testMissingPrivateSymbolPublishesNilBrightnessStatusOk` (`isAvailable=false`, `hasBuiltInDisplay=true` → `{brightness:nil, builtIn:true}` status `ok`); `testSetBrightnessWithoutSymbolIsUnsupported`
  - `testSetBrightnessClampsAndCoalesces`, `testNoBuiltInDisplayReportsBuiltInFalse`
  - `testKeepAwakeStatePropagatesToDisplaySlice`, `testDisplayServiceIgnoresDisplaySleep` (returns nil)

  `PowerActionsServiceTests`:
  - `testKeepAwakeOnCreatesOneAssertion` (two `on:true` → one `create`, reason `"Ledge keep awake"`), `testKeepAwakeOffReleases`, **`testStopReleasesAssertion`**, `testCreateFailureIsInternalAndStateStaysOff`
  - `testDisplaySleepArgv`, `testSleepArgv`, `testPmsetNonZeroSurfacesStderrFirstLine`
  - `testLockUsesFirstAvailableLocker`, `testLockFallsBackWhenPrimaryThrows`, `testLockFallbackWithoutAccessibilityIsUnsupported`, `testLockWithNoLockersIsUnsupported`
  - **Run** `swift test --filter 'AudioServiceTests|DisplayServiceTests|PowerActionsServiceTests'` → FAIL.
- [ ] **Step 2: Implement** services + adapters; `DisplayServicesBrightness` does `dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)` once, `dlsym` both functions, built-in = `CGDisplayIsBuiltin`; poll brightness every 5 s and after every set. **Run** → PASS.
- [ ] **Step 3: Live tests** (`LEDGE_LIVE_TESTS=1 swift test --filter 'AudioLiveTests|PowerActionsLiveTests'`): `testLiveVolumeRoundTrip` (read, write `orig−0.01` clamped, read back ±0.02, restore original in `defer`), `testLiveInputMuteRoundTrip` (restore prior mute/volume), `testLiveKeepAwakeAppearsInPmsetAndIsReleased` (`pmset -g assertions` contains `Ledge keep awake` while held, absent after `stop()`), `testLiveBrightnessReadOnly` (read only; never writes). **Commit** `feat(mac): audio, display and power actions` on `task/N2`.

**Acceptance:** unit + live tests green and system state unchanged afterwards (`pmset -g assertions` has no Ledge entry). **Review Focus pins:** clamp/coalesce, assertion released on stop, pmset argv exactness, no crash when a private symbol is absent.

---

## N3 — WindowsService + AppLauncherService

> **AMENDED — Resolutions #1/#2/#11: `Clock` = `LedgeClock`; `Hub.connectedClients` exists; use the shared `DisplayChooser`/`ScreenInfo` from LedgeCore — no private picker.**
**Wave** 3 · **Depends** T0.3, S4 · **Model** sonnet (P1) · **Owns** `Sources/LedgeMac/{Windows*,AppLauncher*}.swift`, `Tests/LedgeMacTests/{Windows*,AppLauncher*}.swift`

**Files — Replace/Create:** `WindowsService.swift`, `WindowsAdapters.swift` (CGWindowList, NSScreen, AX), `WindowsSnapGeometry.swift`, `AppLauncherService.swift`, `AppLauncherAdapters.swift`; tests `WindowsSnapGeometryTests.swift`, `WindowsServiceTests.swift`, `WindowsFakes.swift`, `AppLauncherServiceTests.swift`, `WindowsLiveTests.swift`.

**Interfaces — Produces:**
```swift
public struct ScreenInfo: Sendable, Equatable { public var name: String; frame: CGRect; visibleFrame: CGRect; scale: CGFloat }   // Cocoa coords (origin bottom-left of primary, y up)
public struct WindowInfo: Sendable, Equatable { public var id: Int /*CGWindowID*/; pid: Int32; app: String; bundleId: String?; frame: CGRect /*CG global, origin top-left of primary*/; layer: Int; onScreen: Bool; frontmost: Bool }
public protocol WindowListing: Sendable { func windows() -> [WindowInfo] }        // CGWindowListCopyWindowInfo(.optionOnScreenOnly), z-ordered; never reads kCGWindowName (that needs Screen Recording)
public protocol ScreenProviding: Sendable { func screens() -> [ScreenInfo]; var primaryHeight: CGFloat { get } }   // NSScreen.screens[0].frame.height
public protocol WindowAccessing: Sendable { var isTrusted: Bool { get }; func title(of w: WindowInfo) -> String?; func isFullscreen(_ w: WindowInfo) -> Bool?; func setFrame(_ r: CGRect, of w: WindowInfo) throws }   // real: AXUIElement; window match via dlsym `_AXUIElementGetWindow`, fallback pid+frame equality; setFrame writes position, size, position again
public protocol WindowsSettingsReading: Sendable { func windowsTarget() async -> String? }   // settings.display.windowsTarget
public enum WindowsSnapGeometry {
  public static func axFrame(of s: ScreenInfo, primaryHeight: CGFloat) -> CGRect           // (minX, primaryH − maxY, w, h)
  public static func axVisibleFrame(of s: ScreenInfo, primaryHeight: CGFloat) -> CGRect
  public static func axRect(fractions f: CGRect, screen s: ScreenInfo, primaryHeight: CGFloat) -> CGRect   // visibleFrame-based, each component .rounded()
  public static func targetScreen(named: String?, screens: [ScreenInfo], ledgeScreens: Set<String>) -> ScreenInfo?   // name match, else largest area not in ledgeScreens, else largest
}
public protocol AppResolving: Sendable { func appURL(bundleId: String) -> URL? };  public protocol AppOpening: Sendable { func open(_ url: URL) async throws }
public protocol IconRendering: Sendable { func pngData(forAppAt url: URL, pixels: Int) -> Data? }    // NSWorkspace.icon(forFile:) drawn into an NSBitmapImageRep with pixelsWide == pixelsHigh == 64
public final class WindowsService: LedgeService { public init(); public init(windows: WindowListing, screens: ScreenProviding, ax: WindowAccessing, settings: WindowsSettingsReading, ledgePid: Int32, clientCount: @escaping @Sendable () async -> Int, clock: LedgeCore.Clock) }
public final class AppLauncherService: LedgeService { public init(); public init(resolver: AppResolving, opener: AppOpening, renderer: IconRendering) }
```
**Rules.**
- List = layer 0, on-screen, `w > 80 && h > 80`, `pid != ledgePid`, whose centre lies on the target screen. Slice `windows[].{x,y}` are relative to the target screen's `axFrame` origin; `screen = {w,h}` of its frame; title = AX title, else app name when AX returns nil/empty. Ledge's own screen(s) = screens containing a Ledge window.
- Poll every 2 s via `clock`, **only while `clientCount() ≥ 1`**; one listing is published at `start`.
- `windows.snap{id,rect}`: fractions must satisfy 0 ≤ x,y ≤ 1, w,h > 0, x+w ≤ 1.0001 (else `badRequest`). The window list is **re-read at execution time** (stale/unknown id → `notFound`); `isFullscreen == true` → `unsupported`; AX untrusted → `denied`.
- `AppLauncherService` calls `hub.registerAsset(kind: "icon")`: id must match `[A-Za-z0-9._-]+` (else nil); PNG 64×64, `image/png`; cache ≤ 64 entries, render once per id. `app.launch{bundleId}`: unknown id → `notFound`; open failure → `internal`.

**Permission:** **Accessibility** (`AXIsProcessTrusted`; prompting is I1's `permissions.request`). Untrusted → slice `denied`, message `"Accessibility access denied — enable Ledge in System Settings › Privacy & Security › Accessibility"` (spec text for the UI button: "Grant Accessibility access"), data nil, no polling. AppLauncher needs none. Screen Recording is deliberately not needed.

**Snap fixtures** (`primaryHeight` = 982): `main` frame (0,0,1512,982) visible (0,0,1512,950) scale 2; `left` frame (−2560,0,2560,1440) visible (−2560,0,2560,1415) scale 1; `above` frame (0,982,1920,1080) visible (0,982,1920,1055) scale 1.

- [ ] **Step 1: Failing tests.** `WindowsSnapGeometryTests` (fixtures above):
  - `testLeftHalfOnMainUsesVisibleFrame` (fractions (0,0,0.5,1) on `main` → (0,32,756,950))
  - `testRightHalfOnLeftDisplayHasNegativeOrigin` ((0.5,0,0.5,0.5) on `left` → (−1280,−433,1280,708))
  - `testFullOnDisplayAboveMainHasNegativeY` ((0,0,1,1) on `above` → (0,−1055,1920,1055)); `testAxFrameOfAboveDisplay` (→ (0,−1080,1920,1080))
  - `testScaleFactorDoesNotChangeResult` (`main` with scale 1 vs 2 identical)
  - `testTargetScreenByNameWins`, `testTargetScreenDefaultsToLargestNonLedge` (Ledge on `main`; `left` and `above` present → `left`), `testTargetScreenFallsBackToLargestWhenOnlyLedgeScreen`, `testUnknownTargetNameFallsBackToDefault`

  `WindowsServiceTests`:
  - `testListFiltersLayerOffscreenAndSmallWindows` (layer 25, off-screen, 80×80 excluded; 81×81 included), `testExcludesLedgeOwnWindows`, `testTitleFallsBackToAppNameWhenAXTitleEmpty`, `testWindowOnOtherDisplayExcluded`, `testCoordinatesRelativeToTargetScreen`
  - **`testUntrustedPublishesDeniedWithAccessibilityMessage`**
  - `testPollsOnlyWhileClientsConnected` (0 clients: `advance(by: 10)` → listing count stays 1; 1 client: `advance(by: 10)` → +5; back to 0 → no more)
  - `testSnapConvertsFractionsAndCallsAX` (fake receives the geometry result), `testSnapRejectsFullscreenWindowAsUnsupported`, `testSnapUnknownIdIsNotFound`, `testSnapStaleIdAfterWindowClosedIsNotFound`, `testSnapOutOfRangeFractionsAreBadRequest`, `testSnapWhenUntrustedIsDenied`

  `AppLauncherServiceTests`:
  - `testIconProviderCachesRenderOnce`, `testIconProviderRejectsInvalidIdAndUnknownBundle` (→ nil)
  - `testAppLaunchUnknownBundleIdIsNotFound`, `testAppLaunchOpensResolvedURL`, `testAppLaunchOpenFailureIsInternal`

  Live: `WindowsLiveTests.testLiveIconIsPng64x64` (`com.apple.finder` → PNG magic `89504E47`, bitmap rep 64×64 px), `testLiveWindowListReadOnly` (no `setFrame` ever called).
  **Run** `swift test --filter 'WindowsSnapGeometryTests|WindowsServiceTests|AppLauncherServiceTests'` → FAIL.
- [ ] **Step 2: Implement** geometry first (pure), then service, then real adapters. **Run** → PASS. **Step 3:** live filter → PASS. **Commit** `feat(mac): windows map/snap and app launcher` on `task/N3`.

**Acceptance:** tests green; untrusted run publishes `denied` and never crashes. **Review Focus pins:** snap conversion with negative-origin/above/left displays; stale id never moves a different window; no polling without SSE clients (idle CPU budget).

---

## N4 — CaptureService, ClipboardService, CameraService

> **AMENDED — Resolutions #8/#11: captures dir is `hub.paths.captures`; use the shared `DisplayChooser`; no private picker.**
**Wave** 3 · **Depends** T0.3, S4 · **Model** sonnet (P1) · **Owns** `Sources/LedgeMac/{Capture*,Clipboard*,Camera*}.swift`, `Tests/LedgeMacTests/{Capture*,Clipboard*,Camera*}.swift`, `Tests/LedgeMacTests/Fixtures/Capture*.png`

**Files — Replace/Create:** `CaptureService.swift`, `CaptureAdapters.swift`, `ClipboardService.swift`, `ClipboardAdapters.swift`, `CameraService.swift`, `CameraAdapters.swift`; tests `CaptureServiceTests.swift`, `CaptureFakes.swift`, `ClipboardServiceTests.swift`, `CameraServiceTests.swift`, `CaptureLiveTests.swift`, fixture `Fixtures/CaptureOCRLedge123.png` (400×120, black 48 pt "Ledge 123" on white; generate once with a throwaway AppKit script run from the scratchpad, commit only the PNG; tests load it via `URL(fileURLWithPath: #filePath)` — no `Package.swift` resources needed).

**Interfaces — Produces:**
```swift
public protocol ScreenGrabbing: Sendable { func preflight() -> Bool; func targetScreens() -> [CaptureScreenInfo]; func capturePNG(displayNamed: String?, excludingOwnWindows: Bool) async throws -> Data }  // CGPreflightScreenCaptureAccess; SCScreenshotManager.captureImage(contentFilter:configuration:) at pixel size
public struct CaptureScreenInfo: Sendable, Equatable { public var name: String; var frame: CGRect }
public protocol TextRecognizing: Sendable { func recognize(png: Data) async throws -> String }   // VNRecognizeTextRequest .accurate, usesLanguageCorrection = true, automaticallyDetectsLanguage = true
public struct PasteboardSnapshot: Sendable, Equatable { public var changeCount: Int; types: [String]; text: String? }
public enum PasteboardAccess: Sendable { case allowed, denied }
public protocol PasteboardReading: Sendable { var changeCount: Int { get }; func snapshot() -> PasteboardSnapshot; func access() -> PasteboardAccess }  // access(): .denied only when the OS reports pasteboard access denied (confirm in S4)
public protocol PasteboardWriting: Sendable { @discardableResult func write(_ text: String) -> Int /*new changeCount*/ }
public protocol CameraMonitoring: Sendable { func deviceIDs() -> [UInt32]; func isRunningSomewhere(_ id: UInt32) -> Bool; var changes: AsyncStream<Void> { get } }  // CMIO: per-device kCMIODevicePropertyDeviceIsRunningSomewhere listener + kCMIOHardwarePropertyDevices listener (re-attach on hot-plug)
public final class CaptureService: LedgeService   { public init(); public init(grabber: ScreenGrabbing, recognizer: TextRecognizing, runner: CommandRunning, pasteboard: PasteboardWriting, settings: CaptureSettingsReading, clock: LedgeCore.Clock, capturesDir: URL, tempDir: URL) }
public final class ClipboardService: LedgeService { public init(); public init(pasteboard: PasteboardReading & PasteboardWriting, clock: LedgeCore.Clock) }
public final class CameraService: LedgeService    { public init(); public init(monitor: CameraMonitoring) }
```
(`CaptureSettingsReading.captureTarget() -> String?` reads `settings.display.windowsTarget`; the same picker rule as N3 is re-implemented as a private pure func `CaptureTargetPicker.pick(name:screens:ledgeScreens:)` and tested — gap 11.)

**Rules — Capture.** `capturesDir = hub.paths.appSupport/captures` (gap 8).
- `capture.screen`: preflight false → `denied`; else PNG of the target display (named, else largest not hosting Ledge) with Ledge's own windows excluded, written as `<yyyyMMdd-HHmmss>.png` (`en_US_POSIX`, local zone, from `clock`; same-second collision → `<stamp>_2.png`, `_3`…). Returns `{path, url:"/api/assets/capture/<name>"}`.
- Prune after each write: only files matching `^\d{8}-\d{6}(_\d+)?\.png$`, keep the newest 20 (descending name order; `_n` sorts after the bare name), never touch other files.
- Asset kind `capture`: id must match that regex, serves `image/png` from `capturesDir`, else nil.
- `capture.ocr`: preflight false → `denied`; runs `("/usr/sbin/screencapture", ["-i","-x",<tmp>/ledge-ocr-<uuid>.png])` timeout 120. No/empty file (user cancelled) or timeout → `unavailable "Selection cancelled"`. Empty recognized text → `unavailable "No text found"`, pasteboard untouched. Otherwise text is copied via `PasteboardWriting` and the result is `{text}`. The temp image is deleted on success, cancel and failure.

**Rules — Clipboard.**
- Poll `changeCount` every 0.5 s (`clock`); take a baseline at `start`.
- Item eligible only if `types` ∌ `org.nspasteboard.ConcealedType` and ∌ `org.nspasteboard.TransientType`, and `text` is non-nil and not whitespace-only.
- Preview = first non-empty line, trimmed, ≤ 120 chars (longer → first 119 + `…`). Dedupe: text equal to the newest item → skipped. Max 20, newest first, memory only (`stop()` clears), ids `c<n>`.
- `clipboard.copy{id}`: unknown id → `notFound`; writes via `PasteboardWriting`, records the returned changeCount as "own" so the poll skips it, and moves the item to the top (no duplicate).
- `access() == .denied` → slice `denied`, message `"Paste from Other Apps access denied — enable Ledge in System Settings › Privacy & Security › Paste from Other Apps"`.

**Rules — Camera.** Slice `{inUse}` = any device running; no devices → `unavailable "No camera found"`; **never calls any `AVCaptureDevice` authorization API** (needs no camera permission).

**Permissions:** Capture: **Screen Recording** (denied message `"Screen Recording access denied — enable Ledge in System Settings › Privacy & Security › Screen & System Audio Recording"`; whether the `screencapture` child is covered by Ledge's grant is an **S4 question**; default assumes it is, because Ledge is the responsible process). Clipboard: pasteboard privacy (macOS 15.4+/26, S4 to confirm if any prompt/API applies). Camera: none. Vision OCR: none.

- [ ] **Step 1: Failing tests.** `CaptureServiceTests` (`CaptureGrabberFake`, `CaptureRunnerFake`, temp dirs):
  - `testScreenWritesTimestampedPngAndReturnsPathAndUrl` (fixed clock 2026-11-26 10:15:00 → `20261126-101500.png`, url `/api/assets/capture/20261126-101500.png`); `testSameSecondCollisionGetsSuffix`
  - `testPruningKeepsNewest20AndIgnoresForeignFiles` (25 matching files incl. a `_2` pair + `notes.txt` → 20 newest remain, `notes.txt` untouched)
  - `testCaptureAssetProviderServesOnlyValidNames` (`../x.png` → nil)
  - `testScreenDeniedWhenPreflightFalse` (`denied`, message names Screen Recording; grabber never called); `testOcrDeniedWhenPreflightFalse`
  - `testOcrArgvIsExact`, `testOcrCancelIsUnavailableAndTempDeleted`, `testOcrCopiesTextToPasteboardAndDeletesTemp`, `testOcrEmptyTextLeavesPasteboardUntouched`
  - `testCapturePickerPrefersNamedThenLargestNonLedge`

  `ClipboardServiceTests` (`ClipboardPasteboardFake` with scripted snapshots):
  - `testPruningKeepsNewest20`, **`testConcealedAndTransientItemsSkipped`**
  - `testPreviewTruncatedTo120WithEllipsis` (200-char line → 120 chars, last `…`); `testPreviewUsesFirstNonEmptyLine` (`"\n  hello\nworld"` → `hello`)
  - `testNonTextAndWhitespaceOnlySkipped`, `testConsecutiveDuplicatesDeduped` (A, A, B, A → 3 items, newest-first A,B,A)
  - `testCopyBackWritesTextMovesToTopWithoutDuplicate`, `testCopyUnknownIdIsNotFound`
  - `testPasteboardAccessDeniedPublishesDenied`, `testStopClearsHistory`, `testPollIntervalIsHalfSecond` (`advance(by: 0.5)` → one read)

  `CameraServiceTests`: `testInUseTrueWhenAnyDeviceRunning`, `testInUseFalseWhenIdle`, `testNoDevicesIsUnavailable`, `testHotplugRequeriesDevices`, `testListenerChangeRepublishes`.

  Live (`CaptureLiveTests`):
  - `testLiveOcrRecognizesLedge123Fixture` (real Vision on the fixture; whitespace-collapsed output contains `Ledge 123`)
  - `testLiveClipboardPickupAndRestore` (saves current pasteboard, writes marker, expects an item within 1.5 s, restores in `defer`)
  - `testLiveScreenCaptureIfGranted` (preflight true: capture into a temp `capturesDir`, PNG magic; false: expects `denied`)
  - **Run** `swift test --filter 'CaptureServiceTests|ClipboardServiceTests|CameraServiceTests'` → FAIL.
- [ ] **Step 2: Implement**, real adapters last. **Run** → PASS. **Step 3:** `LEDGE_LIVE_TESTS=1 swift test --filter CaptureLiveTests` → PASS. **Commit** `feat(mac): capture, ocr, clipboard history, camera indicator` on `task/N4`.

**Acceptance:** tests green; clipboard never stores or logs concealed items; camera slice works with no camera prompt. **Review Focus pins:** Global Constraint "Sensitive data" (concealed/transient skip, memory-only, max 20); `captures/` containment so C5's `claude.injectImage` path check holds.

---

## N5 — MediaService (adapter + AppleScript)

> **AMENDED — Resolution #9: you own `vendor/mediaremote-adapter/**`; `scripts/build-app.sh` copies it into the bundle (hook created by T0.1).**
**Wave** 3 · **Depends** T0.3, **P2** (+ S4 for Automation) · **Model** sonnet (P1) · **Owns** `Sources/LedgeMac/Media*.swift`, `Tests/LedgeMacTests/Media*.swift`, `vendor/mediaremote-adapter/**` (new path)

**Files — Replace/Create:** `MediaService.swift`, `MediaModels.swift`, `MediaMerge.swift`, `MediaAdapterProvider.swift`, `MediaAppleScriptProvider.swift`, `vendor/mediaremote-adapter/{<perl script>,MediaRemoteAdapter.framework,LICENSE,PIN.txt}` (exact files and commit hash from `docs/spikes/P2-*`; `LICENSE` copied verbatim; `PIN.txt` = commit SHA); tests `MediaServiceTests.swift`, `MediaMergeTests.swift`, `MediaProvidersTests.swift`, `MediaFakes.swift`, `Fixtures/Media*.jsonl` (the **recorded** adapter lines from `docs/spikes/P2-fixtures/`).

**Interfaces — Produces:**
```swift
public struct NowPlaying: Sendable, Equatable { public var source: MediaSource; state: MediaState; app: String?; title: String?; artist: String?; album: String?; elapsed: Double?; duration: Double?; shuffle: Bool?; repeatMode: RepeatMode?; artwork: Data?; artworkMime: String?; measuredAt: Date }   // elapsed = position at measuredAt
public enum MediaSource: Sendable { case adapter, appleScript(bundleId: String) };  public enum MediaState: String, Sendable { case playing, paused, stopped }
public enum MediaCommand: String, Sendable { case toggle, next, prev, shuffle, repeatCycle = "repeat" }
public protocol NowPlayingProviding: Sendable { var isAvailable: Bool { get }; var updates: AsyncStream<NowPlaying?> { get }; func send(_ c: MediaCommand, current: NowPlaying?) async throws }
public protocol LineStreaming: Sendable { func start(_ exe: String, _ args: [String]) -> AsyncThrowingStream<Data, Error> }   // subprocess stdout lines; ends on exit
public protocol AppleScriptRunning: Sendable { func run(_ source: String) throws -> String }       // NSAppleScript in-process; error -1743 → LedgeError(.denied)
public protocol RunningAppChecking: Sendable { func isRunning(_ bundleId: String) -> Bool }
public struct Backoff: Sendable { public init(); public mutating func next() -> TimeInterval; public mutating func reset() }   // 1,2,4,8,16,30,30,…
public enum MediaMerge { public static func merge(adapter: NowPlaying?, script: NowPlaying?) -> NowPlaying?;  public static func shouldPublish(previous: NowPlaying?, next: NowPlaying?, now: Date) -> Bool }
public enum MediaFeatureFlags { public static let adapterEnabled = true }   // P2 FAIL → false
public final class MediaService: LedgeService { public init(); public init(providers: [NowPlayingProviding], clock: LedgeCore.Clock) }
public final class AdapterProvider: NowPlayingProviding { public init(adapterDir: URL?, streamer: LineStreaming, runner: CommandRunning, clock: LedgeCore.Clock) }   // dir: Bundle.main Resources/mediaremote-adapter, else env LEDGE_MEDIA_ADAPTER_DIR, else <repo>/vendor/mediaremote-adapter
public final class AppleScriptProvider: NowPlayingProviding { public init(scripts: AppleScriptRunning, apps: RunningAppChecking, clock: LedgeCore.Clock) }
```
**Rules — adapter.**
- Payload keys mapped as recorded by P2 (assumed names, **P2 fixtures win** if they differ): `bundleIdentifier→app`, `title`, `artist`, `album`, `duration` (s), `elapsedTime` (s), `playing` (Bool), `timestamp` (→ `measuredAt`), `artworkData` (base64) + `artworkMimeType`, `shuffleMode`, `repeatMode`. Lines with `diff:true` merge into the previous state.
- State: adapter `playing==true` → `playing`; false with a title → `paused`; no title → `stopped`.
- The subprocess restarts with `Backoff`, reset after the first valid line; it is killed in `stop()`.

**Rules — AppleScript.**
- Covers `com.apple.Music` and `com.spotify.client`, polled each 1 s **only while that app is running**.
- The script returns one line of fields separated by ASCII 31 (`state␟name␟artist␟album␟position␟duration␟shuffle␟repeat`). Spotify duration is milliseconds (÷1000), Music seconds.
- No artwork from AppleScript (no network egress for artwork URLs).

**Rules — merge and publish.**
- Merge: adapter result if it has a title, else AppleScript result, else nil.
- Slice `elapsed` is normalized to the publish time (`elapsed + (now − measuredAt)` while playing, unchanged while paused).
- Re-publish only when title/artist/album/state/shuffle/repeat/duration/artworkRev changed or the position deviates > 2 s from the prediction (a seek).
- `artworkRev` = 1 on first artwork, +1 only when the SHA-256 of the bytes changes, nil when no artwork. Asset kind `artwork`: id = rev as string; serves only the **current** rev (older → nil → 404) with the recorded mime (default `image/jpeg`).
- Idle slice: `ok` with `{state:"stopped"}` when at least one provider is available, else `unavailable "No supported player"`.

**Rules — commands.** `media.command` goes to the provider that produced the current state; none → `unavailable`.
- Adapter argv `["/usr/bin/perl", <script>, <framework>, "send", "<id>"]` with MediaRemote ids toggle=2, next=4, prev=5 (confirm against the pinned README); shuffle/repeat use the adapter's own subcommands as recorded by P2.
- AppleScript: `tell application "<App>" to playpause|next track|previous track`; shuffle = `set shuffle enabled to not shuffle enabled` (Music) / `set shuffling to not shuffling` (Spotify); repeat cycles Music `song repeat` off→all→one→off and toggles Spotify `repeating`.

**Permissions:** Automation → Music, Automation → Spotify (`NSAppleEventsUsageDescription`, `com.apple.security.automation.apple-events`), prompted per target on first script run. The adapter needs none. Denied: `AppleScriptRunning` throws `.denied` → status `denied`, message `"Automation access denied — allow Ledge to control Music in System Settings › Privacy & Security › Automation"` (app name substituted); the unaffected provider keeps working (test below).

**P2 dependence.** Default (P2 passed): both providers, adapter preferred. **P2 failed:** set `MediaFeatureFlags.adapterEnabled = false` (init omits `AdapterProvider`), delete `vendor/mediaremote-adapter/`, `MediaAdapterProvider.swift`'s tests and `Fixtures/Media*.jsonl`; idle message stays `"No supported player"`; browser audio is unsupported. If P2 passed but the adapter files are missing at runtime, `isAvailable == false` produces the same message without a code change.

- [ ] **Step 1: Failing tests.** `MediaProvidersTests`:
  - `testRecordedAdapterLinesParseToNowPlaying` (every fixture line; asserts exact title/artist/duration of the first full line), `testDiffLineMergesIntoPreviousState`, `testPlayingFalseWithTitleIsPaused`, `testMalformedLineIsSkippedNotFatal`
  - `testBackoffScheduleIs1_2_4_8_16_30_30`, `testBackoffResetsAfterValidLine`, `testAdapterRestartsAfterExitUsingBackoff` (`LineStreamFake` finishes; `advance(by: 1)` → second start; then 2 s)
  - `testAppleScriptOutputParsingWithCommasQuotesAndUnicode` (title `He said "hi", ok — 東京, vol. 2` round-trips), `testSpotifyDurationMillisecondsConverted`
  - `testAppleScriptPolledOnlyWhileAppRunning` (`RunningAppFake` false → zero script calls over 10 s)
  - `testAppleScriptDeniedMapsToDeniedWhileAdapterStillServes`

  `MediaMergeTests`:
  - `testAdapterPreferredWhenTitlePresent`, `testScriptUsedWhenAdapterHasNoTitle`, `testNilWhenBothEmpty`
  - `testPositionTickDoesNotRepublishUnlessSeek` (predicted position +0.3 s → false; +3 s → true)
  - `testElapsedNormalizedToPublishTime` (elapsed 100 measured 10 s ago, playing → 110; paused → 100)

  `MediaServiceTests`:
  - `testArtworkRevStableForIdenticalBytesAndIncrementsOnChange` (A, A, B → 1, 1, 2), `testArtworkProviderServesOnlyCurrentRev`, `testNoArtworkMeansNilRev`
  - `testCommandMappingAdapterArgv` (toggle/next/prev exact argv), `testCommandMappingAppleScriptStrings` (exact script text per app and command), `testCommandWithoutSourceIsUnavailable`
  - `testIdleWithNoProvidersIsUnavailableNoSupportedPlayer`, `testIdleWithAvailableProviderIsStoppedOk`
  - `testVendoredLicenseFilePresent` (skipped when `adapterEnabled == false`)
  - **Run** `swift test --filter 'MediaProvidersTests|MediaMergeTests|MediaServiceTests'` → FAIL.
- [ ] **Step 2: Implement**; vendor files at the P2 pin first. **Run** → PASS. **Commit** `feat(mac): media service with adapter and applescript providers` on `task/N5`.

**Acceptance:** tests green; with no player running the slice is `ok/stopped` (or `unavailable` per rule), no subprocess left after `stop()`. **Review Focus pins:** artwork rev stability (no UI flicker), backoff schedule, subprocess killed in `stop()`.

---

## N6 — FocusService, DictationService

> **AMENDED (P3 findings) — Focus state is NOT readable (`~/Library/DoNotDisturb/DB/Assertions.json` and `ModeConfigurations.json` → "Operation not permitted" without Full Disk Access): publish `focus.supported=false` for state and never require real state in tests. Focus toggling goes through `shortcuts run <name>` only for names listed by `shortcuts list` (10–30 ms, 5 shortcuts exist here); a missing name exits 1 in ~0.2 s with "Couldn't find shortcut" → map any non-zero exit to a typed error, wrap with a 5 s timeout. Success exit code and latency are untested: validate in the live gate with a harmless user-chosen Shortcut, never one the plan creates.**
**Wave** 3 · **Depends** T0.3 (+ P3 for focus; S4 for dictation) · **Model** sonnet (focus P1, dictation P2) · **Owns** `Sources/LedgeMac/{Focus*,Dictation*}.swift`, `Tests/LedgeMacTests/{Focus*,Dictation*}.swift`

**Files — Replace/Create:** `FocusService.swift`, `FocusAdapters.swift`, `DictationService.swift`, `DictationAdapters.swift`; tests `FocusServiceTests.swift`, `FocusFakes.swift`, `DictationServiceTests.swift`, `DictationFakes.swift`.

**Interfaces — Produces:**
```swift
public protocol FocusSettingsReading: Sendable { func shortcuts() async -> (on: String?, off: String?) }   // settings.focus.onShortcut / offShortcut
public protocol FocusStateReading: Sendable { func current() async -> Bool? }   // default NullFocusStateReader → nil
public final class FocusService: LedgeService { public init(); public init(runner: CommandRunning, settings: FocusSettingsReading, state: FocusStateReading, clock: LedgeCore.Clock) }
public enum SpeechAuth: Sendable, Equatable { case granted, notDetermined, deniedMicrophone, deniedSpeech }
public protocol SpeechTranscribing: Sendable {
  func authorization() async -> SpeechAuth
  func isOnDeviceAvailable() async -> Bool          // SF: supportsOnDeviceRecognition; macOS 26: assets installed (never triggers a download)
  func start() async throws -> AsyncThrowingStream<String, Error>   // cumulative partial transcripts; AVAudioEngine tap inside
  func stop() async -> String                       // finalize, return final text
}
public final class DictationService: LedgeService { public static let maxSeconds: TimeInterval = 60; public init(); public init(transcriber: SpeechTranscribing, clock: LedgeCore.Clock) }
```
**Focus rules.**
- argv exact: list = `("/usr/bin/shortcuts", ["list"])`, run = `("/usr/bin/shortcuts", ["run", <name>])`, both timeout 10. List parsing: split on `\n`, trim, drop empty, exact (case-sensitive) name match; names with spaces/unicode preserved.
- `supported` = both names non-empty AND both present in the list; refreshed at `start`, after each `focus.set`, on activation and every 60 s.
- Slice: supported → `ok {supported:true, on}`; otherwise `unavailable "Set Focus shortcut names in Settings"` with data `{supported:false}`; `shortcuts list` failing → `unavailable` with stderr first line.
- `focus.set{on}`: not supported → `unsupported`; exit 0 → `on` becomes the requested value (optimistic) and republish; exit ≠ 0 → `internal` with the first non-empty stderr line (or `"shortcuts exited with status N"`), `on` unchanged; `CommandError.timedOut` → `unavailable "Shortcut timed out after 10 s"`; `launchFailed` → `unavailable`.
- `on` is `nil` until the first successful `focus.set` after launch (memory only). **`Assertions.json` is never read** (needs Full Disk Access).
- **P3 dependence:** default = no readable state (`NullFocusStateReader`). If P3 finds a state source that works without extra permission, add a `FocusStateReading` implementation `FocusAssertionsReader` and inject it in `init()`; the service already prefers `state.current()` over the optimistic value when non-nil.
- **Permission:** none for the CLI (running a Shortcut may raise Shortcuts' own prompt, outside TCC). Denied-path equivalent: `testRunnerFailureSurfacesStderrFirstLine`.

**Dictation rules (P2).**
- States `idle → listening → idle`, plus `finished(text)` after the 60 s auto-stop (`clock.sleep(maxSeconds)`) and `failed(message)` after a stream error.
- `dictate.start`: `.notDetermined` → `unavailable "Grant Microphone and Speech access"` (UI then calls `permissions.request` for `microphone` and `speech`); `.deniedMicrophone` → `denied "Microphone access denied — enable Ledge in System Settings › Privacy & Security › Microphone"`; `.deniedSpeech` → `denied "Speech Recognition access denied — … › Speech Recognition"`; on-device unavailable → `unavailable "On-device dictation is unavailable for this language"` (cloud recognition is never used: Global Constraint "Local only"); already listening → `invalidState`.
- `dictate.stop` → `{text}` trimmed; idle → `invalidState`; from `failed` → `internal(message)` then idle; from `finished` → returns the kept text then idle.
- Real default: `SpeechAnalyzerTranscriber` under `#available(macOS 26, *)`, else `SFSpeechTranscriber` with `requiresOnDeviceRecognition = true`.
- **Permissions:** Microphone (`NSMicrophoneUsageDescription`, `com.apple.security.device.audio-input`) and Speech Recognition (`NSSpeechRecognitionUsageDescription`).

- [ ] **Step 1: Failing tests.** `FocusServiceTests` (`FocusRunnerFake`, `FocusSettingsFake`):
  - `testListArgvAndTimeout`; `testRunArgvForOnAndOff` (`on:true` → `["run","Ledge On"]`, `on:false` → `["run","Ledge Off"]`, timeout 10)
  - `testListParsingTrimsAndHandlesSpacesAndUnicode`, `testSupportedRequiresBothNamesConfiguredAndListed`
  - `testUnsupportedWhenNamesMissing` (slice `unavailable`, `focus.set` → `unsupported`, runner never called for `run`), `testUnsupportedWhenNameNotInList`
  - `testOnIsNilBeforeFirstSet`, `testOnOptimisticAfterSuccessfulRun`, `testOnUnchangedAfterFailure`
  - **`testRunnerFailureSurfacesStderrFirstLine`** (stderr `"Error: Couldn't find shortcut\nusage…"` → `internal`, message `Error: Couldn't find shortcut`)
  - `testTimeoutIsUnavailable`, `testListFailureIsUnavailableWithStderr`, `testStatePreferredWhenReaderReturnsValue`, `testSixtySecondTickRefreshesSupported`

  `DictationServiceTests` (`DictationTranscriberFake` scripted):
  - `testStartStopReturnsFinalText` (partials "hello", "hello world"; stop → `{text:"hello world"}`)
  - `testStartWhileListeningIsInvalidState`, `testStopWhenIdleIsInvalidState`
  - `testNotDeterminedIsUnavailable`, **`testDeniedMicrophoneNamesMicrophone`**, `testDeniedSpeechNamesSpeech`, `testOnDeviceUnavailableIsUnavailableAndNeverStarts`
  - `testAutoStopAfter60sKeepsTextForStop` (`advance(by: 60)` → state finished; `dictate.stop` returns text then idle)
  - `testStreamErrorThenStopIsInternalThenIdle`, `testStopCancelsTranscriber`
  - **Run** `swift test --filter 'FocusServiceTests|DictationServiceTests'` → FAIL.
- [ ] **Step 2: Implement** (real `SpeechTranscribing` adapters last, behind `#available`). **Run** → PASS; `swift build` clean. **Commit** `feat(mac): focus via shortcuts and dictation service` on `task/N6`.

**Acceptance:** tests green; no file read of `Assertions.json` anywhere (`grep -r Assertions.json Sources/LedgeMac` empty). **Review Focus pins:** denied/unsupported paths surface messages, never silent failure; no cloud speech.

---

## TCC matrix (confirm every row in S4)

| Service | Permission | Info.plist key / entitlement to confirm in S4 | Denied-state message |
|---|---|---|---|
| CalendarService (calendar) | Calendars (full access) | `NSCalendarsFullAccessUsageDescription`; `com.apple.security.personal-information.calendars` | "Calendars access denied — enable Ledge in System Settings › Privacy & Security › Calendars" |
| CalendarService (reminders) | Reminders (full access) | `NSRemindersFullAccessUsageDescription`; same entitlement | "Reminders access denied — … › Reminders" |
| AudioService | none (input-mute property access: confirm no Microphone prompt) | none (`com.apple.security.device.audio-input` only if S4 shows it is required) | — / "Microphone access denied — …" if S4 requires |
| DisplayService | none (private DisplayServices) | none | — |
| PowerActionsService | none for keep-awake/pmset/SAC lock; Accessibility + Automation (System Events) for the lock fallback | `NSAppleEventsUsageDescription`; `com.apple.security.automation.apple-events` | "Accessibility access denied — … › Accessibility" (action → `unsupported`) |
| WindowsService | Accessibility | none (`AXIsProcessTrustedWithOptions`) | "Accessibility access denied — … › Accessibility" |
| AppLauncherService | none | none | — |
| CaptureService | Screen Recording (also covers `screencapture` child: confirm) | none (`CGPreflightScreenCaptureAccess`) | "Screen Recording access denied — … › Screen & System Audio Recording" |
| ClipboardService | Paste from Other Apps (macOS 15.4+/26 pasteboard privacy: confirm applicability) | none known | "Paste from Other Apps access denied — … › Paste from Other Apps" |
| CameraService | none (CoreMediaIO running-state property only) | none | — |
| MediaService | Automation → Music, Automation → Spotify | `NSAppleEventsUsageDescription`; `com.apple.security.automation.apple-events` | "Automation access denied — allow Ledge to control Music in … › Automation" |
| FocusService | none (Shortcuts may show its own prompt) | none | — |
| DictationService | Microphone + Speech Recognition | `NSMicrophoneUsageDescription`, `NSSpeechRecognitionUsageDescription`; `com.apple.security.device.audio-input` | "Microphone access denied — …" / "Speech Recognition access denied — …" |

## Contract gaps found

1. **`Clock`, `ManualClock`, `CommandRunning`, `CommandError`, `LedgeError` are not in T0.3's file list or §3.4** (index §2.1 names `Clock` in LedgeCore only; `CommandRunning` appears nowhere; a type named `Clock` shadows `Swift.Clock`). Amend T0.3 to produce them with the signatures in "W3 conventions" so six parallel tasks do not each invent their own.
2. **`Hub.connectedClients` is absent from the §3.4 `Hub` signature** (it exists only as `appinfo.connectedClients`); N3's SSE-gated polling needs `Hub.connectedClients: Int { get async }`.
3. **Settings key paths and access are unspecified.** Needed: `settings.display.windowsTarget` (a `NSScreen.localizedName`; two identical monitors share a name, first match wins) and `settings.focus.onShortcut` / `offShortcut`; and `ConfigStore.read<T>(_:default:)`'s first argument, plus how services observe changes (assumed: re-read at tick/action time, no push).
4. **Units and id types in §3.2 are unstated:** assumed unix seconds `Int` for `Event.start/end`, `Reminder.due`, `clipboard.items[].at`; `windows[].id` and `windows.snap.id` = `Int` (CGWindowID); `audio.outputs[].id` = CoreAudio device UID string; `media.elapsed/duration` = seconds `Double`.
5. **`AudioSlice.outputVolume` and `outputMuted` are non-optional**, but HDMI/DisplayPort outputs (likely, with two external displays) have no software volume. Default: whole slice `unavailable` (loses the output list). Recommended CHANGE: make both optional, then N2 publishes `ok` with nil.
6. **`display.keepAwake` is produced by PowerActionsService but the `display` slice is DisplayService's** and `Hub.publish` replaces a whole slice. Resolved inside N2 with `KeepAwakeState.shared`; also `display.sleep` is listed under both services, resolved to PowerActionsService.
7. **No push for permission changes.** There is no `permissions.changed` signal; services re-check on `didBecomeActive` and timers (N1 60 s, N3 2 s), so a fresh grant can take up to 60 s to clear `unavailable "Grant access"` unless the user returns to Ledge.
8. **`Paths` has no `captures` dir.** N4 uses `paths.appSupport/captures`; C5's `claude.injectImage` containment check must use the same path (suggest adding `Paths.captures`).
9. **Vendored mediaremote-adapter has no home or packaging step.** N5 owns new `vendor/mediaremote-adapter/**`; T0.1/Q4's `build-app.sh` must copy it to `Contents/Resources/mediaremote-adapter/` and `codesign` the framework with the same identity (hardened runtime).
10. **No `dictation` slice**, so the UI gets only the final `{text}` on `dictate.stop`; no live partials or listening indicator (P2, acceptable).
11. **Target-display picker is needed by both N3 and N4**; parallel ownership forces a duplicate (`WindowsSnapGeometry.targetScreen` vs `CaptureTargetPicker`). Alternative: one shared `LedgeCore/DisplayTargeting.swift` added to T0.3.
12. **`media.command` `shuffle`/`repeat` carry no value**, so they are defined here as toggle (shuffle) and cycle off→all→one (repeat).

## Resolutions (orchestrator, applied to index §3.2–§3.7 and T0.1/T0.3)
1. `Clock` is named **`LedgeClock`**; `LedgeClock`, `ManualClock`, `CommandRunning`/`CommandResult`/`FakeCommandRunner`, `LedgeError` are created by T0.3 (read "Clock" above as `LedgeClock`).
2. `Hub.connectedClients` exists (T0.3).
3. Settings are read via `hub.settings()` / `hub.settingsChanges()`; key paths fixed in index §3.7.
4. Units/ids fixed in index §3.7 (unix seconds `Int`, `CGWindowID` `Int`, CoreAudio UID string).
5. `audio.outputVolume`/`outputMuted` are optional in the contract.
6. `display.keepAwake` shared state stays inside N2 (`KeepAwakeState` actor, both services in N2).
7. Permission changes: re-check on app activation + 5 s polling while clients are connected (I1); N-services re-query authorization on every refresh tick and on `permissions.request`.
8. `Paths.captures` and `Paths.canvas` exist (T0.3); N4 and C5 share them.
9. `vendor/mediaremote-adapter/**` is owned by N5; build-app.sh packaging hook is in T0.1.
10. No dictation slice (P2): UI gets text from `dictate.stop`.
11. Target-display picker is the shared `DisplayChooser` in `LedgeCore`; N3/N4 must use it (delete any private copy from their plans).
12. `media.command` shuffle = toggle, repeat = cycle off→all→one.
