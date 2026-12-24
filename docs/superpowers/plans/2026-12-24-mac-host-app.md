# Mac Host App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the Mac app into a menu bar host with a settings window, keep the dashboard on the iPad only, and have the iPad chime when something needs you.

**Architecture:** The Mac window loads the existing web UI with `?view=host`, which renders a status strip and the settings screen without the dashboard. `settings.ui.mode` stays as stored: anything other than `window` means iPad access is on, so there is no migration. The chime is a small Web Audio module that watches the store on paired devices.

**Tech Stack:** Swift 6 (AppKit, WKWebView, Swift Testing), React 19, TypeScript, zustand, Vitest.

**Spec:** `docs/superpowers/specs/2026-12-24-mac-host-app-design.md`

## Global Constraints

- All work happens in a separate git worktree (superpowers:using-git-worktrees), after this plan is committed. Never run `scripts/build-app.sh` in the main checkout: its `build/Ledge.app` is the rollback copy. The script writes to the `build/` of its own checkout. Run `npm --prefix ui ci` in the new worktree first.
- Settings, permissions, agent connections and pairing stay Mac-only. Existing settings files load without errors.
- No network listener while iPad access is off. New installs start off (`SettingsUI` already defaults to `.window`).
- The browser demo (`npm run dev:mock`) keeps showing the dashboard. The settings view is requested explicitly, never inferred from the connection being local.
- The chime never pauses, replaces or takes over audio: no `<audio>` or `<video>`, `navigator.audioSession.type = 'ambient'`, silent where `audioSession` is missing.
- Holding and timeout behaviour is unchanged apart from who counts as able to answer.
- Never touch the real `~/.claude`, send keystrokes to a real Terminal, or quit the user's running Ledge in tests.
- Commit messages use `type(scope): summary` and end with `Co-Authored-By: Claude Sonnet 5.6 <noreply@anthropic.com>`.

## Review Focus

- "Pair iPad" while iPad access is off: it turns access on first (Tasks 5 and 6).
- "Pair iPad…" while the window is open on another section: it moves to iPad access, every time (Task 5).
- An iPad that wakes or reconnects with requests already waiting: no chime (Task 7).
- One iPad with two live streams during a reconnect: counted once (Task 2).
- Unsaved General changes, then iPad access toggled, then Save: the toggle survives (Task 4).

---

### Task 1: Only paired devices can answer

**Files:**
- Modify: `Sources/LedgeClaude/ClaudeService.swift`, `Sources/LedgeApp/Composition.swift`, `Sources/LedgeApp/AppDelegate.swift`
- Test: `Tests/LedgeClaudeTests/AgentApprovalTests.swift`

**Interfaces:**
- Produces: `ClaudeService.init(shared: ClaudeShared = .shared)`. Its watcher is `await hub.remoteClients > 0`.

- [ ] **Step 1: Change the tests.** In `Rig`, remove the `visible` parameter and build `service = ClaudeService(shared: shared)`. Replace the parametrized `aPairedDeviceOrAVisibleWindowCounts(visible:)` with `onlyAPairedControlDeviceCounts()`: same body, with `await r.hub.clientConnected(remote: true)` always run. Keep `nobodyWatchingMeansNoWaitingForThreeAgents` as it is; it already covers the Mac window's own stream.
- [ ] **Step 2: Remove the window check.** Delete `windowVisible` from `ClaudeService` and `Composition.Adapters`, and delete `AppDelegate.windowIsShowing()` and `isWindowVisible`.
- [ ] **Step 3: Verify.**
  Run: `swift test --filter AgentApprovalTests && ! grep -rnE "windowVisible|windowIsShowing" Sources Tests`
  Expected: tests PASS and no matches.
- [ ] **Step 4: Commit** `fix(approvals): only a paired device counts as able to answer`

---

### Task 2: Publish connected paired devices

**Files:**
- Modify: `Sources/LedgeProto/Slices.swift`, `Sources/LedgeCore/Hub.swift`, `Sources/LedgeServer/SSE.swift`, `Sources/LedgeApp/AppInfoService.swift`
- Modify: `contracts/schema/slices/appinfo.json`, `contracts/fixtures/slices/appinfo/ok.json`, `ui/src/contract/{types,fixtures}.ts` (generated)
- Test: `Tests/LedgeCoreTests/HubTests.swift`, `Tests/LedgeAppTests/AppInfoServiceTests.swift`

**Interfaces:**
- Produces: `public struct ConnectedDevices: Codable, Sendable, Equatable { var control: Int; var view: Int; init(control:view:) }`
- Produces: `AppInfoSlice.connectedDevices: ConnectedDevices?` (JSON `connectedDevices: { control, view }`, optional in the schema, both members required)
- Produces: `Hub.clientConnected(remote: Bool = false, device: String? = nil)`, `clientDisconnected(remote:device:)` with the same defaults, `Hub.connectedDevices: ConnectedDevices` (distinct device ids; control when its stream is `remote`)

- [ ] **Step 1: Write the failing test** in `HubTests`:

```swift
@Test func connectedDevicesCountsEachDeviceOnce() async throws {
    let hub = Hub(paths: try makeTestPaths())
    await hub.clientConnected()                               // the Mac window
    await hub.clientConnected(remote: true, device: "ipad")
    await hub.clientConnected(remote: true, device: "ipad")   // reconnect overlap
    await hub.clientConnected(device: "wall")                 // view only
    #expect(await hub.connectedDevices == ConnectedDevices(control: 1, view: 1))
    await hub.clientDisconnected(remote: true, device: "ipad")
    #expect(await hub.connectedDevices == ConnectedDevices(control: 1, view: 1))
    await hub.clientDisconnected(remote: true, device: "ipad")
    #expect(await hub.connectedDevices == ConnectedDevices(control: 0, view: 1))
}
```

  In `AppInfoServiceTests.publishesVersionPortAndDisplayName`, set `connectedDevices = ConnectedDevices(control: 0, view: 0)` on the expected slice.
- [ ] **Step 2: Run** `swift test --filter "HubTests|AppInfoServiceTests"`. Expected: FAIL, `ConnectedDevices` not found.
- [ ] **Step 3: Implement.** In `SSE.swift`, pass the id from `case .device(let id, _)` to both calls. `AppInfoService` sets `info.connectedDevices = await hub.connectedDevices` before comparing with `previous`.
- [ ] **Step 4: Update the contract.** Add the schema property and `"connectedDevices": { "control": 1, "view": 0 }` to `ok.json`, then run `npm run contract:types`.
- [ ] **Step 5: Verify.** Run `swift test --filter "HubTests|AppInfoServiceTests|LedgeProtoTests" && npm run contract:check`. Expected: PASS.
- [ ] **Step 6: Commit** `feat(app): publish which paired devices are connected`

---

### Task 3: Capture and window map ignore Ledge's own window

**Files:**
- Modify: `Sources/LedgeMac/{WindowsSnapGeometry,WindowsService,CaptureAdapters,CaptureService}.swift`
- Test: `Tests/LedgeMacTests/{WindowsSnapGeometryTests,CaptureServiceTests,CaptureFakes}.swift`

**Interfaces:**
- Produces: `WindowsSnapGeometry.targetScreen(named: String?, screens: [ScreenInfo]) -> ScreenInfo?`
- Produces: `CaptureDisplayInventory(screens: [ScreenInfo])`

- [ ] **Step 1: Change the tests.** Replace the four `testTargetScreen…` tests with: named `"main"` returns `main`; `nil` returns `left` (the largest, 2560×1440) from `[main, left, above]`; `"Missing Display"` returns `left`. In `testCapturePickerPrefersNamedThenLargestNonLedge`, rename to `testCapturePickerPrefersNamedThenLargest`, drop `ledgeScreenIDs`, expect `studio.id` with no target name, then set `h.settings.target = "Built-in"` and expect `main.id`. Drop `ledgeScreenIDs` from `CaptureFakes`.
- [ ] **Step 2: Run** `swift test --filter "WindowsSnapGeometryTests|CaptureServiceTests|WindowsServiceTests"`. Expected: FAIL to compile.
- [ ] **Step 3: Implement.** Both become `DisplayChooser.pick(target: name, screens:)`. Delete `screenIDsHostingLedge` and the `ledgeScreenIDs` computation in the adapters. Keep `excludingOwnWindows: true`.
- [ ] **Step 4: Run** the same command. Expected: PASS.
- [ ] **Step 5: Commit** `refactor(mac): stop treating Ledge's window as a display hint`

---

### Task 4: Settings pages: General and cleanup

**Files:**
- Create: `ui/src/screens/settings/sections/General.tsx`
- Modify: `ui/src/screens/settings/{sections.ts,sections/Display.tsx,FirstRunGuide.tsx,ipad/IPadAccess.tsx}`
- Test: `ui/src/screens/settings/settings.test.tsx`, `ui/src/screens/settings/ipad/ipad.test.tsx`

**Interfaces:**
- Produces: a section `general` in a `General` group, listed first. Section `ipad` is retitled `iPad access` (was `Display & iPad access`).

- [ ] **Step 1: Write the failing tests.** In `ipad.test.tsx`, helpers call `openCategory('iPad access')`, and the paired-client test expects `Pairing and devices are managed on the Mac.`
  In `settings.test.tsx`: the category count becomes 13, tests that relied on Permissions being open by default call `openCategory('Permissions')`, and add:
  - `General saves launch at login and Mac notifications`: tick `Launch at login` and `Mac notifications`, click Save, expect `settings.set` params with both `true`.
  - `saving General keeps an iPad access change made meanwhile`: tick `Launch at login`, update the live settings slice to `ui: { mode: 'network' }`, click Save, expect params with `launchAtLogin: true` and `ui.mode: 'network'`.
- [ ] **Step 2: Run** `npm --prefix ui test -- settings ipad`. Expected: FAIL, no General category.
- [ ] **Step 3: Implement.**
  - `General.tsx`: two checkboxes writing `d.set('/launchAtLogin', checked)` and `d.set('/notifications', checked)`, labelled `Launch at login` and `Mac notifications`.
  - `sections.ts`: first entry `{ id: 'general', title: 'General', group: 'General', fields: ['launchAtLogin', 'notifications'] }`, with an icon and colour like its neighbours; retitle `ipad`.
  - `Display.tsx`: remove the `/display/target` field. Intro text: `Display name. Leave empty to use the largest screen.`
  - `IPadAccess.tsx` paired text: `Pairing and devices are managed on the Mac.`
  - `FirstRunGuide.tsx` last step: `Start a new session and check the AI tab on your iPad.`
- [ ] **Step 4: Run** `npm --prefix ui test -- settings ipad`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(settings): a General page for launch at login and notifications`

---

### Task 5: The settings-only host view

**Files:**
- Create: `ui/src/app/{HostApp.tsx,HostStatus.tsx,hostStatus.ts,host.css,Host.test.tsx}`, `ui/src/screens/settings/ipad/AccessToggle.tsx`
- Delete: `ui/src/screens/settings/ipad/ModeControl.tsx`
- Modify: `ui/src/app/Root.tsx`, `ui/src/store/ui.ts`, `ui/src/screens/settings/{index.tsx,ipad/IPadAccess.tsx,ipad/ipad.test.tsx}`

**Interfaces:**
- Consumes: `appinfo.connectedDevices` (Task 2); section `ipad` (Task 4).
- Produces: `/?view=host` renders `HostApp`. `window.ledgeShowSection(id: string): boolean` selects a settings section and returns `true` once mounted (Task 6 calls it).
- Produces: `useUi` gains `settingsSection?: string` and `showSettingsSection(id: string)`. The settings screen selects that section, then clears the field.
- Produces: `hostStatus(mode: SettingsSlice['ui']['mode'], devices?: { control: number; view: number }): { tone: 'off' | 'none' | 'view' | 'on'; text: string }`
- `HostApp.tsx` default-exports `HostApp` (starts the store, renders `HostView`) and exports `HostView` (status strip, settings screen, `ConfirmDialog`, `Toast`; registers `ledgeShowSection`).
- The status strip holds the status text, the `iPad access` switch and a `Pair iPad` button. The switch exists nowhere else: `ModeControl` goes, and its address list with Copy buttons moves into `IPadAccess.tsx`.
- `AccessToggle.tsx` exports `AccessToggle({ settings, lan }: { settings: SettingsSlice; lan?: LanSlice })` and `setIpadAccess(on: boolean): Promise<void>`, which reads the latest settings from the store and sends `settings.set` with `ui.mode` = `on ? (mode === 'window' ? 'network' : mode) : 'window'`. Turning off with paired devices confirms first: title `iPad clients will be disconnected`, button `Turn off`.

- [ ] **Step 1: Write the failing tests** in `Host.test.tsx`, and delete the two mode-picker tests from `ipad.test.tsx`:

```tsx
test.each([
  ['window', undefined, 'iPad access is off'],
  ['network', { control: 0, view: 0 }, 'No iPad connected · approvals go to the terminal'],
  ['network', { control: 0, view: 1 }, 'iPad connected, view only · approvals go to the terminal'],
  ['both', { control: 1, view: 0 }, 'iPad connected'],
  ['both', { control: 1, view: 1 }, '2 devices connected'],
] as const)('status for %s', (mode, devices, text) => {
  expect(hostStatus(mode, devices).text).toBe(text)
})

const mount = (mode: 'window' | 'network' | 'both') => renderScreen(<HostView />, { slices: {
  settings: { ...fx('settings'), data: { ...(fx('settings').data as SettingsSlice), ui: { mode } } },
  lan: fx('lan'), permissions: fx('permissions'), appinfo: fx('appinfo'),
} })
const sent = (calls: { name: string; params: unknown }[]) => calls.find((c) => c.name === 'settings.set')?.params
const access = () => screen.getByRole('switch', { name: 'iPad access' }) as HTMLInputElement

test('shows settings without the dashboard', () => {
  mount('network')
  expect(document.querySelector('[data-screen="settings"]')).toBeTruthy()
  expect(document.getElementById('pad')).toBeNull()
  expect(document.getElementById('mini')).toBeNull()
})

test('the switch is on for both, and turning it on from window writes network', async () => {
  const first = mount('both')
  expect(access().checked).toBe(true)
  first.unmount()
  const { actCalls } = mount('window')
  await flush(async () => fireEvent.click(access()))
  expect(sent(actCalls)).toMatchObject({ ui: { mode: 'network' } })
})

test('asks before turning access off while devices are paired', async () => {
  const { actCalls } = mount('both')
  fireEvent.click(access())
  expect(screen.getByText('iPad clients will be disconnected')).toBeTruthy()
  await flush(async () => fireEvent.click(screen.getByText('Turn off')))
  expect(sent(actCalls)).toMatchObject({ ui: { mode: 'window' } })
})

test('the Mac can jump to iPad access, again after moving elsewhere', async () => {
  mount('network')
  for (let i = 0; i < 2; i++) {
    await flush(async () => { expect(window.ledgeShowSection?.('ipad')).toBe(true) })
    expect(document.querySelector('[data-section="ipad"]')).toBeTruthy()
    fireEvent.click(screen.getByRole('button', { name: 'Permissions' }))
  }
})

test('Pair iPad turns access on and opens iPad access', async () => {
  const { actCalls } = mount('window')
  await flush(async () => fireEvent.click(screen.getByRole('button', { name: 'Pair iPad' })))
  expect(sent(actCalls)).toMatchObject({ ui: { mode: 'network' } })
  expect(document.querySelector('[data-section="ipad"]')).toBeTruthy()
})
```
- [ ] **Step 2: Run** `npm --prefix ui test -- Host`. Expected: FAIL, modules not found.
- [ ] **Step 3: Implement.** `Root.tsx` returns `<HostApp />` when `new URLSearchParams(window.location.search).get('view') === 'host'`, after the `/pair` check. `exchangeToken` already keeps the query string.
  `host.css`:

```css
#host { position: fixed; inset: 0; display: flex; flex-direction: column; gap: 12px; padding: 12px; --min-touch-size: 32px; }
#host #settings.on { position: static; flex: 1; min-height: 0; }
```
- [ ] **Step 4: Run** `npm --prefix ui test -- Host settings ipad`. Expected: PASS.
- [ ] **Step 5: See it.** Run `npm --prefix ui run build`, then `npm run dev:mock -- --port=0`, open `<address>/?view=host` at 960×680, and check that the strip and sidebar fit with no clipping, and that the `Turn off` confirmation and a toast (copy an address) show properly, since both were styled for the dashboard. Open `<address>/` and check the dashboard is unchanged. Stop the mock server by its PID.
- [ ] **Step 6: Commit** `feat(ui): settings-only view for the Mac window`

---

### Task 6: Menu bar app with a settings window

**Files:**
- Create: `Sources/LedgeApp/HostPolicy.swift`
- Delete: `Sources/LedgeApp/{UIModeController,WindowPlacer,HotKeyController,HotKeySpec}.swift`
- Modify: `Sources/LedgeApp/{WebWindow,AppDelegate,MenuBarController,NotificationController,main}.swift`
- Modify: `README.md`, `docs/qa/release-checklist.md`, `docs/qa/i5-manual-checklist.md`
- Test: `Tests/LedgeAppTests/ChromeTests.swift`

**Interfaces:**
- Consumes: `?view=host`, `window.ledgeShowSection` (Task 5).
- Produces:

```swift
enum HostPolicy {
    // nil while the LAN slice is loading. true when nothing is paired or the list can't be read.
    static func opensWindowAtLaunch(status: SliceStatus, lan: LanSlice?) -> Bool?
    static func modeForPairing(_ mode: UIMode) -> UIMode               // .window -> .network, else unchanged
    static func turningOffNeedsConfirmation(_ lan: LanSlice?) -> Bool  // lan?.devices?.isEmpty == false
    static func windowURL(port: Int, token: String) -> URL?            // http://127.0.0.1:<port>/?view=host#token=<token>
}
// WebWindow: init(url: URL), show(), show(section: String)
// MenuBarController.Command: settings, pair, iPadAccess(Bool); func update(iPadAccess: Bool)
// NotificationController.apply(claude: ClaudeSlice, enabled: Bool)
```

- [ ] **Step 1: Change the tests.** Delete `namedSidecarAndMainFallback`, `frameClamping`, `hotkeySpec` and `networkLaunchAndSwitchingModeUseFixtureWindow`. Drop `windowIsKey:` from the notification test. Add:

```swift
@Test func windowOpensAtLaunchUnlessSomethingIsPaired() {
    let ipad = LanDevice(id: "a", name: "iPad", scope: .control, pairedAt: 1)
    #expect(HostPolicy.opensWindowAtLaunch(status: .ok, lan: LanSlice(enabled: false, devices: [])) == true)
    #expect(HostPolicy.opensWindowAtLaunch(status: .ok, lan: LanSlice(enabled: true, devices: [ipad])) == false)
    #expect(HostPolicy.opensWindowAtLaunch(status: .error, lan: nil) == true)
    #expect(HostPolicy.opensWindowAtLaunch(status: .loading, lan: nil) == nil)
}

@Test func pairingTurnsAccessOn() {
    #expect(HostPolicy.modeForPairing(.window) == .network)
    #expect(HostPolicy.modeForPairing(.both) == .both)
}

@Test func turningAccessOffAsksWhenDevicesArePaired() {
    let ipad = LanDevice(id: "a", name: "iPad", scope: .control, pairedAt: 1)
    #expect(HostPolicy.turningOffNeedsConfirmation(LanSlice(enabled: true, devices: [ipad])))
    #expect(!HostPolicy.turningOffNeedsConfirmation(LanSlice(enabled: true, devices: [])))
}

@Test func theMacWindowAsksForTheSettingsView() {
    #expect(HostPolicy.windowURL(port: 47821, token: "t")?.absoluteString == "http://127.0.0.1:47821/?view=host#token=t")
}
```
- [ ] **Step 2: Run** `swift test --filter ChromeTests`. Expected: FAIL, `HostPolicy` not found.
- [ ] **Step 3: Implement.**
  - `WebWindow`: a titled, closable, miniaturizable, resizable window, 960×680, `minSize` 920×600, centred, title `Ledge`. No full screen, transparent title bar, placement or saved frames. Keep the navigation policy. `show(section:)` calls `show()`, then retries `window.ledgeShowSection?.('<section>') === true` every 100 ms, up to 50 times.
  - `AppDelegate`: remove the hotkey, `uiMode`, `displayTarget`, `framesURL` and the `paths` init parameter (update the call in `main.swift`). Decide once, on the first `lan` envelope that gives an answer, whether it comes from the snapshot or a later update (in `consume`): on `true`, `openWindow()?.show(section: "ipad")`. Reopening the app calls `openWindow()?.show()`. `.pair` sets `ui.mode = HostPolicy.modeForPairing(mode)` through `settings.set` if it differs, then `show(section: "ipad")`. `.iPadAccess(on)` sets `on ? modeForPairing(mode) : .window`; when turning off and `turningOffNeedsConfirmation`, ask first with an `NSAlert` like the Quit one: `iPad clients will be disconnected`, buttons `Cancel` and `Turn off`.
  - `MenuBarController`: status menu is `Settings…`, `Pair iPad…`, an `iPad access` item with a checkmark, separator, approvals waiting, `Quit Ledge`. Remove the `Window` main menu; keep `Edit`, so copy and paste work in the web view.
  - `NotificationController`: remove `windowIsKey`.
  - The activation policy stays `.accessory` from `main.swift`; nothing changes it again.
- [ ] **Step 4: Run** `swift test --filter ChromeTests && swift build`. Expected: PASS, no warnings from the touched files.
- [ ] **Step 5: Update the docs.**
  - README: opening pitch (the Mac hosts, the iPad shows), Install (`open` shows a menu bar app), Make it yours (no Option + Space; arrange widgets on the iPad), Pair an iPad (`iPad access` instead of Window / Both), the troubleshooting row, Data and privacy.
  - `i5-manual-checklist.md`: reword the pending row about switching modes to the `iPad access` menu item and page.
  - Release checklist, add by hand: the window opens at first launch only; Settings… and Pair iPad… land correctly; with the iPad closed and the Mac window open, ask Claude and then Codex for something that needs permission and both terminals prompt at once (if Codex's does not, Codex needs the watcher check too); lock the iPad and time how long the status strip takes to say no iPad (if it lags badly, close the stream while the page is hidden).
  - `docs/qa/system-verify.md` needs no change: it does not cover the dashboard window.
- [ ] **Step 6: Commit** `feat(app): make the Mac app a menu bar host`

---

### Task 7: The iPad chime

**Files:**
- Create: `ui/src/lib/chime/{events.ts,chime.ts,ChimeRuntime.tsx,chime.test.tsx}`
- Modify: `ui/src/store/{store.ts,types.ts}`, `ui/src/app/App.tsx`, `ui/src/screens/settings/ipad/ThisDevice.tsx`
- Modify: `README.md`, `docs/qa/release-checklist.md`
- Test: `ui/src/lib/chime/chime.test.tsx`, `ui/src/screens/settings/ipad/ipad.test.tsx`

**Interfaces:**
- Produces in `store`: `StoreState.snapshots: number`, starting at 0 and incremented in the same `setState` that applies a fetched snapshot (`loadSnapshot` and `refreshSnapshot`).
- `events.ts`: `type Attention = { approvals: Set<string>; sessions: Set<string>; timerDone: boolean }`, `attention(claude?: ClaudeSlice, timer?: TimerSlice): Attention` (pending approval ids, `needsYou` session ids, `timer.state === 'done'`), `isNewAttention(prev, next): boolean` (a new id in either set, or `timerDone` turning true).
- `chime.ts`: `chimeSupported()` (`'audioSession' in navigator` and `AudioContext` exists), `chimeOn()` / `setChimeOn(on)` (localStorage `ledge.chime`, off only when `'off'`), `chimeUnlocked()`, `unlockChime(): Promise<void>`, `playChime(): Promise<void>` (no-op unless supported, on and unlocked; at most one per 2000 ms), `subscribeChime(listener): () => void`.
- `ChimeRuntime()` renders nothing and works only when `useClient().kind === 'lan'`. It unlocks on `click` or `touchend`. It takes a fresh baseline, without sound, the first time it sees the claude slice, whenever `snapshots` changes, and after `stale`.

- [ ] **Step 0: Owner check, before any code.** The iPad is on plain HTTP, and it is not known whether Safari offers `audioSession` there. With Ledge open on the iPad at its usual address, connect Safari's Web Inspector from the Mac and run `'audioSession' in navigator`. On `true`, carry on. On `false`, stop and ask the owner: move to HTTPS and check again, or drop the rule that the chime stays silent without it, subject to the headphone test.
- [ ] **Step 1: Write the failing tests** in `chime.test.tsx`. Stub `AudioContext` with a fake that counts `createOscillator` calls, and define `navigator.audioSession = { type: 'auto' }`. Assert:
  - `chimes once for a new pending approval`: baseline, then add a pending approval through `useStore.setState`; `audioSession.type` is `'ambient'`, one chime, and the context ends suspended.
  - `stays quiet for what was already waiting after a reconnect`: set `stale: true`, then apply a slice with a new pending approval together with `snapshots + 1`; no chime.
  - `chimes for a session that starts needing you and for a finished timer`
  - `is silent without audioSession, when switched off, and before a tap`
  - `does not run in the Mac window`
  In `ipad.test.tsx`, for a paired client: a `Chime` switch, on by default, that writes `ledge.chime = 'off'` when turned off; the text `Tap anywhere to turn on sound` before unlock; without `audioSession`, a disabled switch and `This browser can’t play a chime without interrupting other audio.`
- [ ] **Step 2: Run** `npm --prefix ui test -- chime ipad`. Expected: FAIL, modules not found.
- [ ] **Step 3: Implement.** The tone is two sine notes, 880 Hz then 1320 Hz, 120 ms each, peak gain 0.15 with short ramps. Set `audioSession.type` before creating the context; `resume()` before playing and `suspend()` after the last note. No media elements. Mount `<ChimeRuntime />` in `App.tsx` beside `<PwaRuntime />`, and add the switch to `ThisDevice.tsx` below "Keep screen on".
- [ ] **Step 4: Run** `npm --prefix ui test -- chime ipad`. Expected: PASS.
- [ ] **Step 5: Update the docs.** One README line under "Pair an iPad". Release checklist, by hand on the real iPad: chime with music on headphones (music keeps playing); with the iPad silenced; after a reload, after one tap; and after a minute idle with no taps. If it fails only the last check, keep the audio context running instead of suspending it and repeat the headphone check.
- [ ] **Step 6: Commit** `feat(ipad): chime when something needs you`

---

### Final check

- [ ] Run `swift test --no-parallel`, `npm --prefix ui test`, `npm run contract:check`, `npm run contract:selftest`, `npm --prefix ui run build` and `./scripts/build-app.sh`. All pass. The existing `LANServiceTests.testWindowModeAddsNoListener` and `testModeSwitchWindowNetworkBothWindow` cover "no listener while off" and the old mode values.
- [ ] Switch over (the owner asked for this): quit the running Ledge and open the worktree's `build/Ledge.app`. To roll back, quit it and reopen the main checkout's `build/Ledge.app`.
- [ ] Owner's step: work through the by-hand checks.
