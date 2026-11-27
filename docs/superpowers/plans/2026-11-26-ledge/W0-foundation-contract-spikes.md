# W0 — Foundation, Contract, Spikes

Index: `../2026-11-26-ledge-mac-app.md` (read first). Constraints and contract in the index apply to every task here.

Order: **T0.1 → T0.2 → T0.3 → T0.4** is serial. **S1–S5 and P1–P3 run in parallel with T0.2–T0.4** (they only need T0.1's directories and the dev-cert script). Spike findings feed the contract through the orchestrator (index §6.4), never directly.

---

## T0.1 — Skeleton, toolchain, signing, app-bundle script
**Wave** 0 · **Depends** none · **Model** sonnet · **Owns** everything created below (it is the only task that creates top-level structure)

**Files — Create:** `.gitignore`, `Package.swift`, `Sources/<each module>/Stub.swift`, `Tests/<each module>Tests/StubTests.swift`, `package.json` (root, scripts only), `ui/` (Vite scaffold), `scripts/build-app.sh`, `scripts/make-dev-cert.sh`, `scripts/dev.sh`, `Resources/Info.plist`, `Resources/Ledge.entitlements`, `spikes/.gitkeep`, `docs/spikes/.gitkeep`.

**Interfaces — Produces:** SwiftPM targets exactly: library `LedgeProto` (no deps); `LedgeCore` → `LedgeProto`; `LedgeSystem`, `LedgeClaude`, `LedgeMac` → `LedgeCore`,`LedgeProto`; `LedgeShimCore` → `LedgeProto` only; `LedgeServer` → `LedgeCore`,`LedgeProto`, `Hummingbird`; executables `LedgeApp` → all libs except `LedgeShimCore`; `ledge-hook` and `ledge-statusline` → `LedgeShimCore` (+ `LedgeProto`) only, each a thin `main.swift`. One test target per library module including `LedgeShimCoreTests` (Swift Testing). Root npm scripts: `test` (= `npm --prefix ui test`), `contract:check` (placeholder exits 0 until T0.2), `dev:mock` (placeholder until T0.4).

- [ ] **Step 1: `git init`, add `.gitignore` (`.build/ node_modules/ ui/dist/ build/ *.app spikes/**/out/ .DS_Store`), initial commit containing the existing wireframe, `docs/**`.**
- [ ] **Step 2: Install toolchain deps:** `node -v` ≥ 22 present; no Rust needed. Verify `xcodebuild -version` ≥ 27.2, `swift --version` 6.4.x.
- [ ] **Step 3: Write failing check** `swift build` fails (no Package.swift). Create `Package.swift` (platforms `.macOS(.v15)`, `swiftLanguageModes: [.v5]`, Hummingbird `from: "2.0.0"` (products `Hummingbird` and `HummingbirdTLS`) — pin to what resolves into `Package.resolved`, commit it) and a `Stub.swift` per module (`public enum LedgeSystemModule { public static let name = "LedgeSystem" }`) plus one Swift Testing test per module asserting the name. **Run** `swift build && swift test` → PASS.
- [ ] **Step 4: UI scaffold:** `npm create vite@latest ui -- --template react-ts`; add `zustand`, `vitest`, `jsdom`, `@testing-library/react`, `@testing-library/user-event`, `ajv`, `ajv-formats`, `json-schema-to-typescript`; `tsconfig` `strict:true`; one trivial vitest test. **Run** `npm --prefix ui test` → PASS; `npm --prefix ui run build` → `ui/dist`.
- [ ] **Step 5: `scripts/make-dev-cert.sh` (idempotent):** creates a self-signed code-signing identity named `Ledge Dev Local` in the login keychain (openssl x509 with `extendedKeyUsage=codeSigning`, `security import … -T /usr/bin/codesign`, trust for code signing), then prints `security find-identity -v -p codesigning`. If the identity already exists it exits 0 doing nothing. **Human gate:** keychain prompts; script prints exactly what to click. Documented alternative: Xcode → Settings → Accounts → Apple Development cert (index D6).
- [ ] **Step 6: `scripts/build-app.sh`:** `swift build -c release --arch arm64`; assemble `build/Ledge.app/Contents/{MacOS/Ledge, Helpers/ledge-hook, Helpers/ledge-statusline, Resources/ui/, Info.plist}`; `Info.plist`: `CFBundleIdentifier dev.ledge.app`, `LSMinimumSystemVersion 15.0`, `NSPrincipalClass NSApplication`, usage strings for Calendars (`NSCalendarsFullAccessUsageDescription`), Reminders (`NSRemindersFullAccessUsageDescription`), Apple Events (`NSAppleEventsUsageDescription`), Microphone, Speech, Location-when-in-use; `Ledge.entitlements` (hardened runtime, non-sandboxed): `com.apple.security.automation.apple-events`, `com.apple.security.device.audio-input`, `com.apple.security.personal-information.calendars`, `com.apple.security.personal-information.location` (**exact set to be confirmed by S4**). Signs with `LEDGE_SIGN_ID` (default `Ledge Dev Local`; if missing, ad-hoc `-` with a loud warning that TCC grants will not persist). If `vendor/` exists, copies `vendor/mediaremote-adapter` into `Contents/Resources/mediaremote-adapter` and signs nested frameworks/dylibs inside-out before signing the app (no-op otherwise). Runs `codesign --verify --deep --strict`.
- [ ] **Step 7: Verify:** `scripts/build-app.sh && open build/Ledge.app` launches (LedgeApp stub may just call `NSApplication.shared.run()` with an empty window); `codesign -dv build/Ledge.app 2>&1 | grep Identifier=dev.ledge.app`.
- [ ] **Step 8: Commit** `chore: scaffold ledge swift + ui + app bundle script`.

**Acceptance:** all five commands pass: `swift build`, `swift test`, `npm --prefix ui test`, `scripts/build-app.sh`, `codesign --verify --deep --strict build/Ledge.app`.

---

## T0.2 — Contract schemas, fixtures, generated types

> **AMENDED — new slices `timer`, `lan` and the `lan.*`/`timer.*` actions from index §3.2/§3.3 are part of the 25-slice contract: add schemas, fixtures (`lan/ok`, `lan/lan-client-view`, `timer/{idle,running,paused,done}`), `settings` schema keys `ui.mode` and `lan.*`, and `appinfo.client`.**
**Wave** 0 · **Depends** T0.1 · **Model** orchestrator (draft with sonnet, orchestrator reviews every schema) · **Owns** `contracts/**`, `Sources/LedgeProto/**`, `Tests/LedgeProtoTests/**`, `ui/src/contract/**`, `scripts/contract-check.mjs`

**Files — Create:** `contracts/schema/{slice.json, settings.json, installplan.json, actions.json, ingest.json, slices/<name>.json ×25}`, `contracts/fixtures/{slices/<name>/{ok,loading,denied|unavailable}.json, actions/<name>.{request,response}.json, hooks/<Event>.json, hooks/PermissionRequest.reply.{allow,deny,none}.json, statusline/{full,no-rate-limits,null-context,spend-limit}.json}`, `contracts/README.md`, `Sources/LedgeProto/{Slice.swift,Slices.swift,Actions.swift,Ingest.swift,Settings.swift,CanonicalJSON.swift}`, `ui/src/contract/{types.ts (generated),fixtures.ts}`, `scripts/contract-check.mjs`.

**Interfaces — Produces:** Swift: `struct SliceEnvelope<T: Codable & Sendable>: Codable { rev, status: SliceStatus, message, updatedAt, data: T? }`, one `Codable & Sendable` struct per slice shape in index §3.2 (names `SystemSlice`, `ProcsSlice`, `ServersSlice`, `ReposSlice`, `ClaudeSlice`, `UsageSlice`, `CalendarSlice`, `RemindersSlice`, `WeatherSlice`, `PowerSlice`, `MediaSlice`, `AudioSlice`, `DisplaySlice`, `FocusSlice`, `WindowsSlice`, `ClipboardSlice`, `CameraSlice`, `PermissionsSlice`, `LayoutSlice`, `SettingsSlice`, `ModesSlice`, `AppInfoSlice`, `NoteSlice`, `TimerSlice`, `LanSlice`), `struct Session`, `struct Approval`, action DTOs `<Action>Params`/`<Action>Result`, `struct HookIngest { v, event, payload: JSONValue, claudePid, tty, termProgram, ts }`, `struct HookReply { decision, message }`, `struct StatuslineIngest`, `enum JSONValue` (raw payload passthrough), `func canonicalJSON(_ data: Data) throws -> String` (sorted keys). TS: types generated from schemas.

- [ ] **Step 1: Failing tests first.** `Tests/LedgeProtoTests/FixtureRoundTripTests.swift::testEveryFixtureDecodesAndReencodes` (walks `contracts/fixtures/slices/**`, decodes by directory name into the matching `SliceEnvelope<…>`, re-encodes, asserts `canonicalJSON(out) == canonicalJSON(in)`); `testStatuslineFixturesDecodeWithMissingRateLimits` (`no-rate-limits.json` → `rateLimits == nil`, `null-context.json` → `contextWindow.usedPercentage == nil`); `testHookPayloadIsOpaque` (unknown extra keys in `payload` survive round-trip). `scripts/contract-check.mjs` validates every fixture against its schema with ajv (2020-12) and fails on any fixture with no schema. **Run** → FAIL.
- [ ] **Step 2: Write schemas** (source of truth) exactly per index §3. `payload` in `ingest.json` is `{ "type":"object" }` with `required: ["session_id","hook_event_name"]` for hooks, `["session_id"]` for statusline, `additionalProperties: true` everywhere in payloads (Claude adds fields over time). Slice `data` objects use `additionalProperties: false`.
- [ ] **Step 3: Write fixtures.** Hook/statusline fixtures start from the documented examples (index §1.3) and are **replaced with scrubbed real captures from S1/S3** when those land (orchestrator re-runs this task's checks). Every slice gets an `ok` fixture plus at least one non-ok (`loading`, `denied`, or `unavailable`) fixture; `usage` also gets `none` (no windows) and `expired-window` fixtures.
- [ ] **Step 4: Implement Swift types** per Interfaces; unknown enum raw values must **fail soft** for forward-compat on `terminal` and `notification_type` (decode to `.unknown`). Implement `canonicalJSON`.
- [ ] **Step 5: Generate TS:** `npm run contract:types` (json-schema-to-typescript → `ui/src/contract/types.ts`); `ui/src/contract/fixtures.ts` imports every fixture; a vitest asserts each fixture satisfies its generated type (compile-time) and passes ajv at runtime.
- [ ] **Step 6: Run** `swift test --filter LedgeProtoTests && npm run contract:check && npm --prefix ui test` → PASS.
- [ ] **Step 7: Commit** `feat(contract): schemas, fixtures, swift+ts types`. Tag `contract-v1`.

**Acceptance:** all three green; `contracts/README.md` states the change protocol (index §6.4) and how to regenerate TS.

---

## T0.3 — Hub, ConfigStore, server (UI + ingest), composition root, service stubs

> **AMENDED (S5 finding) — ingest server hardening from S5: reject a socket path of 104 bytes or more with a clear error (a 131-byte path made the server exit 0 with a misleading log); `chmod 0600` the socket after bind (it is created 0755); hold a single-instance lock (`flock` on `run/ledge.lock`; a second instance exits non-zero instead of stealing the path); set `maximumGracefulShutdownDuration` (2 s) as a backstop against held handlers. Tests: `IngestServerTests.testRejectsOverlongSocketPath`, `testSocketIs0600AfterBind`, `testSecondInstanceExitsNonZero`, `testShutdownBoundedWithHeldHandler`.**

> **AMENDED — the listener scaffolding also defines (all frozen after this task): `Principal`, `AuthDecision`, `RequestInfo` (method, path, headers, peer, `onStreamClose`), `AnySliceEnvelope` (returned by `Hub.snapshot()`), `AuthPolicy` exactly as in index §3.8 (principal-aware `filter`/`allows`), and `ListenerRegistry.closeStreams(where:)`; `LoopbackAuth` returns `.allow(.loopback)`. Tests: `AuthPolicyTests.testRateLimitedDecisionYields429WithRetryAfter`, `ListenerRegistryTests.testCloseStreamsWherePrincipalMatches`.**
**Wave** 0 · **Depends** T0.2 · **Model** sonnet · **Owns** `Sources/LedgeCore/**` (except `Stores/**`), `Sources/LedgeServer/**`, `Sources/LedgeApp/**`, stub service files listed below, `Tests/LedgeCoreTests/**`, `Tests/LedgeServerTests/**`

**Files — Create:**
- `Sources/LedgeCore/{Hub.swift, SliceStore.swift, ActionRouter.swift, ConfigStore.swift, Paths.swift (appSupport, run, ingestSocket, tokenFile, binDir, captures, canvas), Logger.swift, Clock.swift (LedgeClock, SystemClock, ManualClock), CommandRunning.swift (protocol, ProcessCommandRunner, FakeCommandRunner), LedgeError.swift, DisplayChooser.swift (ScreenInfo + pure pick)}` — shared helpers per index §3.4; add a test per helper (`DisplayChooserTests.testNamedTargetWins`, `testMissingTargetFallsBackToLargestNonLedge`; `ProcessCommandRunnerTests.testTimeoutKillsChild`; `ManualClockTests.testSleepResumesOnAdvance`); `Hub.settings()/settingsChanges()/updateSettings` with `HubTests.testSettingsChangesStreamEmitsOnUpdate`
- `Sources/LedgeServer/{UIServer.swift, IngestServer.swift, Auth.swift, SSE.swift, StaticFiles.swift, Routes.swift(frozen after), IngestHandling.swift, AuthPolicy.swift (frozen after), ListenerRegistry.swift (frozen after), LoopbackAuth.swift}` and stub `Sources/LedgeServer/LAN/LANService.swift` (a `LedgeService` that does nothing until L1). **Listener scaffolding per index §3.8:** `ListenerSpec{id,bind,auth,extraRoutes,tls?}`, `actor ListenerRegistry{add,remove}`, `protocol AuthPolicy{authorize,filter,allows}`; `LoopbackAuth` implements the Global-Constraints loopback rules and injects `appinfo.client = {kind:"window"}` in `filter`; the same route table is mounted on every listener. Extra tests: `ListenerRegistryTests.testAddSecondListenerServesSameRoutes`, `testRemoveListenerRefusesNewConnectionsAndClosesSSE`, `testAuthPolicyFilterAppliedToSnapshotAndSSE` (a fake policy that redacts a slice is honoured on both `/api/snapshot` and `/api/events`), `testAuthPolicyAllowsDeniesActionBeforeRouting` (denied action → 403 `denied`, service never called), `LoopbackAuthTests.testFilterSetsClientKindWindow`.
- `Sources/LedgeApp/{main.swift, AppDelegate.swift, Composition.swift, WebWindow.swift}` (window = plain `WKWebView` loading the UI; chrome is I5)
- **Stub services (one file each, body = no-op `start`, `handle` returns nil), final names fixed here:**
  `LedgeSystem/{SystemStatsService, ProcessService, ServerService, RepoService, WeatherService, PowerService}.swift`; `LedgeCore/Stores/SettingsService.swift` (settings+layout+modes+notes, owned by B7); `LedgeClaude/{ClaudeService, UsageService, InstallerService, TerminalService, ReaperService, ManagedSessionService}.swift`; `LedgeMac/{CalendarService, AudioService, DisplayService, PowerActionsService, WindowsService, AppLauncherService, CaptureService, ClipboardService, CameraService, MediaService, FocusService, DictationService}.swift`; `LedgeApp/{PermissionsService, AppInfoService, ModesService, CanvasService}.swift` (the last two are owned by I4). `Hub.registerAsset` + route `GET /api/assets/<kind>/<id>` are part of this task (tests: unknown kind → 404; `id` containing `/`, `..` or `%2f` → 404; provider bytes and content-type are returned; auth required).

**Interfaces — Consumes:** index §3.4 (`LedgeService`, `Hub`), §3.5 (ingest), §3.1 (SSE/snapshot), `LedgeProto` types. **Produces:** exactly the §3.4 signatures plus `public protocol IngestHandling: Sendable { func hook(_ ingest: HookIngest) async -> HookReply; func statusline(_ ingest: StatuslineIngest) async }` (C2 implements it; stub returns `.none`); `Paths { appSupport, run, ingestSocket, tokenFile, binDir=~/.ledge/bin }`; `ConfigStore.read<T>(_:default:) / write(_:)` (atomic temp+rename, corrupt file → backup `*.corrupt-<ts>` then default); env overrides `LEDGE_HOME` (replaces `~/Library/Application Support/Ledge` and `~/.ledge`) so every test uses a temp dir, `LEDGE_UI_DIR`, `LEDGE_PORT`.

- [ ] **Step 1: Write failing tests**
  - Additions to this task (from review): `Hub.connectedClients` incremented on SSE connect and decremented on disconnect (`HubTests.testConnectedClientsTracksSSEConnections`); request bodies up to 16 MB accepted, 17 MB → `413` (`UIServerTests.testBodyLimit16MB`); `POST /api/session` per index §3.7 (bearer accepted only here, sets `ledge_token` cookie, `204`); the SSE route emits `: ping` comments.
  - `HubTests.testPublishIncrementsRevAndSnapshotContainsSlice`, `testSubscribeReceivesUpdateInOrder`, `testPerformReturnsFirstNonNilServiceResult`, `testPerformUnknownActionThrowsNotFound`.
  - `ConfigStoreTests.testAtomicWriteSurvivesCrashSimulation` (write temp then kill before rename → old content intact), `testCorruptFileIsBackedUpAndDefaultReturned`.
  - `AuthTests`: no token → 401; wrong `Host` → 403; foreign `Origin` → 403; `POST` without `X-Ledge: 1` → 403; cookie token accepted; token compare is constant-time.
  - `UIServerTests`: `GET /api/snapshot` returns published slices; `GET /api/events` emits `event: slice` after a publish and `: ping` within 16 s (inject a fake clock); `GET /` serves `index.html` from `LEDGE_UI_DIR`; path traversal (`/..%2f`) → 404; `POST /api/actions/nope` → `{ok:false,error:{code:"notFound"}}`.
  - `IngestServerTests`: temp UDS path; socket mode `0600`, dir `0700`; `POST /ingest/hook` for a non-decision event → 204 and handler called once; for `PermissionRequest` response is held until the handler returns; closing the client connection mid-hold cancels the handler's task (`Task.isCancelled == true` in the test double) — **if Hummingbird cannot do this, S5 decides the fallback and this test targets the fallback**; peer-uid mismatch (inject fake uid getter) → connection refused.
- [ ] **Step 2: Run** `swift test --filter 'LedgeCoreTests|LedgeServerTests'` → FAIL.
- [ ] **Step 3: Implement** `Hub` (actor; rev per slice; AsyncStream fan-out with bounded buffer, drop-oldest per slice), `ActionRouter` (iterate services, first non-nil wins; map thrown `LedgeError(code:)` to error JSON), two Hummingbird `Application`s run in one `ServiceGroup` (UI on `127.0.0.1:LEDGE_PORT` default `47821`; ingest on UDS), token generated once (32 random bytes hex) into `tokenFile` mode `0600`.
- [ ] **Step 4: Implement `Composition.swift`:** the **complete** `[LedgeService]` list including every stub above; `main.swift` builds Hub → starts services → starts servers → opens `WebWindow` at `http://127.0.0.1:<port>/#token=<token>` (UI exchanges the fragment for the cookie on first load via `POST /api/session`, then strips the fragment).
- [ ] **Step 5: Run** the tests → PASS; `scripts/build-app.sh && open build/Ledge.app` shows the UI scaffold.
- [ ] **Step 6: Commit** `feat(core): hub, config store, ui+ingest servers, composition root`.

**Acceptance:** tests green; `curl -s --unix-socket $LEDGE_HOME/run/ingest.sock -X POST http://x/ingest/hook -d '<fixture>' -o /dev/null -w '%{http_code}'` → `204`; `curl http://127.0.0.1:47821/api/snapshot` → 401 without token.

**Review Focus pins:** Auth tests above (foreign origin/host = DNS-rebinding/CSRF defence).

---

## T0.4 — Mock backend + TS type generation hookup
**Wave** 0 · **Depends** T0.2 · **Model** haiku · **Owns** `scripts/mock-server.mjs`, `ui/src/mock/**`, root `package.json` script `dev:mock`

**Files — Create:** `scripts/mock-server.mjs`, `ui/src/mock/scenarios/{default,needsYou,denied,empty}.json`, `ui/src/mock/README.md`.

**Interfaces — Produces:** `npm run dev:mock -- --scenario=default --port=47822` serves exactly the §3 HTTP surface (no auth): `GET /api/snapshot`, `GET /api/events` (SSE), `POST /api/actions/<name>` (mutates in-memory state: `claude.decide` flips the approval to `allowed|denied` and the session to `working`; `reminders.toggle`, `audio.setVolume`, `layout.set` persist in memory; every other action returns `{ok:true}` and appends to `GET /__log` for assertions), static files from `ui/dist` or proxying to the Vite dev server. Also serves the new `timer` slice (start/pause/reset actions drive it) and `lan` slice; scenario `lanView` returns the redacted LAN-client views (`lan:{enabled:true}`, `appinfo.client={kind:"lan",scope:"view"}`) so UI tests can exercise view-only mode. `--tick` random-walks `system.cpu.pct`, `net`, cycles a Claude session `working→needsYou→done` every 20 s. Scenarios load from fixtures in `contracts/fixtures` plus overrides.

- [ ] **Step 1: Failing test** `ui/src/mock/mock-server.test.ts`: spawn the server, `GET /api/snapshot` has all 25 slice keys and each validates against its schema (ajv); `POST /api/actions/claude.decide` with the fixture approval id → snapshot shows approval `allowed`; second identical POST → `{ok:false,error:{code:"invalidState"}}`; SSE receives a `slice` event after the POST. **Run** → FAIL.
- [ ] **Step 2: Implement** with Node built-ins only (`http`, `fs`). **Run** → PASS.
- [ ] **Step 3: Commit** `feat(mock): scenario-driven mock backend`.

**Acceptance:** `npm run dev:mock` + `curl localhost:47822/api/snapshot | jq '.slices | keys | length'` → `25`.

---

# Spikes (each ≤ 90 min; output is a decision, not product code)

Every spike writes `docs/spikes/<id>-<name>.md` with: **Question → Procedure → Raw evidence (paths) → Answer table → Decision**. Scrubbed fixtures go to `docs/spikes/<id>-fixtures/` for the orchestrator to promote into `contracts/fixtures/` (replace home dir with `/Users/me`, prompts with `<prompt>`). **No spike edits the real `~/.claude`.** Throwaway project dir: `spikes/sandbox/` with its own `.claude/settings.json` (project-scoped, so only `claude` started in that dir sees it). Spikes live in `spikes/<id>/` and are never imported by product code.

## S1 — PermissionRequest behaviour
**Model** sonnet (agent prepares + analyses; **human runs runbook ≈ 10 min**) · **Owns** `spikes/s1/**`, `spikes/sandbox/.claude/settings.json` (shared with S2/S3; S1 creates it, S2/S3 append through their own `settings.<id>.json` copies they swap in) , `docs/spikes/S1-*`

**Procedure:** write `spikes/s1/probe.sh` (reads `spikes/s1/mode`: `none|allow|deny|sleep:<N>`; logs stdin JSON to `spikes/s1/out/<ns>-<event>.json`, logs `ps -o pid,ppid,tty,command` of its ancestor chain, traps `TERM HUP INT PIPE` writing `out/<ns>-KILLED-<sig>`, then sleeps/prints per mode); sandbox settings hook `PermissionRequest` (sync, `timeout:120`) and `SessionStart, UserPromptSubmit, PreToolUse, Notification, Stop, SessionEnd` (`async:true`) → probe; write `RUNBOOK.md` whose **step 0 is a loud self-check**: start `claude` in `spikes/sandbox`, send `hi`, and confirm a `*-SessionStart.json` file appeared in `spikes/s1/out/` — if not, STOP (the project-scoped settings were not loaded, e.g. because Claude resolved a different project root inside the ledge git repo; fall back to a sandbox outside the repo at `~/ledge-sandbox` with its own `git init` and update every spike/I3 path) — then continue with (copy-paste steps: `cd spikes/sandbox && claude`, prompt `Use Bash to run: date > /tmp/ledge-s1.txt`, then per mode observations to record); write `analyze.py` that prints a table from `out/`.

**Questions to answer (each with evidence file):**
1. Does the terminal permission dialog appear **while** the hook is pending (mode `sleep:20`)?
2. Mode `none` (exit 0, empty stdout): does the normal dialog appear? Is anything printed in the transcript?
3. Mode `allow`: tool runs without dialog? Mode `deny` (JSON with `message`): does Claude receive the message? Does `interrupt:true` stop the turn?
4. While hook is pending, user answers in the terminal (if dialog visible): is the probe killed (`KILLED-*` marker, which signal) or left running?
5. Does a hook `timeout` shorter than the sleep produce a dialog afterwards?
6. Ancestor chain: is `claude` found by walking `ppid`; what are `tty` and `TERM_PROGRAM`?
7. Event order with async hooks: record `ts` of `UserPromptSubmit`, `PreToolUse`, `PermissionRequest`, `Notification(permission_prompt)`, `Stop` — any inversions?
8. Exact `Notification` payloads (`notification_type`) at the 6 s mark.

**Decision rules (write the chosen one into the doc and into a CHANGE note if the contract moves):**
- Dialog shows during hook AND hook killed on terminal answer → keep long-poll design; `resolvedElsewhere` = connection closed.
- Dialog does **not** show during hook AND `none`/timeout falls through → keep design; default `approvalTimeoutSec` 50.
- `none` does **not** fall through cleanly → find the exact fall-through (try exit 1, which is "non-blocking error"); update index §3.5 shim rules.
- No fall-through possible → D2 becomes timeout-**deny** with a prominent first-run warning; lower default timeout to 25 s.

## S2 — Terminal injection (Terminal.app)
**Model** sonnet (one macOS Automation consent click) · **Depends** S1's probe (reuses `UserPromptSubmit`/`Stop` logging as the oracle) · **Owns** `spikes/s2/**`, `docs/spikes/S2-*`

**Procedure:** `spikes/s2/run.sh`: osascript opens a Terminal.app tab running `cd spikes/sandbox && claude`, reads the tab's `tty`, maps tty→claude pid with `ps -t`, then for each case injects with `tell application "Terminal" to do script "<text>" in <tab>` and checks the oracle in `spikes/s1/out/`:
(a) `Reply with the word PONG` → `UserPromptSubmit` log contains it exactly; (b) text with `"`, `\`, `'`, `$HOME`, backticks, emoji, `ü` → arrives byte-identical (record escaping rule); (c) 2000-char line; (d) text containing `\n` (expect early submit → rule: reject multi-line); (e) Escape (`do script (ASCII character 27)`) during a long turn (`run: sleep 40` via Bash with S1 mode `allow`) → turn interrupted? oracle = `Stop`/no `PostToolUse`; fallback `System Events key code 53` after raising the tab (needs Accessibility); (f) inject while a permission dialog is open (S1 mode `none`) → what happens to the dialog; (g) frontmost app before/after injection (focus must not be stolen for `do script`); (h) iTerm2 not installed — document as untested; tmux not installed — document only.
**Decision rule:** (a)(b)(c)(g) pass → `TerminalBridge` = `do script`. (e) fails → Interrupt = raise tab + `key code 53` behind a setting that requires Accessibility, else button hidden. (a) or (b) fails → D7: `brew install tmux` and `ledge claude` launcher (`tmux new -s ledge-<n> claude`) with `send-keys -l`. (f) bad → injection disabled unless status is `idle`/`done` (already the rule).

## S3 — Statusline wrapper and `rate_limits`
**Model** sonnet (human runbook ≈ 10 min) · **Owns** `spikes/s3/**`, `docs/spikes/S3-*`

**Procedure:** sandbox statusLine → `spikes/s3/capture.sh` (writes stdin atomically to `out/statusline-<ns>.json`, echoes `S3`); `refreshInterval: 5`. Runbook: start `claude` in sandbox, send two short prompts, idle 60 s. `passthrough_test.sh`: a wrapper that tees stdin to `out/` then runs an "original" command from a file and forwards stdout; compare bytes with running the original directly for 3 fixtures (ASCII, ANSI colours, multi-byte); measure added latency over 100 runs; kill the wrapper mid-write and confirm no partial file is left.
**Answer:** (1) is `rate_limits` present on this account; which windows; (2) `resets_at` type (int epoch s?); (3) `context_window.used_percentage` null early?; (4) is `refreshInterval` honoured when idle; (5) are `COLUMNS`/`LINES` set for the command; (6) wrapper byte-identical + p95 added latency (< 40 ms budget); (7) what the user's **existing** statusLine command is (read-only `jq .statusLine ~/.claude/settings.json`) so C1/C4 tests include a faithful fixture of it.
**Decision rule:** `rate_limits` absent → usage ring renders "—" with the hint "Not reported by Claude Code on this plan/version" (C3 acceptance and U3 state change accordingly; tell orchestrator via CHANGE note). Present → proceed as indexed.

## S4 — Signing and TCC persistence (decides D6 and the entitlement set)
**Model** sonnet (**human grants** ≈ 5 clicks) · **Depends** T0.1 cert script · **Owns** `spikes/s4/**`, `docs/spikes/S4-*`

**Procedure:** `spikes/s4/LedgeSpike` = minimal signed `.app` that requests and prints JSON status for: Calendar full access, Reminders, Accessibility (`AXIsProcessTrustedWithOptions`), Screen Recording (`CGPreflightScreenCaptureAccess`), Automation of Terminal (`NSAppleScript "tell application \"Terminal\" to count windows"`), Microphone. Bundle includes `Contents/Helpers/probe-child` (a CLI that calls `EKEventStore.authorizationStatus` and the Apple-Events test) to learn whether child processes inherit the parent app's grants. Build+sign with `Ledge Dev Local` → run → human grants each → change one source line, rebuild, **re-sign** → run → **statuses must persist**. Repeat once ad-hoc signed for contrast. Record the minimal entitlements and Info.plist keys that make each prompt appear under hardened runtime.
**Decision rule:** self-signed persists → D6 confirmed. Doesn't persist → switch to Apple Development cert and update T0.1 docs. Child inherits grants → shims/CLIs may call frameworks; otherwise they must not (they don't need to).

## S5 — Unix-socket ingest, disconnect detection, shim latency
**Model** sonnet · **Owns** `spikes/s5/**`, `docs/spikes/S5-*`

**Procedure:** tiny Hummingbird exe serving `POST /ingest/hook` on a UDS, plus a raw-POSIX Swift shim (`socket(AF_UNIX)`, hand-written HTTP/1.1 request, `SO_RCVTIMEO`). Measure over 200 runs: shim round-trip p50/p95 with server up; shim with socket file missing, with a stale socket file (no listener), with a listener that accepts but never replies (bounded by the shim's own timeout); server-side detection of a client that dies mid-hold (`kill -9` the shim): does the handler task get cancelled, or must the server write heartbeat bytes to notice? Also: two `Application`s (UDS + TCP) in one `ServiceGroup`; Swift process startup time for a trivial CLI (`hyperfine`-style loop with `time`).
**Decision rule:** disconnect detected → T0.3 test stands. Not detected → ingest server implemented on `Network.framework`/GCD `DispatchSource` instead of Hummingbird for the UDS side (T0.3 Interfaces `IngestHandling` unchanged), or write-probe every 2 s. Shim p95 ≥ 30 ms → shim switches to `posix_spawn`-free minimal code path (no Foundation `JSONSerialization`; hand-assembled JSON).

---

# Probes (feasibility; P1 needs the user's iPad, P2/P3 are autonomous)

## P1 — Sidecar window and pointer behaviour
**Model** sonnet (**human** with the iPad connected, ≈ 10 min) · **Owns** `spikes/p1/**`, `docs/spikes/P1-*`
A `WKWebView` test page logging `pointerType/pressure/tiltX` and touch events; a window that moves to and enters native fullscreen on a chosen `NSScreen` (list `NSScreen.screens` names/frames; identify the 2518×1836 one); behaviours: Pencil pressure reaches JS?; finger tap → click?; what happens to a fullscreen window when the Sidecar display disconnects (stays, moves, crashes)?; do `NSScreen.didChangeScreenParametersNotification` events fire. **Decision:** feeds I5 (display targeting, reattach on reconnect) and U7 (pressure optional vs fixed width).

## P2 — MediaRemote on this macOS
**Model** sonnet · **Owns** `spikes/p2/**`, `docs/spikes/P2-*`
Clone `ungive/mediaremote-adapter` into `spikes/p2/vendor/` (record commit + license), build, run its `get` while Music, Spotify, or browser audio plays; verify title/artist/album/artwork/elapsed/duration and the play/pause/next/prev commands; test AppleScript for Music.app and Spotify. **Decision:** adapter works → N5 vendors it at the pinned commit with license file; fails → N5 = AppleScript only (Music + Spotify), browser audio marked unsupported, U9 shows "No supported player".

## P3 — Brightness, Lock, Focus
**Model** sonnet · **Owns** `spikes/p3/**`, `docs/spikes/P3-*`
(1) `dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices")` → `DisplayServicesGetBrightness/SetBrightness` on the built-in display; note external displays (two attached) need DDC (`m1ddc`) → P2. (2) `dlopen` login.framework `SACLockScreenImmediate`; fallback keystroke Ctrl-Cmd-Q via System Events (Accessibility). (3) `shortcuts run "<name>"` exit codes and latency using an existing Shortcut the user already has (**list names with `shortcuts list`; do not create/modify any shortcuts**); read Focus state via `~/Library/DoNotDisturb/DB/Assertions.json` (needs Full Disk Access — probably `unsupported`). **Decision:** per feature yes/no + fallback; N2/N6 acceptance adjusts.
