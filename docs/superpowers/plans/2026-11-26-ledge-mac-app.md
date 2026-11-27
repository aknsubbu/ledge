# Ledge (Command Centre) Implementation Plan — INDEX

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. **Read this index fully, then only your own task block in the track file.**

**Goal:** A native macOS app, "Ledge", that renders the `command-centre-v5` wireframe as a live control surface: Claude Code session monitor/approver, Mac system monitor, calendar/tasks, Mac controls, media and a drawing canvas.

**Architecture:** One signed Swift `.app` (AppKit shell + `WKWebView`) that owns every OS permission. An embedded Hummingbird server (loopback TCP for the Mac window, Unix socket for Claude hooks, plus an optional **paired LAN listener** so the same UI runs in iPad Safari/PWA) pushes state slices over SSE to a Vite/React/TS frontend ported from the wireframe CSS. The user switches between **Mac window (incl. Sidecar)**, **iPad over the network**, or **both** at runtime (§3.8). Claude Code is observed through two tiny Swift shims (a hook shim and a statusline wrapper) that fail open.

**Tech Stack:** Swift 6.4 toolchain (language mode 5), SwiftPM, Hummingbird 2.x (SwiftNIO), AppKit/WKWebView, EventKit, CoreAudio, ApplicationServices (AX), ScreenCaptureKit, Vision, IOKit, Mach/libproc/getifaddrs; Vite + React 19 + TypeScript (strict) + Zustand + Vitest; JSON Schema (ajv) for the contract; macOS 15+ deployment target, arm64.

**Spec:** `docs/design/command-centre-v5.html` (copy of `/Users/anandkumarnuranisubramanian/Dev/ledge/command-centre-v5.html`; CSS/markup are the visual source of truth, JS is behavioral reference for the grid editor, sliders, media sheet, timer, canvas).

**Track files (one per workstream, same directory as the folder below):**
`docs/superpowers/plans/2026-11-26-ledge/`
- `W0-foundation-contract-spikes.md` — skeleton, contract, server/hub, mock backend, spikes S1–S5, probes P1–P3
- `W5-ipad-network-access.md` — probe P4, LAN listener + pairing (L1), iPad access UI (L2), PWA/iPad client (L3), end-to-end + human checklist (I6)
- `W1-ui-web.md` — all frontend tasks
- `W2-backend-system-and-claude.md` — system collectors + Claude integration
- `W3-native-mac-services.md` — Apple-framework services
- `W4-integration-polish-release.md` — wiring, chrome, QA, security, packaging
- `KICKOFF-PROMPTS.md` — paste-ready prompt per wave/agent

---

## Global Constraints

Every task's requirements implicitly include all of these.

- **Platform:** macOS 15.0 deployment target; build on Xcode 27.2 / Swift 6.4 with `swiftLanguageModes: [.v5]`; arm64 only.
- **Local only:** no telemetry, no analytics. Network egress is limited to Open-Meteo (weather); inbound LAN access exists only when the user turns it on (§3.8). No Anthropic keychain token read and no `/api/oauth/usage` call in v1.
- **Never disturb Claude Code:** the hook shim fails open — if Ledge is not reachable within 150 ms it exits 0 with empty stdout; for non-decision events a listener that accepts but never answers is waited on for only **20 ms** (S5: 150 ms gives p95 178 ms), so async events may be dropped while the app is stalled — accepted. It must never print anything to stdout except a valid decision JSON.
- **Dev safety:** no task and no test touches the real `~/.claude`. Spikes use a throwaway project dir with project-scoped `.claude/settings.json`. Installer tests use a temp `CLAUDE_CONFIG_DIR` and fixture files. The real installer runs only when the user chooses (task Q4). Build agents are themselves Claude sessions; a half-built PermissionRequest hook in the real settings would hang them.
- **Bind & auth:** the loopback listener binds `127.0.0.1` only; every `/api/*` request needs the bearer token (header, or the `HttpOnly; SameSite=Strict` cookie it is exchanged for), `Host` must equal `127.0.0.1:<port>`, any `Origin` must equal `http://127.0.0.1:<port>`, and `POST` needs `X-Ledge: 1`. The **LAN listener exists only when `settings.ui.mode` ≠ `window`**, binds only private-range interface addresses (never `0.0.0.0` or public addresses), and requires a **paired-device cookie**, an allow-listed `Host`, same-origin `Origin`, and `X-Ledge: 1` on `POST` (§3.8). Hook ingress is a Unix socket at `~/Library/Application Support/Ledge/run/ingest.sock` (dir `0700`, socket `0600`, peer uid checked). Settings, Claude-hook install, permissions, pairing and device management are **loopback-only actions**; an iPad can never reach them.
- **Sensitive data:** hook `tool_input`, commands and prompts are held in memory only; never written to disk or logs (log tool name + length only). Clipboard history is memory-only, max 20 items, and skips pasteboard items typed `org.nspasteboard.ConcealedType` or `org.nspasteboard.TransientType`.
- **Destructive actions** (terminate process, `git push`, sleep, lock) re-validate their target at execution time (pid **and** process start time; repo path under scan roots) and act only on the user's own processes; never on Ledge itself or pid ≤ 1.
- **Design:** logical design size **1152×792** = the interior of the wireframe's `#pad` after removing its 14 px bezel border (all absolute geometry such as `left:100px; bottom:92px` is relative to that box); the stage element carries `data-stage`, each screen root `data-screen="<name>"`, and components keep the wireframe's accessible names (nav `aria-label`s, "Review request", ✎ button) so QA can drive them; scale-to-fit to both window dimensions (wireframe `fit()` generalised, max 1.5); colours/typography/radii verbatim from the wireframe CSS; touch targets ≥ 44 px; static copy strings verbatim ("Needs you", "Working", "Done", "Review request", "Allow once", "Deny", "Resets in", "5-hour limit", "Weekly limit"). The iPad bezel (`#pad` border/radius) is wireframe chrome and is **not** ported.
- **View-only devices:** when `appinfo.client.scope === "view"` every action button is disabled with the tooltip "View-only device" (U1 provides `useCanAct()`; U3–U9 use it) and `act()` maps a 403 `denied` to that same toast.
- **Missing data is never zero:** absent/unavailable values render "—" (or a "Grant access" state), never `0%`, `0 GB`, or an empty box.
- **Budgets:** app idle CPU < 3 % of one core; RSS < 300 MB (app + WKWebView); hook shim p95 < 30 ms when app is up, < 50 ms when down; statusline wrapper adds < 40 ms to the original command.
- **Process:** TDD (failing test first), one commit per task step group on branch `task/<id>`, conventional commits, `swift test` + `npm test` + `npm run contract:check` green before reporting DONE. Parallel tasks never share a file (see **Owns**). Frozen files (below) are edited only by integration tasks.
- **Priority tags:** P0 = v1 must ship, P1 = v1 should ship, P2 = later.

## Review Focus

The five failure modes the spec implies but no feature list exercises. Each line has its test in the owning task (task id in brackets).

1. **App down / hook hangs → Claude session blocks.** Expect: shim exits 0 silently ≤ 50 ms when no socket or a stale socket file, and ≤ 50 ms p95 (20 ms reply wait) for non-decision events when the socket accepts but never answers; PermissionRequest wait is bounded by `approvalTimeoutSec` and the hook's configured `timeout` is larger. [C1, C2]
2. **Stale click applied to the wrong request.** User answers in the terminal; Ledge's card is stale; a later click must not approve a *different* request. Decisions are keyed by `approvalId` and only valid in state `pending`. [C2, U3]
3. **Out-of-order / lost events, crashes.** Async hooks don't guarantee order; sessions may die without `SessionEnd`. Status must not regress (`needsYou` → `working` only via resolution), and dead sessions are reaped by pid + start time. [C2, C6]
4. **Prompt injected into a busy or wrong target.** Injection only when status is `idle`/`done` (confirm dialog otherwise), only to a tab whose tty matches the session's tty, never to non-Terminal/iTerm/tmux terminals (clipboard fallback). [C5, I3]
5. **Permission denied / helper missing.** TCC denial (Calendar, Accessibility, Screen Recording, Automation, Location), Ledge relaunch with different signature, or hidden data: every slice reports `status: denied|unavailable` with a "Grant access" UI instead of blanks or crashes. [I1, N1–N6, U8]

6. **LAN exposure.** With LAN mode on, a hostile device on the same network must not reach `claude.decide`, `proc.terminate`, `claude.inject*`, `power.*`, settings or pairing: unpaired → 401, wrong Host (DNS rebinding) → 403, `view` scope → every action 403, loopback-only actions → 403 from LAN, brute-forced code → lockout, revoked device → immediate cut-off, no bind on public addresses. [L1, I6]

---

## 1. Research findings and decisions (what reads what)

### 1.1 Stack decision (the constraint that decides it)
Nearly every non-Claude feature needs an Apple framework **and** a TCC grant attributed to one signed `.app`: AX window snapping, CoreAudio volume/mic, EventKit, ScreenCaptureKit, Vision OCR, IOKit battery/keep-awake, Automation of Terminal. Swift and Xcode are installed; Rust is not. A Tauri + Rust core + Swift helper would put TCC prompts on a sidecar identity (unproven, spike S4) and add a third language. **Decision: single Swift app + embedded server + web UI.** Considered and rejected: Tauri+`sysinfo` (adds Rust toolchain and the TCC-sidecar risk), pure SwiftUI (discards the wireframe CSS and slows haiku-agent porting), Electron (heavy, same TCC issue).

### 1.2 "btop-style" system metrics
There is no library worth adding on macOS: btop itself calls kernel interfaces. Ledge calls the same ones (reference implementation to read, not depend on: `exelban/stats`, MIT).

| Metric | Source | Cadence |
|---|---|---|
| CPU total + per core | `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` tick deltas | 1 s |
| Memory used/total | `host_statistics64(HOST_VM_INFO64)` (used = active + wired + compressed, × page size; total = `hw.memsize`) | 2 s |
| Memory pressure | `sysctl kern.memorystatus_vm_pressure_level` → 1 normal, 2 warn, 4 critical (value `1` verified on this machine) | 2 s |
| Processes | `proc_listpids` + `proc_pidinfo(PROC_PIDTASKINFO / PROC_PIDTBSDINFO)` + `proc_pidpath`; CPU % from `pti_total_user+system` deltas | 2 s |
| Network | `getifaddrs` `if_data` byte deltas over interfaces that are up, excluding `lo*`, `awdl*`, `llw*`, `utun*`, `bridge*` (physical `en*` interfaces are **included**) | 1 s |
| Disk | `URLResourceKey.volumeAvailableCapacityForImportantUsageKey` on `/` | 30 s |
| Battery | `IOPSCopyPowerSourcesInfo` + `IOPSNotificationCreateRunLoopSource` (push) | event |
| Listening ports | `lsof -nP -iTCP -sTCP:LISTEN -Fpcn` | 5 s |
| Apple Silicon power/temps | `macmon` approach (IOReport). **P2, fragile** (newer macOS needs a private entitlement for energy counters). Out of v1. | — |

### 1.3 Claude Code data (verified against code.claude.com docs)
- **Statusline wrapper = metrics source.** Stdin JSON carries `session_id, transcript_path, cwd, model{id,display_name}, workspace{current_dir,project_dir}, cost{total_cost_usd,total_lines_added,total_lines_removed}, context_window{used_percentage,context_window_size,total_input_tokens,total_output_tokens}, rate_limits{five_hour{used_percentage,resets_at}, seven_day{…}, spend_limit{…}}`. `resets_at` = Unix epoch seconds; `rate_limits` only for Pro/Max/Ultra, only after the first API response, each window independently absent. Runs on session start, each assistant message, /compact, `refreshInterval`, at `resets_at`; debounced 300 ms; a new trigger cancels an in-flight run (write atomically). Status line hides while a permission prompt shows. **Chaining two statuslines is not documented** — the wrapper tees stdin, runs the user's original command with the same stdin and passes stdout through byte-identical. The user already has a `statusLine` configured; it is preserved.
- **Hooks = state, activity, approvals.** Events used: `SessionStart, SessionEnd, UserPromptSubmit, PreToolUse, PermissionRequest, Notification, Stop` (subagent events carry `agent_id` and roll up into the parent card). Common stdin: `session_id, transcript_path, cwd, permission_mode, hook_event_name`. `PermissionRequest` adds `tool_name, tool_input, permission_suggestions`. `Notification.notification_type` includes `permission_prompt` (fires after ~6 s of waiting), `idle_prompt`, `elicitation_dialog`, `agent_needs_input`. Non-blocking events use `"async": true` (command type only). `PermissionRequest` output: `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}`; deny = `behavior:"deny"` + `message` (+ `interrupt`) (**deny JSON reconstructed from the field table, confirm in S1**). Default hook timeout 600 s; set explicit `timeout`. Exit code other than 0/2 = non-blocking error.
- **Not documented → spikes, not facts:** whether the terminal dialog shows while the hook is pending; whether empty-stdout exit 0 falls back to the dialog; whether the hook is killed when the user answers in the terminal (S1). Rate-limit field presence on this account (S3). The wireframe's "auto-deny in 60 s" becomes **"fall back to the terminal after `approvalTimeoutSec` (default 50)"** unless the user opts into auto-deny.
- **Transcript JSONL is internal/unstable.** Not a dependency. Optional tolerant parser (P2) only for a nicer activity line; context %, tokens, cost, lines ± all come from the statusline JSON; activity comes from `PreToolUse` (`tool_name` + `tool_input` summary) and `Stop.last_assistant_message`.
- **Plan usage** has no documented source except statusline `rate_limits`. v1 uses only that. With no active session, show last-known values with "as of HH:MM" and a countdown to `resets_at`; an expired window (now > `resets_at`) shows "—", never 0 %. The undocumented OAuth endpoint (`/api/oauth/usage`, aggressive 429s, needs the user's keychain token) is explicitly out of scope.
- **Session control:** the user runs Claude **from a terminal** (Terminal.app is the only terminal installed). Prompt injection = AppleScript `do script … in <tab>` matched by tty (spike S2; fallback decision rule in S2: `brew install tmux` + `ledge claude` launcher using `tmux send-keys`). Interrupt = injected Escape (S2). SIGINT is documented only for headless, so it is not used. VS Code-hosted sessions (`--permission-prompt-tool=stdio`) are **monitor-only**; Ledge's user-level hooks will also fire for them. "+ New session" (P1) uses documented `claude --bg` and `claude agents --json` for managed sessions, and Terminal.app `do script` for interactive ones.
- **Pid/tty:** hook payload has no pid. The shim walks its parent chain (`getppid` + `proc_pidpath` until basename `claude`) and reports `claudePid` and `tty` (`ps -o tty=`).
- **Undocumented dirs** (`~/.claude/sessions/*`, `daemon/*`, `ide/*`, `jobs/*/state.json`): never relied on, never read for secrets; `*.key` files are never opened.

### 1.4 Feasibility matrix (API, permission, risk, priority)

| Wireframe feature | Mechanism | TCC / permission | Risk | Pri |
|---|---|---|---|---|
| Clock, focus timer | JS timers; timer stores `endsAt` so it survives reload | — | low | P0 |
| Up next + Join | EventKit `events(matching:)`; join URL regex over `url/location/notes` (zoom, meet, teams) | Calendars (full access) | low | P0 |
| Schedule / Tasks | EventKit events today / reminders due today, toggle complete | Calendars, Reminders | low | P0/P1 |
| Weather | Open-Meteo, city lat/lon set in Settings (CoreLocation later) | none (network) | low | P1 |
| Battery widget | IOKit; **iPad %: no API from Mac or Safari → cut**; subtitle becomes "AC · 1:20 left" | — | low | P1 |
| System shelf widget / Dev stats / Top processes | §1.2 | — | low | P0 |
| Quit process | SIGTERM, "Force" escalation after 3 s; guarded | — | med | P0 |
| Servers | `lsof`; filter system listeners (ControlCenter on :5000/:7000 here). **Logs/Restart only for pinned servers Ledge launched or has a start command + log path for** | — | med | P0 open/stop, P1 logs/restart |
| Repos at risk | `git status --porcelain=v2 --branch` per repo under scan roots (default `~/Dev`, depth 2); Push confirms | — | low | P0 |
| Claude limits ring | statusline `rate_limits` | — | med (may be absent) | P0 |
| Claude session cards | hooks + statusline | — | med | P0 |
| Review request / Allow / Deny | PermissionRequest long-poll | — | **high until S1** | P0 |
| Run tests / Summarize / Review diff / Commit | prompt templates injected via terminal bridge | Automation → Terminal | **high until S2** | P1 |
| Interrupt | injected Ctrl-C (`do script (ASCII character 3)`; Escape does NOT interrupt — S2) | Automation | med | P1 |
| Dictate | Speech framework (`SpeechAnalyzer` on 26+, `SFSpeechRecognizer` fallback) → text → inject | Microphone, Speech | med | P2 |
| + New session | `claude --bg` (managed) or Terminal `do script "cd dir && claude"` | Automation | med | P1 |
| Canvas draw | pointer events (+pressure if Sidecar delivers it, probe P1) | — | med | P1 |
| Grab Mac screen | ScreenCaptureKit `SCScreenshotManager` | Screen Recording | med | P1 |
| Send to <session> | save PNG, inject `@/path` prompt | Automation | high until S2 | P1 |
| Mode presets | action list run through other services | various | low | P1 |
| Mute mic | CoreAudio input mute, else input volume 0 + restore | — | med (some mics lack mute) | P1 |
| Camera off | **no global API → read-only "camera in use" indicator** (CoreMediaIO); toggle removed | — | cut/P2 | P2 |
| Focus | `shortcuts run <name>` (names set in Settings) | — | med | P1 |
| Keep awake | `IOPMAssertionCreateWithName(PreventUserIdleDisplaySleep)` | — | low | P0 |
| Volume | CoreAudio default output `kAudioHardwareServiceDeviceProperty_VirtualMainVolume` | — | low | P0 |
| Brightness | private `DisplayServices` (built-in); DDC for externals (user has two) | — | high (private) | P1 built-in, P2 DDC |
| Windows map + snap | `AXUIElement` set position/size; list via `CGWindowListCopyWindowInfo` + AX titles | Accessibility | med | P1 |
| Dock launcher | `NSWorkspace.openApplication`, icons via `NSWorkspace.icon(forFile:)` | — | low | P0 |
| Screenshot / Record | `screencapture -ic` / open Screenshot toolbar | Screen Recording | low | P1 / P2 |
| Text from screen | region capture → Vision `VNRecognizeTextRequest` → clipboard | Screen Recording | med | P1 |
| Clipboard history | `NSPasteboard.changeCount` polling 0.5 s | — | low | P1 |
| Lock | private `login.framework` `SACLockScreenImmediate` via `dlopen`; fallback Ctrl-Cmd-Q keystroke | Accessibility (fallback) | med — probe P3 | P1 |
| Display off / Sleep | `pmset displaysleepnow` / `pmset sleepnow` | — | low | P0 |
| Media mini-player + sheet | MediaRemote is entitlement-gated since macOS 15.4 → `ungive/mediaremote-adapter` (perl-hosted), AppleScript fallback for Music/Spotify | — | **high — probe P2** | P1 |
| Output devices list | CoreAudio devices; AirPlay routes not enumerable | — | med | P2 |
| iPad Safari / PWA client | same React app over the paired LAN listener; `fetch` SSE; PWA manifest, safe areas, visibility reconnect; Wake Lock only on HTTPS | none on Mac; macOS firewall prompt once for incoming connections | med — probe P4 | P1 |
| Pairing + device management | 6-digit code + QR, device cookie, scopes `control`/`view`, revoke | — | med | P1 |
| Commute widget | no data source | — | **cut** | — |
| Countdown widget | date in Settings | — | low | P1 |
| Note widget | `notes.md` in app support, debounced save | — | low | P1 |

### 1.5 Where the UI lives: Mac window **and** iPad over the network, switchable
The wireframe is iPad-shaped (1152×792 interior, "iPad 64 %", Pencil pressure) and this Mac has a 2518×1836 display that looks like a Sidecar iPad. **Both front-ends are first-class and the user switches between them at will** (decision D1, resolved):
- **Window mode (`settings.ui.mode = "window"`, default):** a borderless Mac window that can go native-fullscreen on a chosen display, including the Sidecar iPad. LAN listener off.
- **Network mode (`"network"`):** the LAN listener is on, the Mac window is not opened at launch, the app runs as a menubar accessory (the window can still be summoned from the menubar or hotkey). The iPad opens `http://<mac>.local:47822` in Safari (or the installed PWA) after one-time pairing.
- **Both (`"both"`):** window and LAN together; any number of clients at once, all showing the same live state.
- Switching is live (Settings → "Display & iPad access", or the menubar item "UI: Window / iPad / Both") with no restart: the LAN listener is added/removed at runtime and the window shown/hidden.
- Differences the plan accounts for: Pencil pressure is native in Safari (better than Sidecar, probe P1/P4 confirm); Wake Lock needs HTTPS (optional TLS, §3.8); iPad battery stays cut (no API); every action still executes **on the Mac**, whichever client sent it; per-client state is limited to UI conveniences (selected session).
---

## 2. Architecture

```
 Claude Code (terminal sessions)                 macOS frameworks
   │ hooks (command, async except PermissionRequest)   │ EventKit CoreAudio AX SCK Vision IOKit …
   │ statusLine (wrapper)                              │
   ▼                                                   ▼
 ledge-hook / ledge-statusline  ──HTTP over UDS──►  ┌──────────────────────── Ledge.app (Swift) ───────────────────────┐
 (Swift CLIs, ≤30 ms, fail open)  ingest.sock       │ LedgeServer: UDS ingest app  +  127.0.0.1 UI app (Hummingbird)    │
                                                    │      │ actions (POST)        ▲ snapshot + SSE                   │
                                                    │      ▼                       │                                  │
                                                    │ LedgeCore.Hub (actor): slice store, action router, config store  │
                                                    │      ▲            ▲             ▲               ▲               │
                                                    │ LedgeSystem  LedgeClaude    LedgeMac        (services)          │
                                                    │ cpu/mem/net  sessions/      calendar/audio/                      │
                                                    │ procs/ports  approvals/     windows/capture/                     │
                                                    │ repos/wx     usage/install  media/clipboard                      │
                                                    │ LedgeApp: NSApplication, WKWebView window, menubar, hotkey        │
                                                    └──────────────────────────────┬───────────────────────────────────┘
                                                                                   ▼  WKWebView → http://127.0.0.1:<port>/
                                                                       ui/ (React + TS, wireframe CSS) — also runs in Chrome
                                                                       against `npm run dev:mock` for agents and visual QA
                                                          also: iPad Safari / PWA → http://<mac>.local:47822/ (paired; optional; switchable)
```

**Services:** every module exposes types conforming to `LedgeService` (frozen signature below). `Composition.swift` (frozen after T0.3) lists them all; stubs exist from day one, so module tasks only replace stub internals.

### 2.1 Repository layout (created by T0.1; ownership in §5)
```
Package.swift
Sources/
  LedgeProto/      Codable contract models + slice envelope + action DTOs (no deps; used by app and shims)
  LedgeCore/       Hub, SliceStore, ActionRouter, ConfigStore (atomic JSON), Paths, Clock, Logger
  LedgeSystem/     CPU/Mem/Net/Disk/Procs/Ports/Repos/Weather/Power collectors
  LedgeClaude/     IngestHandlers, SessionRegistry, ApprovalBroker, UsageStore, Installer, TerminalBridge, Reaper
  LedgeMac/        Calendar, Reminders, Audio, Display, Power actions, Windows(AX), Capture, Clipboard, Media, Focus
  LedgeShimCore/   shared shim logic (UDS client, ancestor-process walk, original-command runner); depends on LedgeProto only; unit-tested (owned by C1)
  LedgeServer/     Hummingbird apps: UI (static, /api/*) and ingest (UDS); auth middleware; SSE
  LedgeApp/        executable: NSApplication, WKWebView window, menubar, hotkey, Composition.swift, main.swift
  ledge-hook/      thin executable (main.swift only) over LedgeShimCore
  ledge-statusline/thin executable (main.swift only) over LedgeShimCore
Tests/<Module>Tests/
contracts/         schema/*.json (source of truth), fixtures/**.json, README.md
ui/                Vite React TS app (src/{app,store,screens,widgets,lib,styles,mock})
scripts/           build-app.sh, make-dev-cert.sh, dev.sh, mock-server.mjs
Resources/         Info.plist, Ledge.entitlements, AppIcon.icns
docs/{design,spikes,superpowers/plans}
spikes/            throwaway probe code (s1..s5, p1..p3) — never imported by products
```

### 2.2 Frozen files (edited only by integration tasks I1–I5)
`Sources/LedgeApp/Composition.swift`, `Sources/LedgeServer/Routes.swift`, `Sources/LedgeServer/AuthPolicy.swift` and `ListenerRegistry.swift` (complete after T0.3), `ui/src/widgets/registry.ts` and `ui/src/screens/index.ts` (created complete by U1, with lazy-import stubs for every widget/screen), `Package.swift` (T0.1 declares all targets and dependencies up front; a module needing a new dependency requests it via the **contract-change protocol**, §6).

---

## 3. The contract (frozen at end of T0.2; changes follow §6)

Source of truth: `contracts/schema/*.json` (JSON Schema 2020-12). Swift types in `LedgeProto` and TS types in `ui/src/contract/` must match; `npm run contract:check` validates every file in `contracts/fixtures/` against the schemas, `swift test --filter LedgeProtoTests` decodes **and re-encodes** every fixture and compares canonical JSON, `npm test` parses every fixture through the generated TS types.

### 3.1 Slice envelope (all slices)
```
Slice<T> { rev:Int, status:"ok"|"loading"|"denied"|"unavailable"|"error", message:String?, updatedAt:Int /*unix s*/, data:T? }
```
`GET /api/snapshot` → `{ "slices": { "<name>": Slice, … } }`. `GET /api/events` (SSE): event `slice` data `{"name":"system","slice":Slice}` on every change; `: ping` comment every 15 s; client reconnects with `Last-Event-ID = rev` is **not** needed (snapshot on reconnect).
`GET /api/assets/<kind>/<id>` serves binary assets registered by services via `Hub.registerAsset` (kinds: `artwork`, `capture`, `icon`); auth required; `id` must match `[A-Za-z0-9._-]+` (anything else → 404, so no path traversal).

### 3.2 Slice data shapes
| slice | `data` | producer |
|---|---|---|
| `system` | `{cpu:{pct,perCore:[pct]}, mem:{usedBytes,totalBytes,pressure:"normal"\|"warn"\|"critical"}, disk:{freeBytes /*"important usage" capacity: includes purgeable space, so it is ≥ `df` free*/,totalBytes}, net:{downBps,upBps}, cores:Int}` | B1 |
| `procs` | `{rows:[{pid,startedAt,name,group,cpuPct,rssBytes,killable}]}` (top 8 by CPU) | B2 |
| `servers` | `{rows:[{key,label,port,pid?,upSec?,state:"up"\|"down",source:"pinned"\|"discovered",canOpen,canStop,canRestart,canLogs}]}` | B3 |
| `repos` | `{scannedAt, rows:[{path,name,branch?,uncommitted,ahead,behind,hasUpstream,atRisk}]}` sorted atRisk first | B4 |
| `claude` | `{sessions:[Session], approvals:[Approval]}` | C2 |
| `usage` | `{fiveHour?:Window, sevenDay?:Window, asOf?:Int, source:"statusline"\|"none"}`; `Window={usedPct:Double(0–100), resetsAt:Int}` | C3 |
| `calendar` | `{next?:Event, today:[Event]}`; `Event={id,title,start,end,allDay,joinUrl?}` | N1 |
| `reminders` | `{openCount, today:[{id,title,done,due?}]}` | N1 |
| `weather` | `{tempC,tempF,condition,code,city,fetchedAt}` | B5 |
| `power` | `{percent?,source:"ac"\|"battery",charging,minutesRemaining?}` | B6 |
| `media` | `{state:"playing"\|"paused"\|"stopped",app?,title?,artist?,album?,elapsed?,duration?,shuffle?,repeat?,artworkRev?}` (artwork bytes at `GET /api/assets/artwork/<artworkRev>`; `elapsed` is the position at `updatedAt`, the UI interpolates while playing) | N5 |
| `audio` | `{outputVolume?,outputMuted?,inputMuted?,outputs:[{id /*CoreAudio device UID string*/,name,active}]}` (volume/mute are nil for HDMI/DisplayPort outputs with no software volume) | N2 |
| `display` | `{brightness?,builtIn,keepAwake}` | N2 |
| `focus` | `{supported,on?}` | N6 |
| `windows` | `{screen:{w,h},windows:[{id,app,title,x,y,w,h,frontmost}]}` (target display, Ledge's own windows excluded) | N3 |
| `clipboard` | `{items:[{id,preview,at}]}` | N4 |
| `camera` | `{inUse}` | N4 |
| `permissions` | `{items:[{kind:"calendars"\|"reminders"\|"accessibility"\|"screenRecording"\|"automationTerminal"\|"microphone"\|"speech"\|"location"\|"notifications",state:"granted"\|"denied"\|"notDetermined"\|"unknown"}]}` | I1 |
| `layout` | `{version:1, placed:{[widgetKey]:[x,y,w,h]}}` (6×4 grid) | B7 |
| `settings` | see `contracts/schema/settings.json` (scan roots, pinned servers, units, hotkey, approvalTimeoutSec, onApprovalTimeout:"fallthrough"\|"deny", prompt templates, focus shortcut names, dock bundle ids, display target) | B7 |
| `modes` | `{active?, presets:[{id,name,actions:[Action]}]}` | B7 |
| `note` | `{text}` | B7 |
| `timer` | `{durationSec, state:"idle"\|"running"\|"paused"\|"done", endsAt?, pausedRemainingSec?}` (server-side so every client agrees) | B7 |
| `lan` | loopback clients: `{enabled, port, urls:[String], tls:Bool, pairing?:{code,expiresAt,scope,url,qrAssetId}, devices:[{id,name,scope,pairedAt,lastSeenAt?,lastIp?}]}`; **LAN clients receive only `{enabled}`** | L1 |
| `appinfo` | `{version,port,displayName,connectedClients, client:{kind:"window"\|"lan", scope?:"control"\|"view"}}` (`client` is injected per listener by `AuthPolicy.filter`, so each UI knows what it is) | LedgeApp |

`Session = {id, pid?, tty?, terminal:"terminalApp"|"iterm"|"tmux"|"vscode"|"unknown", canInject, cwd, project, branch?, startedAt, lastEventAt, status:"working"|"needsYou"|"done"|"idle", activity, contextPct?, tokensIn?, tokensOut?, costUsd?, linesAdded?, linesRemoved?, model?, permissionMode?}`
`Approval = {id, sessionId, tool, summary, detail?, cwd, createdAt, deadlineAt, state:"pending"|"allowed"|"denied"|"expired"|"resolvedElsewhere"}` (resolved items linger 5 s, then drop).

### 3.3 Actions (`POST /api/actions/<name>`, body JSON → `{ok:true,data?}` | `{ok:false,error:{code,message}}`)
Error codes: `notFound, invalidState, denied, unavailable, unsupported, badRequest, internal`.

| action | params | result | owner |
|---|---|---|---|
| `claude.decide` | `{approvalId, decision:"allow"\|"deny"}` | — (`invalidState` if not pending) | C2 |
| `claude.inject` | `{sessionId, text, force?}` (single line, ≤ 2000 chars; `force` = user confirmed injecting into a busy session) | `{via:"terminal"\|"clipboard"}` | C5 |
| `claude.injectImage` | `{sessionId, path, caption?, force?}` (`path` must be under Ledge's `captures/` or `canvas/` dir) | same | C5 |
| `claude.interrupt` / `claude.focusTerminal` | `{sessionId}` | — | C5 |
| `claude.newSession` | `{dir, managed:Bool}` | `{sessionId?}` | C7 |
| `claude.install.preview` / `.apply` / `.uninstall` | `{}` | `InstallPlan` / `{backupPath}` / — | C4 |
| `proc.terminate` | `{pid, startedAt, force}` | — | B2 |
| `server.open\|stop\|restart\|logs` | `{key}` | logs → `{lines:[String]}` | B3 |
| `repo.open\|push` | `{path}` | push → `{output}` | B4 |
| `calendar.join` / `reminders.toggle` | `{eventId}` / `{id,done}` | — | N1 |
| `media.command` | `{cmd:"toggle"\|"next"\|"prev"\|"shuffle"\|"repeat"}` (`shuffle` toggles; `repeat` cycles off → all → one) | — | N5 |
| `audio.setVolume` / `audio.setMuted` / `audio.setInputMuted` / `audio.setOutput` | `{value:0…1}` / `{muted}` / `{muted}` / `{id}` | — | N2 |
| `display.setBrightness` / `display.sleep` | `{value}` / `{}` | — | N2 |
| `power.keepAwake` / `power.lock` / `power.sleep` | `{on}` / `{}` / `{}` | — | N2 |
| `focus.set` | `{on}` | — | N6 |
| `windows.snap` | `{id, rect:{x,y,w,h}}` fractions 0…1 of target display | — | N3 |
| `app.launch` | `{bundleId}` | — | N3 |
| `capture.screen` / `capture.ocr` | `{}` | `{path,url}` (`url` = `/api/assets/capture/<name>`) / `{text}` (also copies to clipboard) | N4 |
| `dictate.start` / `dictate.stop` | `{}` | — / `{text}` (P2) | N6 |
| `note.set` | `{text}` | — | B7 |
| `timer.start` / `timer.pause` / `timer.reset` | `{durationSec?}` / `{}` / `{}` | — | B7 |
| `lan.pairing.start` | `{scope:"control"\|"view"}` (**loopback only**) | `{code,url,expiresAt,qrAssetId}` | L1 |
| `lan.pairing.cancel` / `lan.device.revoke` / `lan.device.rename` | `{}` / `{id}` / `{id,name}` (**loopback only**) | — | L1 |
| `clipboard.copy` | `{id}` | — | N4 |
| `canvas.save` | `{pngBase64}` | `{path}` | I4 |
| `mode.apply` | `{id}` | `{results:[{action,ok,error?}]}` | I4 |
| `modes.setActive` | `{id?}` (internal: called by I4's `ModesService`; **B7 is the only publisher of the `modes` slice**, so presets edits can never clobber `active`) | — | B7 |
| `layout.set` / `settings.set` | full value | — | B7 |
| `permissions.request` / `permissions.openSettings` | `{kind}` | — | I1 |

### 3.4 Frozen Swift service signature
```swift
public protocol LedgeService: Sendable {
    var name: String { get }
    func start(hub: Hub) async           // register slices, spawn tasks; must return promptly
    func stop() async
    func handle(action: String, params: Data) async throws -> Data?   // return nil = "not mine"
}
public actor Hub {
    public func publish<T: Codable & Sendable>(_ name: String, status: SliceStatus, message: String?, data: T?)
    public func snapshot() -> [String: SliceEnvelope]
    public func subscribe() -> AsyncStream<SliceUpdate>
    public var connectedClients: Int { get }              // live SSE clients; incremented/decremented by the SSE route
    public func settings() async -> SettingsSlice         // current settings (defaults until B7 loads the file)
    public func settingsChanges() -> AsyncStream<SettingsSlice>
    public func updateSettings(_ s: SettingsSlice) async  // called ONLY by B7's SettingsService
    public func registerAsset(kind: String, _ provider: @escaping @Sendable (_ id: String) async -> AssetData?)  // AssetData { bytes: Data, contentType: String }
    public func perform(action: String, params: Data) async throws -> Data?   // fan-out to services
    public var paths: Paths { get }; public var config: ConfigStore { get }
}
```

**Pinned T0.3 names:** `Hub(paths: Paths)`; `Paths(appSupport: URL, dotLedge: URL)` with `Paths.default()` and `Paths.fromEnvironment()` (`LEDGE_HOME` set ⇒ `appSupport = $LEDGE_HOME`, `dotLedge = $LEDGE_HOME/dot`; unset ⇒ `~/Library/Application Support/Ledge` and `~/.ledge`); derived: `run = appSupport/run`, `ingestSocket = run/ingest.sock`, `tokenFile = appSupport/token`, `binDir = dotLedge/bin`, `originalStatusline = dotLedge/original-statusline.json`, `captures = dotLedge/captures`, `canvas = dotLedge/canvas` (**no spaces** in any path that is later typed into Claude as `@path` or used in a hook command); `LedgeError(code:message:)`; `protocol LedgeLogging { func log(_ level: LogLevel, _ message: String) }` (redaction rule: callers never pass tool_input/command/prompt text); `HookReply.Decision: allow | deny | none`. `LedgeService.handle` returns `nil` = "not mine", `Data("{}".utf8)` = success with no result; `ActionRouter` wraps results as `{ok:true,data?}`.

**Shared helpers (T0.3, `LedgeCore`, public):** `protocol LedgeClock { func now() -> Date; func sleep(for: Duration) async throws }` with `SystemClock` and `ManualClock` (named `LedgeClock` because `Clock` shadows `Swift.Clock`; every "injected Clock" in the tracks means this); `protocol CommandRunning { func run(_ exe: String, _ args: [String], timeout: TimeInterval) async throws -> CommandResult }` (`CommandResult{status:Int32,stdout:Data,stderr:Data}`) with `ProcessCommandRunner` and `FakeCommandRunner`; `struct LedgeError: Error { code: ErrorCode; message: String }` (codes per §3.3); `struct ScreenInfo { id, name, frame, visibleFrame, isMain }` and pure `DisplayChooser.pick(target: String?, screens: [ScreenInfo]) -> ScreenInfo?` (named target → that screen; missing/nil → largest non-Ledge screen; used by N3, N4, I5).

### 3.5 Ingest protocol (shim → Ledge, HTTP/1.1 over the Unix socket)
- `POST /ingest/hook` body `{"v":1,"event":"PermissionRequest","payload":<raw stdin JSON>,"claudePid":Int?,"tty":String?,"termProgram":String?,"ts":Int /*unix ns at shim start*/}`.
  - Non-decision events: respond `204` immediately.
  - `PermissionRequest`: response held open until decision. `200 {"decision":"allow"|"deny"|"none","message":String?}`. **S1/S5 findings:** if the shim dies the held connection closes (S5: detected in ~3–5 ms via `consumeWithCancellationOnInboundClose`), but answering the dialog in the terminal does NOT kill the hook (S1: it runs on to its deadline). So `resolvedElsewhere` is inferred, not signalled: the shim self-terminates at `approvalTimeoutSec`, and any later event for the same session (`PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `UserPromptSubmit`, `Stop`, `SessionEnd`) sweeps that session's pending approvals to `resolvedElsewhere`. A late Ledge reply after a terminal answer is ignored by Claude.
- `POST /ingest/statusline` body `{"v":1,"payload":<raw stdin JSON>,"claudePid":Int?,"tty":String?,"ts":Int}` → `204`.
- Shim stdout rules: `ledge-hook PermissionRequest` prints decision JSON only for `allow`/`deny`; `ledge-hook <other>` prints nothing; `ledge-statusline` prints only what the original command printed (byte-identical), or nothing if none.
- Hook config the installer writes (command path is stable: `~/.ledge/bin/ledge-hook`, refreshed by the app at launch):
  `PermissionRequest` → `{"type":"command","command":"~/.ledge/bin/ledge-hook PermissionRequest","timeout": approvalTimeoutSec+20}`; `SessionStart, SessionEnd, UserPromptSubmit, PreToolUse, PostToolUse, PostToolUseFailure, Notification, Stop` → same shape with `"async": true` (`PostToolUse`/`PostToolUseFailure` are the resolved-elsewhere signal; their firing is verified in the C4 live gate — if absent the sweep still works via the next `PreToolUse`/`Stop`). `statusLine.command` → `~/.ledge/bin/ledge-statusline`; the original statusLine object is saved to `~/.ledge/original-statusline.json`.

### 3.6 Session status machine (owned by C2; precedence rules)
| event | effect |
|---|---|
| `SessionStart` | create session, `idle` |
| `UserPromptSubmit` | `working`, clear `done` |
| `PreToolUse` | `working` unless a pending approval exists (but a `PreToolUse` for the same session whose `ts` is later than the Approval's `createdAt` sweeps it to `resolvedElsewhere`); `activity` = summarized tool call |
| `PermissionRequest` | create Approval `pending`; session `needsYou` |
| `Notification` `permission_prompt`/`elicitation_dialog`/`agent_needs_input` | `needsYou` (no Approval if none pending) |
| `Notification` `idle_prompt` | `idle` unless `done` |
| decision sent / `PostToolUse` for same tool / `Stop` | pending Approval resolved; session → `working` (decision) or `done` (`Stop`) |
| `Stop` | `done`; `activity` = first 80 chars of `last_assistant_message` |
| `PermissionRequest` answered `deny` with `interrupt:true` | **no `Stop` fires (S1)** — Ledge sets the session `idle` itself and resolves the Approval `denied` |
| `SessionEnd` | remove session |
| any event with `agent_id` | updates parent's `activity` only; never creates a card. **Exception:** a subagent `PermissionRequest` creates an Approval on the parent session (otherwise its hook would block with no reply) |
Per-session `lastTs`: a status-changing event with `ts < lastTs` is ignored (except `SessionEnd`). Sessions with no events for 60 min and a live pid → `idle`; dead pid (pid + start time) → reaped (C6).

### 3.7 Shapes the tracks need pinned (T0.2 writes these into the schemas)
- **Session exchange:** `POST /api/session` with `Authorization: Bearer <token>` (token taken from the URL fragment `#token=`), empty body → `204` + `Set-Cookie: ledge_token=<token>; HttpOnly; SameSite=Strict; Path=/`. Every later request relies on the cookie plus `X-Ledge: 1`. This is the only endpoint that accepts the bearer header without the cookie.
- **`InstallPlan`:** `{settingsPath:String, alreadyInstalled:Bool, diff:String /*unified-diff text for display*/, changes:[{kind:"addHook"|"replaceStatusLine"|"keep", event?:String, detail:String}], warnings:[String]}`. `claude.install.apply` returns `{backupPath:String}`.
- **`settings` data keys (schema `contracts/schema/settings.json`, `version:1`):** `approvalTimeoutSec:Int(10…120, default 50)`, `onApprovalTimeout:"fallthrough"|"deny"`, `units:"F"|"C"`, `city?:{label,lat,lon}`, `scanRoots:[String]` (default `["~/Dev"]`), `repoOpener:[String]` (default `["code","{path}"]`), `pinnedServers:[{key,label,port,cwd?,startCommand?,logPath?}]`, `focus:{onShortcut?,offShortcut?}`, `dock:[bundleId]` (≤ 8), `display:{target?:String, windowsTarget?:String}` (display names), `hotkey:String` (default `"alt+space"`), `promptTemplates:[{id,label,text}]` (single-line `text`), `countdown?:{label,date /*ISO-8601 date*/}`, `hideDockIcon:Bool`, `launchAtLogin:Bool`, `notifications:Bool`, `ui:{mode:"window"|"network"|"both"}` (default `window`), `lan:{port:Int (default 47822), hostnames:[String], tls?:{certPath,keyPath}, blockedActions:[String] (default `[]`; actions a paired `control` device may NOT call, editable on the Mac only)}`.
- **Fixtures export (TS):** `ui/src/contract/fixtures.ts` exports `fixtures.slices[<name>][<variant>]` (variant = `ok|loading|denied|unavailable|…`), `fixtures.actions[<name>].{request,response}`, `fixtures.hooks[<Event>]`, `fixtures.statusline[<name>]`.
- **SSE pings** are comments, invisible to `EventSource`; the UI reads the stream with `fetch` + a stream reader, and the mock server (T0.4) must emit `: ping` every 15 s.
- **Capability flags:** Dictate and Record are hidden in v1 (UI constants `false`), not driven by a slice. `updatedAt` is whole unix seconds, so media `elapsed` interpolation may be off by up to 1 s (accepted).
- **Units and ids:** all `*At`, `start`, `end`, `due`, `resetsAt`, `at` fields are unix **seconds** as `Int`; window `id` is the `CGWindowID` as `Int`; `Approval.id`/`Session.id` are strings; audio output `id` is the CoreAudio device UID string. Settings key paths used across tasks: `settings.display.windowsTarget`, `settings.display.target`, `settings.focus.onShortcut`, `settings.focus.offShortcut` (services read via `hub.settings()` and react to `hub.settingsChanges()`).
- **Shared directories:** `Paths.captures` and `Paths.canvas` live under `~/.ledge/` (no spaces, so `@path` references work); C5's `claude.injectImage` path check, N4 and I4 all use `Paths`, never hand-built paths. Anywhere the tracks say `$LEDGE_HOME/captures` or `<appSupport>/captures`, read `Paths.captures`.
- **Service ordering and shared state:** `Composition.swift` lists `ManagedSessionService` (C7) **before** `TerminalService` (C5): C7 handles `claude.inject|interrupt|focusTerminal` only for sessions it manages (`Session.managed == true`) and returns `nil` otherwise, so C5 serves the rest. C2–C7 share state through `ClaudeShared` (owned by C2, `Sources/LedgeClaude/ClaudeShared.swift`) holding the registry, broker and metrics sink; tests call `ClaudeShared.install(_:)` to inject fakes. No other module uses it.
- **Modes:** a preset action is `{action: String /*any action name from §3.3*/, params: JSONValue}`; `mode.apply` executes them sequentially through `hub.perform`.
- **Additional fields:** `Session.managed?: Bool`; `claude.newSession` params `{dir, managed, prompt?}` (`prompt` is the initial prompt for `claude --bg`); ingest body also carries `tmux: Bool?` (true when `TMUX` is set in the shim's environment).
- **Vendored code:** `vendor/mediaremote-adapter/**` (N5, from probe P2) is copied by `scripts/build-app.sh` into `Contents/Resources/mediaremote-adapter` and any nested framework/dylib is codesigned inside-out before the app (T0.1 builds this hook; it is a no-op while `vendor/` is absent).
- **Request bodies:** the UI server accepts bodies up to 16 MB (needed by `canvas.save`); set once in T0.3, tested (17 MB → 413).
- **Settings-visible signal:** none. Permission re-checks run every 5 s while `Hub.connectedClients > 0` (non-prompting, cheap queries) and on app activation.
- **LAN mode:** fully specified in §3.8 (P1, built by L1–L3, verified by I6); no further contract change is needed.
- **Added ownership (index §5):** `ui/src/screens/home/**` → U2; `ui/src/screens/settings/**` → U10; `ui/src/lib/{format,throttle,keys}*`, `ui/src/components/{StatusGate,PermissionPrompt,Toast,ConfirmDialog}*`, `ui/src/test/**`, `ui/package.json`, `ui/vite.config.ts` → U1.

### 3.8 UI front-ends and LAN access (owned by L1/L2/L3; listeners scaffolded by T0.3)
- **Listeners:** T0.3 builds a `ListenerRegistry` actor (`add(ListenerSpec)`, `remove(id)`) where `ListenerSpec = { id, bind: BindAddress, auth: AuthPolicy, extraRoutes: (Router)->Void, tls: TLSConfig? }`; the same API routes are mounted on every listener. `protocol AuthPolicy { func authorize(_ req: RequestInfo) -> AuthDecision; func filter(sliceName: String, _ env: AnySliceEnvelope, principal: Principal) -> AnySliceEnvelope; func allows(action: String, principal: Principal) -> Bool }` with `enum Principal { case loopback; case device(id: String, scope: DeviceScope) }`, `enum AuthDecision { case allow(Principal); case deny(status: Int, code: String); case rateLimited(retryAfter: Int) }`, `AnySliceEnvelope` (type-erased envelope returned by `Hub.snapshot()`), and `RequestInfo` carrying method, path, headers, peer address and `onStreamClose`; `ListenerRegistry.closeStreams(where: (Principal) -> Bool)` lets a revoke cut a device's open SSE streams. T0.3 ships `LoopbackAuth` (§Global Constraints); L1 ships `PairedDeviceAuth`. The loopback listener (`127.0.0.1:47821`) is always on.
- **LAN listener:** exists only while `settings.ui.mode` ∈ {`network`,`both`}; port `settings.lan.port` (default 47822); bound to each private-range interface address (RFC1918 `10/8 172.16/12 192.168/16`, link-local `169.254/16`, Tailscale CGNAT `100.64/10`, IPv6 ULA `fc00::/7`), never `0.0.0.0` or global addresses; re-evaluated on network change (`NWPathMonitor`); `LANService` (L1, `Sources/LedgeServer/LAN/`) owns the lifecycle and reacts to `hub.settingsChanges()`.
- **Pairing:** started on the Mac only (`lan.pairing.start{scope}`): one-time 6-digit code, TTL 5 min, single use; 5 wrong attempts from an IP → that IP locked 10 min and the code invalidated. QR (asset kind `qr`, CoreImage `CIQRCodeGenerator`) encodes `http(s)://<lan-host>:<port>/pair?c=<code>`. `POST /lan/pair {code, deviceName}` → `Set-Cookie: ledge_device=<256-bit random>; HttpOnly; SameSite=Lax; Path=/; Max-Age=31536000` (Lax because iOS standalone-PWA launches are top-level navigations); only `SHA-256(token)` is stored in `devices.json` (`0600`). Revoke (`lan.device.revoke`) invalidates immediately and closes that device's SSE streams.
- **LAN request rules:** device cookie required (except `GET /pair`, `POST /lan/pair`, and the static pairing page assets); `Host` ∈ {current LAN addresses, `<hostname>.local`, `settings.lan.hostnames`} + port; `Origin` (if present) equals `<scheme>://<Host>`; `POST` needs `X-Ledge: 1`; per-device rate limit 20 actions/s.
- **Scopes:** `control` may POST actions; `view` may only read (`GET /api/snapshot|events|assets`) and every action → `403 denied`. Even `control` devices are denied the **loopback-only** set: `settings.set`, `claude.install.*`, `permissions.*`, `lan.*`. Everything else in §3.3 is allowed for `control` (including `layout.set`, `note.set`, `timer.*`, `canvas.save`, `claude.decide`).
- **Redaction for LAN clients (`PairedDeviceAuth.filter`):** `lan` → `{enabled}`; `settings` → drops `pinnedServers[].startCommand/logPath`, `scanRoots`, `repoOpener`, `lan`, `focus` shortcut names; `permissions` allowed; Claude `approvals[].detail` allowed (the user is deciding from it) but `cwd` shown as basename only.
- **Pins decided in W5 (L1/L2/L3 are the source):** pair response body and an `X-Ledge-Bearer` fallback for cookie loss (only if P4 shows the standalone PWA drops the cookie); `Secure` cookie flag when TLS is on; `429` carries `Retry-After`; `Session.cwd` is basename-only for LAN clients; `qr` assets are denied to LAN devices; unpaired visitors may fetch only `/pair`, `/assets/**` and the manifest; wrong and expired codes are indistinguishable to the client; unreadable TLS config ⇒ the LAN listener refuses to start (no silent HTTP fallback); `fe80::/10` is rejected, Tailscale `utun*` is allowed; a client detects it is a LAN client from `appinfo.client`. `control` devices can use every non-loopback-only action (including `proc.terminate`, `repo.push`, `claude.inject*`, `power.*`) unless listed in `settings.lan.blockedActions`; use pairing scope `view` for a read-only device.
- **Transport:** plain HTTP by default (anyone on the same network can read traffic and the cookie); Settings shows a standing warning while TLS is off and recommends a trusted home network or Tailscale. Optional HTTPS via `settings.lan.tls` (e.g. `tailscale cert`, mkcert) using `HummingbirdTLS`/NIOSSL (declared in T0.1's `Package.swift`); HTTPS gives the PWA a secure context (Wake Lock, service worker).
- **Mode switching:** `settings.ui.mode` changes through `settings.set` (loopback only). `LANService` adds/removes the LAN listener; `UIModeController` (I5, `LedgeApp`) shows/hides the window and flips the activation policy (`network` ⇒ accessory/menubar-only). The menubar menu offers "UI: Window / iPad / Both" and "Pair iPad…" (opens Settings on the pairing card).
- **iPad client behaviours (L3):** PWA (`display:standalone`, `orientation:landscape`, icons, `apple-mobile-web-app-capable`), `viewport-fit=cover`, scale-to-fit from `visualViewport`, overscroll/zoom/long-press-callout suppressed on the stage, snapshot refetch + SSE reconnect on `visibilitychange`/`pageshow`/`online`, banner "Disconnected from Mac — retrying", Wake Lock when available (else a toggleable video keep-awake fallback), Pencil pressure via pointer events.

---

## 4. Waves, dependencies, assignment

```
W0: T0.1 ─► T0.2 (contract) ─► T0.3 (hub+server) ─► T0.4 (mock+TS types)         ║ spikes S1–S5, P1–P3 run in parallel with T0.2–T0.4
W1 (after T0.3+T0.4): U1 ─► {U2 U3 U4 U5 U6 U7 U8 U9 U10}      (UI, parallel; against mock)
W2 (after T0.3, parallel with W1):  System: B1 B2 B3 B4 B5 B6 B7     Claude: C1 ─► C2 ─► {C3 C4 C5 C6} ; C7 (P1)
W3 (after T0.3, parallel with W1/W2): N1 N2 N3 N4 N5 N6
W5 (iPad/LAN, parallel): L1 (after T0.3; needs the ListenerRegistry) ; L2 (after U1+U10+L1 interfaces) ; L3 (after U1) ; P4 probe with the human + P1 ; I6 e2e after L1–L3 and I1
W4: I1 ─► I2 I3 I4 I5 (parallel) ─► Q1 Q2 Q3 ─► Q4 Q5 ;  I6 optional
Gates: L1 needs S4 only for firewall/signing notes, L3 needs P4 results for Wake Lock/pressure choices; C2 needs S1,S5; C5 needs S2; C4 needs S3; N-tasks needing TCC need S4; N5 needs P2; N2(brightness,lock) needs P3; I5 needs P1.
```
Each task carries **Wave / Depends / Model / Agent / Owns** in its block. Max useful parallelism: W0 spikes (5) → W1+W2+W3 (≈ 20 tasks across three worktrees' worth of areas). Cap concurrent agents at **6** to keep review and merges tractable.

### 4.1 Model assignment rule
- **orchestrator** (the main session; Opus-class if available): T0.2 contract, spike decisions, integration reviews, merges.
- **sonnet** (`model: "sonnet"`): hooks, state machine, servers, installer, grid editor, AX, CoreAudio, EventKit, ScreenCaptureKit, anything with concurrency, permissions, or private APIs.
- **haiku** (`model: "haiku"`): tasks fully determined by fixtures + contract with no OS permissions and no concurrency: static component ports, simple collectors (disk, power, weather parse), mock server, settings stores, docs, packaging scripts.
- Escalate a failing haiku task to sonnet after **two** failed attempts; never retry the same prompt a third time.

### 4.2 Assignment table
| Task | Title | Model | Agent type | Pri |
|---|---|---|---|---|
| T0.1 | Skeleton, toolchain, signing, app bundle script | sonnet | general-purpose | P0 |
| T0.2 | Contract schemas + fixtures + types | orchestrator | — | P0 |
| T0.3 | Hub, ConfigStore, server (UI+ingest), composition root | sonnet | general-purpose | P0 |
| T0.4 | Mock backend + TS type generation | haiku | general-purpose | P0 |
| S1 | PermissionRequest behaviour spike | sonnet (+human runbook) | general-purpose | P0 |
| S2 | Terminal injection spike | sonnet (+1 consent click) | general-purpose | P0 |
| S3 | Statusline wrapper + rate_limits spike | sonnet (+human runbook) | general-purpose | P0 |
| S4 | Signing + TCC persistence spike | sonnet (+human grants) | general-purpose | P0 |
| S5 | UDS ingest + disconnect + shim latency spike | sonnet | general-purpose | P0 |
| P1–P3 | Sidecar window, MediaRemote, brightness/lock/Focus probes | sonnet (+human for P1) | general-purpose | P1 |
| P4 | iPad Safari over LAN probe (mDNS name, SSE across sleep, Pencil pressure, PWA cookie persistence, Wake Lock, firewall prompt) | sonnet (+human with iPad) | general-purpose | P1 |
| U1 | UI foundation (tokens, shell, nav, fit, store) | haiku | general-purpose | P0 |
| U2 | Grid engine + edit mode | sonnet | general-purpose | P0 |
| U3 | Claude screen + approval modal | sonnet | general-purpose | P0 |
| U4 | Dev screen | haiku | general-purpose | P0 |
| U5 | Day screen + focus timer | haiku | general-purpose | P0 |
| U6 | Mac screen | sonnet | general-purpose | P1 |
| U7 | Canvas screen | sonnet | general-purpose | P1 |
| U8 | Home widgets + permission-state UI | haiku | general-purpose | P0 |
| U9 | Media mini-player + sheet | haiku | general-purpose | P1 |
| U10 | Settings screen (gear in nav; Claude connect/disconnect with diff preview, permissions checklist, scan roots, pinned servers, city, shortcuts, dock apps, display target, approval timeout) | sonnet | general-purpose | P0 |
| B1 | CPU/mem/pressure/net/disk | sonnet | general-purpose | P0 |
| B2 | Processes + terminate | sonnet | general-purpose | P0 |
| B3 | Ports/servers | sonnet | general-purpose | P0 |
| B4 | Repos scanner | sonnet | general-purpose | P0 |
| B5 | Weather | haiku | general-purpose | P1 |
| B6 | Power/battery | haiku | general-purpose | P1 |
| B7 | Settings/layout/modes/notes stores | haiku | general-purpose | P0 |
| C1 | Hook + statusline shims | sonnet | general-purpose | P0 |
| C2 | Ingest handlers, SessionRegistry, ApprovalBroker | sonnet | general-purpose | P0 |
| C3 | Statusline store + UsageStore | sonnet | general-purpose | P0 |
| C4 | Installer (settings.json merge/uninstall) | sonnet | general-purpose | P0 |
| C5 | TerminalBridge (Terminal.app, iTerm2, tmux) | sonnet | general-purpose | P1 |
| C6 | Reaper + discovery | sonnet | general-purpose | P0 |
| C7 | Managed sessions via `claude --bg` | sonnet | general-purpose | P1 |
| N1 | Calendar + Reminders | sonnet | general-purpose | P0 |
| N2 | Audio, display, power actions | sonnet | general-purpose | P0 |
| N3 | Windows (AX) + app launcher/icons | sonnet | general-purpose | P1 |
| N4 | Capture, OCR, clipboard, camera indicator | sonnet | general-purpose | P1 |
| N5 | Media (adapter + AppleScript fallback) | sonnet | general-purpose | P1 |
| N6 | Focus (Shortcuts), dictation | sonnet | general-purpose | P1/P2 |
| I1 | Permissions slice + onboarding + composition fill | sonnet | general-purpose | P0 |
| I2 | Dev + system widgets end-to-end | sonnet | general-purpose | P0 |
| I3 | Claude end-to-end (live-fire harness) | sonnet | general-purpose | P0 |
| I4 | Day/Mac/Modes/Canvas end-to-end | sonnet | general-purpose | P1 |
| I5 | App chrome: window, display targeting, menubar, hotkey, notifications, autostart | sonnet | general-purpose | P0 |
| L1 | LAN listener, pairing, device store, scopes, redaction, `LANService` | sonnet | general-purpose | P1 |
| L2 | iPad access UI: Settings card (mode switch, pairing code + QR, devices, TLS warning), `/pair` page | sonnet | general-purpose | P1 |
| L3 | iPad client: PWA manifest/icons, safe areas, reconnect, Wake Lock, overscroll suppression | sonnet | general-purpose | P1 |
| I6 | LAN end-to-end security + mode-switching tests, Chrome iPad-emulation run, human iPad checklist | sonnet | general-purpose | P1 |
| Q1 | Visual parity QA vs wireframe | — | gem-browser-tester | P0 |
| Q2 | Security + code review | — | feature-dev:code-reviewer (+ gem-reviewer) | P0 |
| Q3 | Performance budget | sonnet | general-purpose | P0 |
| Q4 | Package, sign, install/uninstall, user-run hook install | haiku→orchestrator gate | general-purpose | P0 |
| Q5 | README + runbooks | haiku | gem-documentation-writer | P1 |

---

## 5. File ownership (disjoint within a wave)

A task edits **only** the paths in its `Owns`. Anything else → contract-change protocol. Summary by area:

| Area | Paths | Tasks |
|---|---|---|
| Skeleton/build | `Package.swift`, `scripts/build-app.sh`, `scripts/make-dev-cert.sh`, `scripts/dev.sh`, `Resources/**` | T0.1 |
| Contract | `contracts/**`, `Sources/LedgeProto/**`, `ui/src/contract/**` | T0.2 (then protocol §6) |
| Hub/server | `Sources/LedgeCore/**`, `Sources/LedgeServer/**` (except `Routes.swift` frozen), `Sources/LedgeApp/**` | T0.3 → I1/I5 |
| Mock | `scripts/mock-server.mjs`, `ui/src/mock/**` | T0.4 |
| UI | `ui/src/styles/**`, `ui/src/app/**`, `ui/src/store/**` | U1 |
| | `ui/src/lib/grid/**`, `ui/src/widgets/<name>/**` (per widget) | U2, U8 |
| | `ui/src/screens/{claude,dev,day,mac,canvas}/**`, `ui/src/components/{media,approval}/**` | U3–U7, U9 |
| LAN / iPad | `Sources/LedgeServer/LAN/**`, `Tests/LedgeServerTests/LAN*` | L1 |
| | `ui/src/screens/settings/ipad/**`, `ui/src/screens/pair/**` | L2 |
| | `ui/public/**`, `ui/src/lib/pwa/**` | L3 |
| System | `Sources/LedgeSystem/<Collector>*.swift`, `Tests/LedgeSystemTests/<Collector>*` | B1–B6 |
| Settings | `Sources/LedgeCore/Stores/**` | B7 |
| Claude | `Sources/LedgeShimCore/**`, `Sources/ledge-hook/**`, `Sources/ledge-statusline/**`, `Tests/LedgeShimCoreTests/**` | C1 |
| | `Sources/LedgeClaude/<Component>*` (+ `ClaudeShared.swift` → C2) | C2–C7 |
| Native | `Sources/LedgeMac/<Domain>*.swift`, `Tests/LedgeMacTests/<Domain>*` | N1–N6 |

---

## 6. Execution protocol

1. **Orchestrator** creates the repo (T0.1 does `git init` + initial commit), then per task: `Agent(subagent_type, model, isolation:"worktree", prompt=<KICKOFF block>)`. Worktree branch name: `task/<id>`.
2. Agent reads index + its task block, follows superpowers TDD, commits on its branch, and replies with: `DONE <id>` + changed files + the exact test command output tail. It must not edit frozen files or files outside **Owns**.
3. **Merge gate (orchestrator):** merge in dependency order → `swift build && swift test && (cd ui && npm test && npm run build) && npm run contract:check`. One `feature-dev:code-reviewer` pass per merged wave (Sonnet), findings triaged by the orchestrator.
4. **Contract-change protocol:** an agent needing a contract change stops, writes `docs/spikes/CHANGE-<id>.md` (what, why, proposed schema diff, fixtures) and reports `BLOCKED <id>`. Orchestrator edits contract + fixtures + both type sets in one commit and re-dispatches. No agent edits `contracts/**` after T0.2.
5. **Human gates (explicit):** S1, S3 runbooks (≈10 min each), S4 TCC grants, P1 iPad check, Q4 real hook install. Agents prepare everything and say exactly what to click/run.
6. **Live-fire rule:** product code that talks to real Claude/Terminal/TCC is exercised only in I3/I4/Q-tasks inside a sandbox dir (`spikes/sandbox/`) with project-scoped settings; unit tests use fakes behind protocols (`TerminalDriving`, `CalendarProviding`, `AudioControlling`, …) defined in each task's **Interfaces**.

## 7. Decisions for the user (defaults chosen so work isn't blocked)

| # | Question | Default used |
|---|---|---|
| D1 | Where does the UI live? | **Resolved: both, switchable** (`window` / `network` / `both`, §1.5); default `window` |
| D2 | Approval timeout behaviour | Fall back to the terminal prompt after 50 s (wireframe says auto-deny 60 s; configurable) |
| D3 | Camera tile | Read-only "camera in use" indicator |
| D4 | iPad battery | Cut; Battery widget shows Mac power state |
| D5 | Commute widget | Cut |
| D6 | Signing identity | Self-signed stable local code-signing cert (none exists: `security find-identity -v -p codesigning` → 0). Alternative: sign in to Xcode for a free Apple Development cert |
| D8 | LAN transport | Plain HTTP + pairing on private networks, with an optional HTTPS config (Tailscale cert / mkcert) and a standing warning while TLS is off |
| D7 | Prompt injection fallback if S2 fails | `brew install tmux` + `ledge claude` launcher (`tmux send-keys`) |

## 8. Definition of done (v1)
All P0 rows of §1.4 working against live data on this Mac; every slice has loading/denied/unavailable states; Review Focus tests green; `scripts/build-app.sh` produces a signed `Ledge.app` whose TCC grants survive a rebuild; hooks install, run, and **uninstall cleanly** on a copy of the real settings (the pre-install backup is byte-identical to the original; uninstall removes only Ledge's entries, leaving the file semantically identical to the original); budgets in Global Constraints measured in Q3; the same UI works in the Mac window (incl. Sidecar fullscreen) and in iPad Safari/PWA over the LAN after pairing, mode switching is live, and the Review Focus #6 tests pass.
