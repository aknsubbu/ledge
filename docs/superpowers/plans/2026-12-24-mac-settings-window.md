# Mac Settings Window Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the Mac window a small Mac settings app: a four-item sidebar, no card or status strip, changes saved as they are made.

**Architecture:** The Mac window gets its own shell (`ui/src/app/HostSettings.tsx`) built from the existing section components, so the iPad's settings screen is not touched. A second draft hook, `useAutoSaveDraft`, returns the same `SettingsDraft` shape and is the only writer of `settings.set` on that page.

**Tech Stack:** React 19, TypeScript, zustand, vitest + Testing Library; Swift, AppKit, WKWebView.

**Spec:** `docs/superpowers/specs/2026-12-24-mac-settings-window-design.md`

## Global Constraints

- The settings screen on the iPad and in the browser demo stays as it is: `ui/src/screens/settings/settings.test.tsx` passes unmodified.
- No setting is added or removed.
- Sidebar ids and order: `ipad`, `mac`, `agents`, `dashboard`; titles `iPad`, `Mac`, `Agents`, `Dashboard`.
- Window 820 × 600, minimum 720 × 520.
- Never touch the real `~/.claude`, install a hook, lock the screen or run the user's Shortcuts while building or testing.
- Work in a git worktree on a branch. Nothing is pushed.

## Review Focus

1. Typing in a field, then clicking a switch: both are saved and neither undoes the other (Task 1).
2. A change made while a save is in flight is saved after it (Task 1).
3. A failed save keeps what was typed, and it is sent again (Task 1).
4. "Add" then "Remove" without typing sends nothing; a saved row removed while a blank one is open is still removed (Task 1).
5. Typing, then changing group or closing the window, saves the text (Task 2; closing by hand, Task 4).

---

### Task 1: Saving as you go

**Files:**
- Modify: `ui/src/screens/settings/draft.ts` (export the pure parts; behaviour unchanged)
- Create: `ui/src/screens/settings/autosave.ts`
- Test: `ui/src/screens/settings/autosave.test.tsx`

**Interfaces:**
- Consumes: `SettingsDraft`, `validateSettings`.
- Produces: `useAutoSaveDraft(): SettingsDraft`, where `save()` sends everything sendable now (queued, resolves when done) and `discard()` drops unsent edits. From `draft.ts`: `setIn`, `overlay`, `equal`, `type Edits`, `applyEdit(base: SettingsSlice, edits: Edits, path: string, value: unknown): Edits`, `draftErrors(draft: SettingsSlice, changed: (keyof SettingsSlice)[]): ValidationError[]`, `tidy(payload: SettingsSlice, edits: Edits): SettingsSlice` (the hostname and HTTPS path trimming).

**Rules:**
- An edit's root is `/lan/<key>` under `lan`, otherwise `/<key>`, as `set` does today. A root with an error is left out of what is sent; the others go.
- The lists (`/dock`, `/scanRoots`, `/promptTemplates`, `/pinnedServers`) are sent whole. Blank rows are left out of what is sent and stay on screen. Blank means: a string that trims to empty; a template with no label and no text; a server with no label, folder, start command or log file.
- A row that is not blank and matches no saved row must be complete, or its list waits: a template needs label and text; a server needs key, label, and a key no other row has. Saved rows that are unchanged never block. Error copy: `Needed before this can be saved.` and `Another server already uses this key.` These join `d.errors`.
- The hook saves whenever its edits change, unless `document.activeElement` is a text, number or date input. (Task 2 calls `save()` on blur, Return and group change.)
- One save at a time. Each builds its payload when it starts, from the last value the Mac confirmed (the `saved`/`live` rule already in `draft.ts`, read through refs and `useStore.getState()`, not a closure) plus the current edits. It does nothing if that equals the confirmed value.
- After a success, drop an edit only if it is unchanged since it was sent and no row was left out of it. Compare the edit before trimming. No success toast; `act()` already toasts failures.

- [ ] **Step 1: Write the failing tests**

```tsx
const settings = () => fx('settings').data as SettingsSlice
function probe(respond?: HarnessOptions['respond'], data = settings()) {
  let d!: SettingsDraft
  function Probe() { d = useAutoSaveDraft(); return null }
  const { actCalls } = renderScreen(<Probe />, { slices: { settings: { ...fx('settings'), data } }, respond })
  return {
    get d() { return d },
    set: (path: string, value: unknown) => rtlAct(async () => d.set(path, value)),
    save: () => rtlAct(async () => { await d.save() }),
    sent: () => actCalls.filter((c) => c.name === 'settings.set').map((c) => c.params as SettingsSlice),
  }
}

test('saves each change as it is made', async () => {
  const p = probe()
  await p.set('/notifications', false)
  await p.save()
  expect(p.sent().map((s) => s.notifications)).toEqual([false])
})

test('queues a change made while a save is in flight', async () => {
  let release!: () => void
  const held = new Promise<ActionResult>((r) => { release = () => r({ ok: true }) })
  let calls = 0
  const p = probe(() => (++calls === 1 ? held : { ok: true }))
  await p.set('/launchAtLogin', false)
  await p.set('/notifications', false)
  expect(p.sent()).toHaveLength(1)
  await rtlAct(async () => release())
  await p.save()
  expect(p.sent()).toHaveLength(2)
  expect(p.sent()[1]).toMatchObject({ launchAtLogin: false, notifications: false })
})

test('holds back an invalid value and nothing else', async () => {
  const p = probe()
  await p.set('/approvalTimeoutSec', 5)
  expect(p.sent()).toEqual([])
  await p.set('/notifications', false)
  expect(p.sent()[0]).toMatchObject({ approvalTimeoutSec: 50, notifications: false })
  expect(p.d.draft.approvalTimeoutSec).toBe(5)
  expect(p.d.errors.map((e) => e.path)).toContain('/approvalTimeoutSec')
})

test('keeps a failed change and sends it again', async () => {
  let calls = 0
  const p = probe(() => (++calls === 1 ? { ok: false, error: { code: 'internal', message: 'disk full' } } : { ok: true }))
  await p.set('/units', 'F')
  expect(p.d.draft.units).toBe('F')
  await p.save()
  expect(p.sent().map((s) => s.units)).toEqual(['F', 'F'])
})

test('sends a new row once it is filled', async () => {
  const p = probe()
  await p.set('/dock/3', '')
  expect(p.sent()).toEqual([])
  await p.set('/dock/3', 'com.apple.Safari')
  expect(p.sent()[0]!.dock).toHaveLength(4)
})

test('adds and removes a blank row without sending', async () => {
  const p = probe()
  await p.set('/dock/3', '')
  await p.set('/dock/3', undefined)
  expect(p.sent()).toEqual([])
})

test('saves a removal while a new row is still blank', async () => {
  const p = probe()
  await p.set('/dock/3', '')
  await p.set('/dock/0', undefined)
  expect(p.sent()[0]!.dock).toEqual(['com.brave.Browser', 'com.apple.dt.Xcode'])
  expect(p.d.draft.dock).toHaveLength(3)
})

test('holds a half-filled row', async () => {
  const p = probe()
  await p.set('/promptTemplates/2', { id: 't', label: 'Ship', text: '' })
  expect(p.sent()).toEqual([])
  expect(p.d.errors.map((e) => e.path)).toContain('/promptTemplates/2/text')
  await p.set('/notifications', false)
  expect(p.sent()[0]!.promptTemplates).toHaveLength(2)
})

test('refuses two servers with one key', async () => {
  const p = probe()
  await p.set('/pinnedServers/1/key', 'ledge-ui')
  expect(p.sent()).toEqual([])
  expect(p.d.errors.map((e) => e.message)).toContain('Another server already uses this key.')
})

test('waits for both HTTPS paths', async () => {
  const data = settings()
  delete data.lan!.tls
  const p = probe(undefined, data)
  await p.set('/lan/tls', { certPath: '/c', keyPath: '' })
  expect(p.sent()).toEqual([])
  await p.set('/lan/tls', { certPath: '/c', keyPath: '/k' })
  expect(p.sent()[0]!.lan!.tls).toEqual({ certPath: '/c', keyPath: '/k' })
})

test('waits while a field is being typed in', async () => {
  const p = probe()
  const input = document.body.appendChild(document.createElement('input'))
  input.focus()
  await p.set('/countdown/label', 'Demo')
  expect(p.sent()).toEqual([])
  await p.save()
  expect(p.sent()[0]!.countdown!.label).toBe('Demo')
  input.remove()
})

test('keeps both when a switch is flipped straight after typing', async () => {
  const p = probe()
  const input = document.body.appendChild(document.createElement('input'))
  input.focus()
  await p.set('/countdown/label', 'Demo')
  input.blur()
  await p.set('/notifications', false)
  await p.save()
  expect(p.sent().at(-1)).toMatchObject({ notifications: false, countdown: { label: 'Demo' } })
  input.remove()
})
```

- [ ] **Step 2: Run** `npm --prefix ui test -- autosave` — Expected: FAIL, `./autosave` cannot be resolved.
- [ ] **Step 3: Implement** the exports in `draft.ts` and `useAutoSaveDraft` in `autosave.ts`, per the rules. Keep the blank and complete checks as pure functions beside the hook.
- [ ] **Step 4: Run** `npm --prefix ui test` — Expected: all pass, `settings.test.tsx` unchanged.
- [ ] **Step 5: Commit** `feat(ui): save settings as they are made`

---

### Task 2: The Mac window's shell

**Files:**
- Create: `ui/src/app/HostSettings.tsx` (sidebar, four groups, status), `ui/src/app/HostIPad.tsx` (the iPad group)
- Modify: `ui/src/app/HostApp.tsx` (render `HostSettings`; `ledgeShowSection` handling moves into it), `ui/src/app/host.css`, `ui/src/app/statusText.ts`, `ui/src/screens/settings/ipad/IPadAccess.tsx` (export `Addresses({ urls }: { urls?: string[] })` and use it)
- Delete: `ui/src/app/HostStatus.tsx`, `ui/src/screens/settings/ipad/AccessToggle.tsx` (only `HostStatus` used it)
- Test: `ui/src/app/Host.test.tsx`

**Interfaces:**
- Consumes: `useAutoSaveDraft()`; the section components in `screens/settings/sections/`; `DevicesList`, `PairingPanel`, `TlsPanel`, `Addresses`.
- Produces: `HostSettings()`; `HostIPad({ d }: SectionProps)`; `hostStatus(...)` also returns `short`.

**Layout:**
- Root: `<section id="settings" className="on host-settings" data-screen="settings">`. Use new class names (`host-nav`, `host-page`, `host-tab`), not `.settings-shell` or `.category`, whose 900 px breakpoint would collapse an 820 px window.
- `<nav aria-label="Settings">`, 180 px, four buttons with `aria-current="page"`. At its foot a dot and `short` with `role="status"`: `iPad off`, `No iPad`, `View only`, `iPad on`, `N devices`.
- Page: `<h1>` group title. Each block is an `<h3>` and a `<fieldset className="settings-fields" data-section={id} aria-label={heading}>`; the iPad page carries `data-section="ipad"`. Block ids are those in `sections.ts` (`general`, `permissions`, `claude`, `approval`, `templates`, `city`, `countdown`, `display`, `shortcuts`, `dock`, `scanRoots`, `pinnedServers`). Do not disable the fieldset while saving: it would throw focus out of the next field.
- Blocks, in order. Mac: `General`, `Permissions`. Agents: `AI tools`, `Approval`, `Prompt templates`. Dashboard: `City and units`, `Countdown`, `Window map`, `Focus shortcuts`, `Dock apps`, `Scan roots`, `Pinned servers`.
- The Mac button carries the blocked-permission count and `aria-description="N blocked"`.
- iPad page, in order: a switch labelled `iPad access` (`d.set('/ui/mode', …)`: off is `window`, turning on from `window` is `network`; with devices paired, turning off first confirms `iPad clients will be disconnected` / `Turn off`); the full `hostStatus().text`; then, behind `StatusGate` on `lan`, `DevicesList`, `PairingPanel`, `Addresses`; then `TlsPanel` with `warn={false}` inside `<details><summary>HTTPS</summary>`. When the listener is on without TLS, `Traffic on this network is not encrypted` (`data-testid="lan-tls-warning"`) sits above the details, outside them.
- The shell calls `d.save()` on bubbled blur, on Return in an input, and before changing group (`ledgeShowSection` included).
- Look: macOS conventions. Checkboxes drawn as switches, 13 px system text, controls 28 to 32 px tall (override the 44 px touch sizes under `#host #settings`), no border or card around the window's content.

- [ ] **Step 1: Rewrite `Host.test.tsx`.** Keep `mount`, `sent` and `access` and the tests for: the switch writing `network` from `window`; asking before turning access off; jumping to iPad access again (move away with the `Mac` button); a page asked for while settings load. Drop the `Pair iPad` button test (the menu bar does that in Swift). Replace the other two with:

```tsx
test.each([
  ['window', undefined, 'iPad off', 'iPad access is off'],
  ['network', { control: 0, view: 0 }, 'No iPad', 'No iPad connected · approvals go to the terminal'],
  ['network', { control: 0, view: 1 }, 'View only', 'iPad connected, view only · approvals go to the terminal'],
  ['both', { control: 1, view: 0 }, 'iPad on', 'iPad connected'],
  ['both', { control: 1, view: 1 }, '2 devices', '2 devices connected'],
] as const)('status for %s', (mode, devices, short, text) => {
  expect(hostStatus(mode, devices)).toMatchObject({ short, text })
})

const tab = (name: string) => screen.getByRole('button', { name })
const headings = () => screen.queryAllByRole('heading', { level: 3 }).map((h) => h.textContent)

test('opens on iPad with four groups and no Save bar', () => {
  mount('network')
  const nav = screen.getByRole('navigation', { name: 'Settings' })
  const buttons = within(nav).getAllByRole('button')
  expect(buttons).toHaveLength(4)
  ;['iPad', 'Mac', 'Agents', 'Dashboard'].forEach((name, i) =>
    expect(within(nav).getByRole('button', { name })).toBe(buttons[i]))
  expect(document.querySelector('[data-section="ipad"]')).toBeTruthy()
  expect(screen.queryByRole('button', { name: /Save|Discard/ })).toBeNull()
  expect(document.getElementById('pad')).toBeNull()
})

test("lists each group's settings in order", () => {
  mount('network')
  fireEvent.click(tab('Mac'))
  expect(headings().slice(0, 2)).toEqual(['General', 'Permissions'])
  expect(tab('Mac').getAttribute('aria-description')).toBe('1 blocked')
  fireEvent.click(tab('Dashboard'))
  expect(headings()).toEqual(['City and units', 'Countdown', 'Window map', 'Focus shortcuts', 'Dock apps', 'Scan roots', 'Pinned servers'])
})

test.each([
  ['leaving the field', (i: HTMLInputElement) => i.blur()],
  ['Return', (i: HTMLInputElement) => fireEvent.keyDown(i, { key: 'Enter' })],
  ['changing group', () => fireEvent.click(tab('Mac'))],
])('saves a typed value on %s, not while typing', async (_, commit) => {
  const { actCalls } = mount('network')
  fireEvent.click(tab('Dashboard'))
  const input = screen.getByLabelText('Countdown label') as HTMLInputElement
  input.focus()
  await flush(() => fireEvent.change(input, { target: { value: 'Demo' } }))
  expect(actCalls).toEqual([])
  await flush(() => { commit(input) })
  expect(sent(actCalls)).toMatchObject({ countdown: { label: 'Demo' } })
  expect(useToast.getState().message).toBeUndefined()
})

test('shows the unencrypted warning outside the folded HTTPS section', () => {
  mount('network')
  const warning = screen.getByTestId('lan-tls-warning')
  expect(warning.closest('details')).toBeNull()
  expect(screen.getByText('HTTPS', { selector: 'summary' }).closest('details')!.open).toBe(false)
})
```

- [ ] **Step 2: Run** `npm --prefix ui test -- Host` — Expected: FAIL (no `Settings` navigation).
- [ ] **Step 3: Implement** the shell, the iPad group, `short`, `Addresses` and the styles; delete the two files.
- [ ] **Step 4: Run** `npm --prefix ui test && npm --prefix ui run build && npm --prefix ui run lint` — Expected: all pass.
- [ ] **Step 5: Commit** `feat(ui): give the Mac window its own settings layout`

---

### Task 3: One line per template and server

**Files:**
- Modify: `ui/src/screens/settings/sections/Templates.tsx`, `PinnedServers.tsx`, `shared.tsx`; `ui/src/app/HostSettings.tsx`, `host.css`
- Test: `ui/src/app/Host.test.tsx`

**Interfaces:**
- Produces: `Templates({ d, fold }: SectionProps & { fold?: boolean })` and the same for `PinnedServers`; `TextField` and `NumberField` take `shown?: string`, a visible label while `label` stays the accessible name.

**Rules:**
- With `fold`, each row is a `<details>` whose summary is its label (or `Template N` / `Pinned server N`), holding the same fields and Remove. Visible labels: `Label`, `Text`; `Key`, `Label`, `Port`, `Folder`, `Start command`, `Log file`.
- A row is open if it has no label when it first appears, or has an error.
- Server rows need a stable React key (ids held in a ref and spliced on removal), or removing one moves the open state to its neighbour.
- A new server's key is `server-${Date.now().toString(36)}`: today's `server-<count + 1>` repeats after a removal. This applies with and without `fold`.
- Without `fold`, the two sections render as they do now.

- [ ] **Step 1: Write the failing tests**

```tsx
const rows = () => [...document.querySelectorAll<HTMLDetailsElement>('[data-section="pinnedServers"] details')]
const summaries = () => rows().map((r) => r.querySelector('summary')!.textContent)

test('shows servers as one line each and opens a new one', async () => {
  mount('network')
  fireEvent.click(tab('Dashboard'))
  expect(summaries()).toEqual(['Vite dev', 'API'])
  expect(rows().some((r) => r.open)).toBe(false)
  await flush(() => fireEvent.click(screen.getByRole('button', { name: 'Add server' })))
  expect(rows()[2]!.open).toBe(true)
})

test('removing a server leaves the others open or shut as they were', async () => {
  mount('network')
  fireEvent.click(tab('Dashboard'))
  rows()[1]!.open = true
  await flush(() => fireEvent.click(screen.getByRole('button', { name: 'Remove Pinned server 1' })))
  expect(summaries()).toEqual(['API'])
  expect(rows()[0]!.open).toBe(true)
})

test('gives a new server a key no other has', async () => {
  mount('network')
  fireEvent.click(tab('Dashboard'))
  const add = () => flush(() => fireEvent.click(screen.getByRole('button', { name: 'Add server' })))
  await add()
  await new Promise((r) => setTimeout(r, 2))
  await add()
  await flush(() => fireEvent.click(screen.getByRole('button', { name: 'Remove Pinned server 3' })))
  await add()
  const keys = screen.getAllByLabelText(/^Pinned server \d key$/).map((i) => (i as HTMLInputElement).value)
  expect(new Set(keys).size).toBe(keys.length)
})

test('shows templates as one line each', () => {
  mount('network')
  fireEvent.click(tab('Agents'))
  const lines = [...document.querySelectorAll('[data-section="templates"] summary')].map((s) => s.textContent)
  expect(lines).toEqual(['Run tests', 'Review diff'])
})
```

- [ ] **Step 2: Run** `npm --prefix ui test -- Host` — Expected: the four new tests FAIL.
- [ ] **Step 3: Implement** per the rules.
- [ ] **Step 4: Run** `npm --prefix ui test` — Expected: all pass, `settings.test.tsx` unchanged.
- [ ] **Step 5: Commit** `feat(ui): fold templates and pinned servers on the Mac`

---

### Task 4: The Mac window itself

**Files:**
- Modify: `Sources/LedgeApp/WebWindow.swift`, `AppDelegate.swift`, `MenuBarController.swift`

**Interfaces:**
- Produces: `WebWindow.commit()`, which runs `document.activeElement?.blur()` in the page.

- [ ] **Step 1: Size and close.** `contentRect` 820 × 600, `contentMinSize` 720 × 520. `WebWindow` becomes the window's `NSWindowDelegate` and calls `commit()` from `windowWillClose`; the web view is retained, so the save finishes.
- [ ] **Step 2: Quit.** In `applicationShouldTerminate`, before `shutDown()`: if there is a window, `commit()` then wait 300 ms.
- [ ] **Step 3: ⌘W.** Add a `Window` menu to the main menu with `Close Window` (`#selector(NSWindow.performClose(_:))`, key `w`).
- [ ] **Step 4: Run** `swift build && swift test --no-parallel` — Expected: all pass. This is AppKit and WebKit glue with no unit test; Task 5 lists the hand checks.
- [ ] **Step 5: Commit** `feat(app): size the settings window and keep what was typed on close`

---

### Task 5: Look at it, and record it

**Files:**
- Modify: `docs/qa/release-checklist.md`; `README.md` only where it describes the window

- [ ] **Step 1: Screenshot** all four groups at 820 × 600 and 720 × 520 against `node scripts/mock-server.mjs --port=0`, with headless Brave over CDP from a script in the scratchpad. Expected: no sideways scroll, nothing clipped, no console errors. Fix what is off and commit.
- [ ] **Step 2: Add to the release checklist**, as `By hand. Pending.`: type in a field then click a switch; type then change group; type then close with ⌘W and reopen; type then ⌘Q and reopen; Pair iPad… from the menu lands on the iPad group.
- [ ] **Step 3: Run** `npm --prefix ui test`, `npm --prefix ui run lint`, `npm run contract:check`, `swift test --no-parallel`, `./scripts/build-app.sh` — Expected: all pass.
- [ ] **Step 4: Commit** `docs: record the Mac settings window checks`
