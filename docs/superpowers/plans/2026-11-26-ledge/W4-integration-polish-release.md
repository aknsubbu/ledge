# W4 — Integration, Polish, Release

Index: `../2026-11-26-ledge-mac-app.md` (read first). Constraints, Review Focus, contract and execution protocol §6 apply to every task here. Block format as in `W0-foundation-contract-spikes.md`.

Order (index §4): **I1 → {I2, I3, I4, I5} (parallel) → {Q1, Q2, Q3} → {Q4, Q5}**; I6 optional. W4 tasks start only after every task in their **Depends** is merged. Merge order inside the parallel set: I1, I5, I4, I2, I3 (I1 touches `main.swift`/`Composition.swift`; I5 touches `AppDelegate.swift`/`WebWindow.swift`; they must not overlap).

**Frozen-file permissions (the only ones in the plan):** I1 edits `Sources/LedgeApp/Composition.swift`; I6 edits `Routes.swift` and `UIServer.swift` (only after its CHANGE note is merged). No W4 task edits `ui/src/widgets/registry.ts` or `ui/src/screens/index.ts`; a missing or unregistered widget/screen found by Q1 goes back as `BLOCKED` to the owning U-task.

**Live-fire rule (index §6.6) for all W4 scripts:** anything touching real Claude, Terminal, EventKit, AX or TCC runs against an app instance started by `scripts/e2e-launch.sh` (`LEDGE_HOME=$(mktemp -d)`, random `LEDGE_PORT`) and, for Claude, inside `spikes/sandbox/e2e/run/<ts>/` with project-scoped `.claude/settings.json`. **No W4 task writes the real `~/.claude`.** Read-only copies of `~/.claude/settings.json` into a temp dir are allowed (I3 dry-run, Q4 copy-install). Every script traps `EXIT` to kill what it spawned and delete its temp dirs. Scripts that need a human say so in a `HUMAN GATE:` line printed before pausing.

**Shared shell library (created by I1, reused by I2–I4, Q2, Q3):** `scripts/lib/e2e-common.sh` exports `ledge_start [--as-dev|--virgin-tcc]` (sets `LEDGE_HOME LEDGE_PORT LEDGE_PID LEDGE_TOKEN`), `ledge_api <GET|POST> <path> [json]` (adds bearer token + `X-Ledge: 1`, prints body), `ledge_slice <name>` (`jq` of `/api/snapshot`), `ledge_wait <jq-expr> <timeout-s>` (polls every 200 ms, exit 1 on timeout, prints last snapshot), `ledge_stop`. Bash 3.2-compatible (macOS default), `jq` and `python3` assumed present (verify with `command -v` at start; fail with an install hint).

---

## I1 — PermissionsService, AppInfoService, launch harness, service-start audi

> **AMENDED — Resolutions #4/#9: no ClientTracker and no SSE.swift edits — consume `Hub.connectedClients`; add the `notifications` permission kind.**
**Wave** 4 · **Depends** N1–N6, B7, U8, U10 (and T0.3) · **Model** sonnet · **Owns** `Sources/LedgeApp/{PermissionsService,AppInfoService,PermissionQuerying,SystemPermissionQuery,CLI}.swift`, `Tests/LedgeAppTests/**`, `scripts/e2e-launch.sh`, `scripts/lib/e2e-common.sh`, **edits frozen `Sources/LedgeApp/Composition.swift`** (constructor injection + `Adapters` overrides only, no change to the service list) and `main.swift` (env `LEDGE_NO_WINDOW=1` skips `WebWindow`).

**Files — Create:** as Owns. `CLI.swift` starts with `--print-paths` (prints `Paths` as JSON: `appSupport, run, ingestSocket, tokenFile, binDir`); Q4 extends it.

**Interfaces — Consumes:** `LedgeService`, `Hub` (§3.4), `PermissionsSlice`/`AppInfoSlice` from LedgeProto, `appinfo.connectedClients`. **Produces:**
```swif
enum PermissionKind: String, CaseIterable, Sendable { case calendars, reminders, accessibility, screenRecording, automationTerminal, microphone, speech, location }
protocol PermissionQuerying: Sendable {
  func state(of: PermissionKind) async -> PermissionState          // never prompts; granted|denied|notDetermined|unknown
  func request(_: PermissionKind) async -> Bool                    // true = OS prompt was shown
}
enum PermissionPane { static func url(for: PermissionKind) -> URL } // x-apple.systempreferences:com.apple.preference.security?Privacy_<Calendars|Reminders|Accessibility|ScreenCapture|Automation|Microphone|SpeechRecognition|LocationServices>
// connected-client count comes from Hub.connectedClients (T0.3); I1 adds no tracker
```
`SystemPermissionQuery` maps (all non-prompting):
- calendars/reminders: `EKEventStore.authorizationStatus(for:)` (`.fullAccess`→granted, `.writeOnly/.denied/.restricted`→denied, `.notDetermined`).
- accessibility: `AXIsProcessTrusted()`; screenRecording: `CGPreflightScreenCaptureAccess()` (false cannot distinguish notDetermined from denied → `unknown`; UI shows "Grant access").
- automationTerminal: `AEDeterminePermissionToAutomateTarget(…, askUserIfNeeded: false)` (`noErr`→granted, `-1743`→denied, `-1744`→notDetermined, `-600` Terminal not running→unknown; never launches Terminal).
- microphone: `AVCaptureDevice.authorizationStatus(for: .audio)`; speech: `SFSpeechRecognizer.authorizationStatus()`; location: `CLLocationManager().authorizationStatus`.

Actions `permissions.request{kind}` (notDetermined and OS can prompt → prompt; otherwise `NSWorkspace.open(PermissionPane.url)`) and `permissions.openSettings{kind}` (always opens). Unknown `kind` → `badRequest`.

- [ ] **Step 1: Failing tests** (`Tests/LedgeAppTests/PermissionsServiceTests.swift`, fakes `FakePermissionQuerying`, `FakeOpener`, injected `NotificationCenter` and `Ticker`):
  - `testPublishesAllEightKindsInEnumOrder`: slice `items.map(\.kind) == PermissionKind.allCases`.
  - `testHangingQueryYieldsUnknownWithinTwoSeconds`: one kind sleeps 10 s → slice published < 3 s, that kind `unknown`, other seven correct.
  - `testRequestPromptsWhenNotDetermined`: request called once, opener not called.
  - `testRequestOpensPaneWhenDenied`: opener received `…Privacy_Calendars`.
  - `testOpenSettingsAlwaysOpens`; `testUnknownKindIsBadRequest`.
  - `testDidBecomeActiveRequeries`: post `NSApplication.didBecomeActiveNotification` → slice republished with changed fake state ≤ 1 s.
  - `testPollsEveryFiveSecondsOnlyWhileClientsConnected`: fake ticker, `connectedClients == 0` → zero queries across 3 ticks; `1` → one query round per tick.
  - `AppInfoServiceTests.testSliceHasVersionPortDisplayName`: version = `CFBundleShortVersionString` or `"dev"`, port = `LEDGE_PORT`.
  - `AppInfoServiceTests.testConnectedClientsMirrorsHub`: fake hub count 2 → slice shows 2; 1 → 1.
  - `ServiceStartAuditTests.testEveryServiceStartReturnsUnder100ms`: builds `Composition.makeServices(adapters: .fakes)` against a temp-`LEDGE_HOME` Hub, measures `start` per service with `ContinuousClock`, fails listing the offender.
  - `ServiceStartAuditTests.testEveryServiceSurvivesThrowingAdapter` (`Adapters.throwing`: each adapter protocol from N/B/C tasks replaced by a double that throws or never returns; assert: no crash, `start` returns < 100 ms, the service's slice becomes `unavailable|error|denied` with non-empty `message` within 3 s, `GET snapshot` still serves the other slices). A service whose adapter is not injectable is reported as `BLOCKED <owner-task>`, not skipped.
- [ ] **Step 2: Run** `swift test --filter LedgeAppTests` → FAIL.
- [ ] **Step 3: Implement** the Interfaces; `Composition.makeServices(adapters:)` gains an `Adapters` struct (default = real); replace the `PermissionsService`/`AppInfoService` stubs. Run → PASS. Commit `feat(app): permissions + appinfo services, client tracker, start audit`.
- [ ] **Step 4: `scripts/e2e-launch.sh`** (`--virgin-tcc`: copy `build/Ledge.app` to a temp dir, set `CFBundleIdentifier=dev.ledge.app.e2e` via PlistBuddy, ad-hoc re-sign, so no TCC grant exists and the user's real `dev.ledge.app` grants are never touched; `--as-dev`: run the signed `build/Ledge.app` in place so granted permissions apply; both set `LEDGE_HOME`, `LEDGE_PORT`, `LEDGE_NO_WINDOW=1`, read the token via `Ledge --print-paths`, wait for `/api/snapshot` 200, print `export` lines for sourcing). Builds the app first if `build/Ledge.app` is missing.
- [ ] **Step 5: Integration test `scripts/tests/e2e-snapshot.sh`** (sourced lib, `--virgin-tcc`). Within 5 s of launch, assert:
  - `/api/snapshot` has exactly the slice names in `contracts/schema/slices/*.json` (23, derived from the directory, not hard-coded).
  - No slice has `status=="error"`; every non-`ok` slice has a non-empty `message` and `data==null`.
  - `calendar`, `reminders`, `windows` are `denied`; `permissions.items` lists all eight kinds, with calendars/reminders/accessibility not `granted` (Review Focus 5).
  - **Run** after building: expect `PASS 25 slices, 0 error, denied states present` and exit 0. Commit `test(app): launch harness + snapshot integration test`.

**Acceptance:** `swift test --filter LedgeAppTests`, `scripts/tests/e2e-snapshot.sh` exit 0; the audit lists every service with its measured `start` ms (all < 100).
**Review Focus pins:** 5 (denied, not blank, never a crash).

---

## I2 — Dev and system widgets, end to end
**Wave** 4 · **Depends** B1–B6, U4, U8, I1 (uses its harness; index order I1 → I2) · **Model** sonnet · **Owns** `scripts/verify-system.sh`, `scripts/verify-dev.sh`, `scripts/lib/sysparse.py`, `scripts/tests/test-sysparse.sh`, `scripts/tests/fixtures/{top,vm_stat,df,netstat,lsof}.txt`, `docs/qa/system-verify.md` (output). **Fix-forward only through `BLOCKED <task>` notes to B1–B6/U4/U8; this task edits no product file.**

**Interfaces — Consumes:** slices `system, procs, servers, repos`; actions `proc.terminate`, `server.stop`, `settings.set`. **Produces:** `sysparse.py` subcommands `top-cpu`, `vm-used`, `df-free`, `netstat-rates`, each reading a fixture/stdin and printing one number; `verify-system.sh` exits 0 only if every comparison passes, prints a table `metric | ledge | reference | tolerance | PASS/FAIL`.

- [ ] **Step 1: Failing parser tests** `scripts/tests/test-sysparse.sh` with recorded outputs in `scripts/tests/fixtures/`: `top-cpu` on a `top -l 3 -n 0` capture with user 12.5% + sys 7.5% for the last sample prints `20.0`; `vm-used` on a `vm_stat` capture (page size 16384, active+wired+compressor pages) prints the byte value computed by hand in the test; `df-free` on `df -k /` prints bytes; `netstat-rates` on two `netstat -ib` captures 10 s apart for `en*` rows prints down/up Bps. **Run** → FAIL (script missing).
- [ ] **Step 2: Implement `sysparse.py`.** Run → PASS. Commit `test(qa): system reference parsers`.
- [ ] **Step 3: `verify-system.sh`** against `ledge_start --as-dev`. For idle and with load (`yes >/dev/null` × `cores/2`, PIDs recorded for cleanup):
  - CPU: sample Ledge `system.cpu.pct` every 1 s for 10 s and average; reference = mean of samples 2..11 of `top -l 11 -s 1 -n 0` → **±8 pts**.
  - Memory: Ledge `usedBytes` vs `vm_stat` (active + wired + compressor pages × page size) → **±5 % of `totalBytes`**; `totalBytes == sysctl -n hw.memsize` exactly.
  - Pressure: equals the mapping of `sysctl -n kern.memorystatus_vm_pressure_level` (1→normal, 2→warn, 4→critical).
  - Disk: `totalBytes` within 1 GB of `df -k /` size; `freeBytes ≥ df_free − 1 GB` and `≤ df_free + 50 GB` (B1 reports "important usage" capacity, which includes purgeable space and legitimately exceeds `df`; the delta is printed).
  - Network: Ledge average vs `netstat -ib` `en*` delta over the same 10 s → **±25 % or ±50 KB/s, whichever is larger** (idle machines have no meaningful percentage).
  - `sysctl vm.swapusage` is printed as information only (no slice field).
  - Disk-activity generator: `dd if=/dev/zero of=$TMP/f bs=1m count=512` (network-free, deleted on exit). **Run** → expect all PASS or fail with a named metric.
- [ ] **Step 4: `verify-dev.sh`** (each case an assertion, polling ≤ 30 s with `ledge_wait`; cleanup trap kills every spawned PID and removes temp repos):
  - `yes >/dev/null` appears in `procs.rows` (name `yes`, `cpuPct` within ±10 of `top -l 2 -pid <pid> -stats cpu`).
  - `python3 -m http.server 8765` in a temp dir → `servers.rows` has `port==8765`, `state=="up"`, `canStop==true`; no row with port 5000 or 7000 (ControlCenter filtered); `server.stop` → process gone (`kill -0` fails) ≤ 5 s and row `down|absent` ≤ 8 s.
  - `sleep 600`: `startedAt` computed by the script from `ps -o lstart= -p` converted to epoch seconds; `proc.terminate {force:false}` → exits ≤ 5 s. A SIGTERM-ignoring `sh -c 'trap "" TERM; sleep 600'` → `force:false` leaves it alive after 4 s, `force:true` kills it ≤ 3 s. Wrong `startedAt` → `ok:false` and the process is still alive.
  - Kill guards: pid of Ledge itself (`$LEDGE_PID`) → `error.code=="denied"`; pid 1 → `denied`; a root-owned process (first `ps -axo pid=,user=` row with user `root`, pid > 1) → `denied`; every guard asserts the target is still alive afterwards.
  - Repos: create `$TMP/scan/r1` (`git init`, one commit, then `echo x > new.txt`), `settings.set` with `scanRoots` = `["$TMP/scan"]` (read the current `settings` slice, change only that key) → row for `r1` with `uncommitted>=1`, `atRisk==true` ≤ 30 s; after `git add -A && git commit` → `uncommitted==0`.
- [ ] **Step 5: Run both scripts** (`scripts/verify-system.sh && scripts/verify-dev.sh`).
  - Expect `ALL PASS` from each; paste the tables into `docs/qa/system-verify.md`.
  - Re-run once with the machine busy (a build in another terminal) to confirm tolerances are not flaky; record both runs.
  - Commit `test(qa): system and dev end-to-end verification`.

**Acceptance:** both scripts exit 0 on this Mac; parser tests green; a failing metric produces a `BLOCKED <task>` line naming B1/B2/B3/B4 and the metric.
**Review Focus pins:** none directly; destructive-action guards (Global Constraints) are asserted here.

---

## I3 — Claude end-to-end live-fire harness
**Wave** 4 · **Depends** C1–C6, U3, S1, S2, S3, I1 · **Model** sonnet · **Owns** `scripts/e2e-claude.sh`, `scripts/e2e-installer-dryrun.sh`, `spikes/sandbox/e2e/**`, `docs/qa/e2e-claude-report.md` (output). No product file is edited.

**Files — Create:** `spikes/sandbox/e2e/{lib.sh, render-settings.sh, selftest.sh, fake-claude.sh, fixtures/original-statusline.sh, fixtures/statusline-stdin.json, scenarios/{01-allow,02-deny,03-timeout,04-resolved-elsewhere,05-two-sessions,06-kill9,07-ledge-quit,08-statusline,09-inject,10-interrupt}.sh}`. Each run creates `spikes/sandbox/e2e/run/<ts>/` (git-ignored by the existing `spikes/**/out/` rule plus `run/`: add `spikes/sandbox/e2e/run/` via the T0.1 `.gitignore` pattern `spikes/**/run/`; if absent, I3 reports `BLOCKED T0.1`) holding `.claude/settings.json`, marker files and probe output.

**Interfaces — Consumes:**
- S1 `spikes/s1/probe.sh` (extra recording hook, oracle for `UserPromptSubmit`/`Stop`) and the `docs/spikes/S1-*`, `S2-*`, `S3-*` answer tables.
- S2 `spikes/s2/lib` (`term_open`, `term_history`, `term_keys`, tty→pid); S3 fixture of the user's original statusline; I1 harness.

**Produces:**
- `render-settings.sh <run-dir> <app-dir>` writing project-scoped hooks `LEDGE_HOME=<tmp> <app>/Contents/Helpers/ledge-hook <Event>` (PermissionRequest sync with `timeout` = `approvalTimeoutSec+20`; the rest `async:true`) and a `statusLine` wrapper whose original command is stored under `$LEDGE_HOME` the way C4 does.
- A preflight that refuses to run if `~/.claude/settings.json` already contains `ledge-hook` (double hooks would corrupt results) or if `LEDGE_E2E_CONSENT` is not `1`.

- [ ] **Step 1: Failing harness self-test** `spikes/sandbox/e2e/selftest.sh` using `fake-claude.sh` (a shell script that reads the same settings, calls the shim binaries with fixture payloads and honours decisions) in place of Terminal + real `claude`: asserts `ledge_wait`, `render-settings.sh` output (valid JSON, hook paths executable, `timeout` > `approvalTimeoutSec`, no path under `$HOME/.claude`), cleanup kills the instance and leaves no process (`pgrep -f e2e/run/<ts>` empty), and scenario 01 passes against the fake. **Run** → FAIL.
- [ ] **Step 2: Implement `lib.sh`, `render-settings.sh`, scenario 01 (fake driver), `e2e-claude.sh --fake`.** Run selftest → PASS. Commit `test(e2e): claude harness with fake driver`.
- [ ] **Step 3: Live scenarios** (`e2e-claude.sh` without `--fake`; `ledge_start --as-dev`; Terminal tab via S2 technique; each scenario prints `PASS|FAIL <n> <assertion>` and writes `docs/qa/e2e-claude-report.md`):
  1. Prompt `Use Bash to run: touch <run>/m1`. Poll every 200 ms: the approval appears `pending` with the session `needsYou` in the same snapshot, first sighting ≤ 2 s after `createdAt`; `claude.decide allow` → `m1` exists ≤ 10 s, approval `allowed`, session reaches `done`.
  2. Same with `m2` and `deny` and an instruction to reply `DENIED-OK` if the tool is denied: `m2` absent after 10 s, terminal history contains `DENIED-OK`.
  3. `settings.set approvalTimeoutSec=8`, no decision: approval `expired` between 6 and 12 s after `createdAt`, and the terminal permission dialog (regex from the S1 answer table) is visible ≤ 5 s later; marker not created. If S1 says the dialog is visible while the hook is pending, also assert it is visible before expiry.
  4. Answer in the terminal while pending (key sequence from S1/S2; if S1 says the dialog is hidden while pending, kill only the shim process for that approval instead): approval becomes `resolvedElsewhere` ≤ 5 s; a late `claude.decide allow` for that id returns `invalidState` and the marker for that request is untouched; a second prompt creates a NEW approval whose `claude.decide` succeeds (Review Focus 2).
  5. Two tabs in one cwd: two sessions with distinct `id` and `tty`, equal `cwd`; deciding an approval in one leaves the other session's status unchanged.
  6. `kill -9` the pid reported in the session (verify `ps -o comm=` basename is `claude` first) → session removed ≤ 15 s; any pending approval for it leaves `pending` (Review Focus 3).
  7. With an approval pending, `kill -TERM $LEDGE_PID`: terminal dialog visible ≤ 5 s (shim fell back), answering it lets the tool run (`m7` exists) and Claude finishes the turn — never hung (Review Focus 1).
  8. Statusline: `ledge-statusline < fixtures/statusline-stdin.json` stdout is `cmp`-identical to `fixtures/original-statusline.sh < …` (bytes, exit 0); in the live session, after one prompt, `claude.sessions[0].contextPct` is non-null and `usage.source` equals `statusline` with `fiveHour` present only if the S3 answer table says `rate_limits` exists (otherwise `none` and the ring shows "—").
  9. Idle session: `claude.inject {text:"Reply with PONG"}` → `{via:"terminal"}` and the S1 probe log holds exactly one `UserPromptSubmit` with that text; busy session (long `sleep 30` task) → `invalidState` without `force`, ok with `force:true`; a text containing `\n` → `badRequest` (Review Focus 4).
  10. `claude.interrupt` during a 40 s tool call: per S2 decision either the turn ends (S1 probe records `Stop` ≤ 5 s) or the action returns `unsupported`, and the session's `canInject`/UI hides the button.
- [ ] **Step 4: Installer dry-run** `scripts/e2e-installer-dryrun.sh`: copies `~/.claude/settings.json` (read-only `cp`) into `$TMP/claude/`, starts `ledge_start --as-dev` with `CLAUDE_CONFIG_DIR=$TMP/claude`, calls `claude.install.preview` only, prints the diff, then asserts `cmp $TMP/claude/settings.json $TMP/claude/settings.json.orig` and that `shasum ~/.claude/settings.json` is unchanged from before the run. It never calls `.apply`.
- [ ] **Step 5: Run** `spikes/sandbox/e2e/selftest.sh` then `LEDGE_E2E_CONSENT=1 scripts/e2e-claude.sh` → expect `10/10 scenarios PASS`; failures become `BLOCKED <C-task>` lines. Commit `test(e2e): claude live-fire scenarios and installer dry-run`.

**Human gate (printed before scenario 1):** click "OK" once on the macOS Automation prompt (Ledge → Terminal); after scenario 8, compare the ring in the Ledge Claude screen with Claude's `/usage` and answer `y/n`; the answer is recorded in the report.
**Acceptance:** selftest and live run green, report committed with the dry-run diff attached.
**Review Focus pins:** 1 (scn 7), 2 (scn 4), 3 (scn 6), 4 (scn 9).

---

## I4 — ModesService, CanvasService, Mac live checks

> **AMENDED — Resolutions #2/#7: no `Routes.swift` edit; call internal action `modes.setActive{id?}` (B7 is the only `modes` publisher); mode preset actions are `{action, params}`.**
**Wave** 4 · **Depends** N1–N6, B7, U6, U7, I1 · **Model** sonnet · **Owns** `Sources/LedgeApp/{ModesService,CanvasService}.swift`, `Tests/LedgeAppTests/{ModesServiceTests,CanvasServiceTests}.swift`, `scripts/e2e-mac.sh`, `scripts/lib/{winbounds.swift,cal-fixture.applescript}`. Does not edit `Routes.swift` (the 16 MB body limit is T0.3).

**Interfaces — Consumes:** `hub.perform`, `modes` slice (`presets[].actions: [Action]` with `{action, params}` per contract), `Paths`. **Produces:**
```swif
struct ModeResult: Codable, Equatable { let action: String; let ok: Bool; let error: String? }
// ModesService: handle("mode.apply", {id}) -> {"results":[ModeResult]}; init(actionTimeout: Duration = .seconds(10))
// CanvasService: handle("canvas.save", {pngBase64}) -> {"path":"<LEDGE_HOME>/canvas/<unix-ms>.png"}; init(clock:, maxBytes: 10*1024*1024, keep: 20)
```

- [ ] **Step 1: Failing tests.**
  - Modes (fake `perform`): `testActionsRunSequentiallyInOrder`.
  - `testPartialFailureContinues`: [ok, throws, ok] → results `[true,false,true]`, third still invoked.
  - `testPerActionTimeout`: `actionTimeout: 50ms`, hanging action → `ok:false, error:"timed out"`, next action still runs.
  - `testUnknownModeIsNotFound`; `testNotMineReturnsNil`.
  - `testNestedModeApplyIsBadRequestResult`: preset containing `mode.apply` → that entry `ok:false`, no recursion.
  - `testActiveSetAfterApply`: published `modes.active == id` and `presets` unchanged (see gap 2).
  - Canvas: `testRejectsNonPNGMagic` (JPEG bytes → `badRequest`); `testRejectsInvalidBase64`.
  - `testRejectsOver10MB`: decoded 10 MB + 1 → `badRequest`, nothing written.
  - `testWritesFileMode0600UnderCanvasDir`.
  - `testKeepsNewest20`: 25 saves with a fake clock → exactly 20 files, the 5 oldest gone.
  - Server: `testActionBodyAccepts14MBBase64` (POST `/api/actions/canvas.save` with a 13.4 MB body → not 413); `testOversizedBodyRejected413` (> 16 MB).
  - **Run** `swift test --filter 'ModesServiceTests|CanvasServiceTests|BodyLimitTests'` → FAIL.
- [ ] **Step 2: Implement; raise the action body limit in `Routes.swift` to 16 MB.** Run → PASS. Commit `feat(app): modes, canvas services, action body limit`.
- [ ] **Step 3: `scripts/e2e-mac.sh`** (exits 2 with a notice unless `LEDGE_LIVE_TESTS=1`; `ledge_start --as-dev`; traps restore everything):
  - volume: remember `osascript -e 'output volume of (get volume settings)'`; `audio.setVolume 0.30` → osascript reads `30±2` and `audio.outputVolume` ≈ 0.30; restore original.
  - keepAwake: `power.keepAwake {on:true}` → `pmset -g assertions` shows `PreventUserIdleDisplaySleep` owned by `Ledge`; `{on:false}` → absent ≤ 3 s.
  - snap: open TextEdit via `osascript`, find its window in the `windows` slice, `windows.snap {rect:{x:0,y:0,w:0.5,h:1}}`; bounds read independently with `scripts/lib/winbounds.swift` (`CGWindowListCopyWindowInfo`, no TCC needed) equal half the target display width ±4 px; TextEdit quit afterwards without saving.
  - clipboard: `printf 'ledge-e2e-<rand>' | pbcopy` → `clipboard.items[0].preview` contains it ≤ 2 s; a pasteboard item typed `org.nspasteboard.ConcealedType` (written by a `swift -e` one-liner) never appears.
  - calendar: `cal-fixture.applescript` creates calendar `Ledge E2E Temp` and an event `LEDGE-E2E-<rand>` starting in 2 min; if the `calendar` slice already shows a real event starting sooner the check prints `INCONCLUSIVE` and fails the run; else `calendar.next.title` equals the title ≤ 20 s; the temp calendar is deleted on exit (trap).
  - modes: set a preset `[audio.setVolume 0.2, power.keepAwake on, no.such.action]` via `settings`/`modes` write, `mode.apply` → three results with the last `ok:false`; volume and keepAwake restored.
  - canvas: `canvas.save` with a 1×1 PNG → file exists at the returned path, mode 600.
  **HUMAN GATE:** one Automation consent each for Calendar and TextEdit for the shell host the first time; Accessibility for Ledge must already be granted (the script checks `permissions` and stops with the exact pane URL otherwise).
- [ ] **Step 4: Run** `LEDGE_LIVE_TESTS=1 scripts/e2e-mac.sh` → expect `7/7 PASS`. Commit `test(e2e): mac services live checks`.

**Acceptance:** unit tests green; live script green; no calendar named `Ledge E2E Temp` remains (`osascript` count 0).
**Review Focus pins:** 5 (denied Accessibility/Calendar surfaces as a message and a stop, not a hang).

---

## I5 — App chrome: window, display targeting, menubar, hotkey, notifications, login item

> **AMENDED — also owns `UIModeController` (`Sources/LedgeApp/UIModeController.swift`): reads `settings.ui.mode` via `hub.settingsChanges()` — `window` ⇒ show window + `.regular` policy; `network` ⇒ do not open the window at launch, `.accessory` policy, window still summonable; `both` ⇒ window + regular. Menubar menu gains "UI: Window / iPad / Both" (writes through `hub.perform("settings.set")`, an internal loopback-trusted call) and "Pair iPad…" (opens the window on Settings → iPad access). Named tests: `UIModeControllerTests.testNetworkModeHidesWindowAndSetsAccessory`, `testSwitchingToBothShowsWindow`, `testLaunchInNetworkModeDoesNotCreateWindow` with a fake window host. Notifications also fire when the timer slice becomes `done`.**

> **AMENDED — Resolution #12: use `DisplayChooser`/`ScreenInfo` from LedgeCore; Notification authorization is requested here (kind `notifications`).**
**Wave** 4 · **Depends** T0.3, P1, U1, U2 · **Model** sonnet · **Owns** `Sources/LedgeApp/{AppDelegate,WebWindow,WindowPlacer,MenuBarController,MenuTitle,HotKeyController,HotKeySpec,NotificationController,NotificationContent,LoginItemController,DockPolicy,QuitPolicy}.swift`, `Tests/LedgeAppTests/Chrome*Tests.swift`, `docs/qa/i5-manual-checklist.md`. Does not edit `Composition.swift` (chrome is wired from `AppDelegate`).

**Interfaces — Consumes:** `hub.snapshot()/subscribe()` slices `usage`, `claude`, `settings` (hotkey, display target), `docs/spikes/P1-*` answer table. **Produces:**
```swif
struct ScreenInfo: Equatable, Sendable { let name: String; let frame: CGRect; let isMain: Bool }
// DisplayChooser.pick and ScreenInfo come from LedgeCore (T0.3); do not redefine
func clampFrame(_ f: CGRect, to visibleFrames: [CGRect], minVisible: CGFloat = 80) -> CGRec
protocol PlaceableWindow: AnyObject { var displayName: String { get }; var isFullScreen: Bool { get }; func exitFullScreen(); func setFrame(_: CGRect) }
struct WindowPlacer { func screenParametersChanged(window: PlaceableWindow, screens: [ScreenInfo]) }
func menuTitle(usage: UsageSlice?, claude: ClaudeSlice?, now: Date) -> String
struct NotificationThrottle { mutating func shouldNotify(sessionId: String, now: Date) -> Bool }   // 1 per session per 30 s
enum NotificationContent { static func make(project: String) -> (title: String, body: String, userInfo: [String: String]) }
struct HotKeySpec { static func parse(_ s: String) -> HotKeySpec?; let keyCode: UInt32; let carbonModifiers: UInt32 }
enum QuitPolicy { static func needsConfirmation(pendingApprovals: Int) -> Bool }
```

- [ ] **Step 1: Failing tests.**
  - DisplayChooser: `testNamedTargetPicked`, `testMissingTargetFallsBackToMain`, `testNilTargetIsMain`.
  - `testSidecarNameFromP1`: the display-name literal copied from the P1 answer table, with the 2518×1836 frame.
  - `clampFrame` with screens `(-1920,0,1920,1080)` + `(0,0,1440,900)`: `testNegativeOriginDisplayKeepsWindowOnLeftScreen` (frame `(-2500,100,800,600)` → result inside the first screen).
  - `testFullyOffscreenFrameCentersOnMain`; `testOversizedFrameShrinksToScreen`; `testFrameStraddlingBothKeepsOriginIfMinVisible`.
  - `WindowPlacer.testWindowOnVanishedDisplayMovesToMainAndLeavesFullscreen`: fake window on `"Sidecar"` and fullscreen, screens without it → `exitFullScreen` called before `setFrame` onto main.
  - `testFramePersistedPerDisplayName`: two display names, independent frames.
  - `menuTitle`: `38.4 → "38%"`; one `needsYou` → `"38% · 1 waiting"`; `usage == nil` → `"—"`; `nil` usage with 2 waiting → `"— · 2 waiting"`; window past `resetsAt` → `"—"` (never `0%`).
  - `testBodyIsProjectNameOnly`: session whose `activity` and approval `summary` contain sentinel `rm -rf SENTINEL`; sentinel absent from title, body and every `userInfo` value; body == project.
  - `testThrottleOnePerSessionPer30s`: t=0 true, t=29 false, t=31 true; other session independent.
  - `testOnlyOnTransitionToNeedsYou`: same snapshot twice → one notification; `testSuppressedWhenWindowIsKey`.
  - `HotKeySpec`: `"⌥Space"` → keyCode 49, modifiers `optionKey` (0x0800); `"⌃⌘K"` → keyCode 40, `cmdKey|controlKey`; `"nonsense"` → `nil` (controller then registers the default).
  - `QuitPolicy`: 0 → false, 2 → true.
  - `LoginItemController`, `DockPolicy` against fake `SMAppService`/`NSApplication` wrappers: `enable` → `register` once; hide Dock → policy `.accessory`.
  - **Run** `swift test --filter Chrome` → FAIL.
- [ ] **Step 2: Implement.**
  - `WebWindow`: borderless, `titlebarAppearsTransparent`, `collectionBehavior = .fullScreenPrimary`, hidden-traffic-lights option (settings), restores the saved frame via `clampFrame`.
  - Fullscreen: move to the picked screen first, then `toggleFullScreen`; menu "Enter Full Screen" and ⌃⌘F both work; ordering per P1.
  - Hotkey: Carbon `RegisterEventHotKey` toggling show/hide, re-registered on `settings` change; an unparsable setting registers the default ⌥Space.
  - Menubar `NSStatusItem`: title from `menuTitle`; menu Show Ledge, Settings, "N approvals waiting", Quit (confirmation text: pending approvals "will fall back to the terminal").
  - Notification via `UNUserNotificationCenter` on the transition rule above; login item via `SMAppService.mainApp`; Dock icon hidden via activation policy `.accessory`.
  - **Run** → PASS. Commit `feat(app): window chrome, menubar, hotkey, notifications, login item`.
- [ ] **Step 3: Manual checklist** `docs/qa/i5-manual-checklist.md`: records P1 results (Pencil pressure, finger tap, Sidecar disconnect behaviour) and the rows to tick on the Mac and the iPad: fullscreen on Sidecar, disconnect Sidecar → window on main and not fullscreen, reconnect, ⌥Space toggles, menubar string updates within 2 s of an approval, notification shows project name only, 2nd notification inside 30 s suppressed, launch-at-login toggle, Dock icon hidden.

**Acceptance:** `swift test --filter Chrome` green; checklist rows ticked by the human and committed.
**Review Focus pins:** 5 (no data in notifications; vanished display handled).

---

## I6 — moved to W5

LAN/iPad end-to-end and the human iPad checklist are now task **I6 in `W5-ipad-network-access.md`** (P1, not optional). Ignore any earlier mention of I6 here.

## Q1 — Visual parity against the wireframe

> **AMENDED — also run the visual comparison at the iPad landscape emulation (1180×820 CSS px, touch, DPR 2, safe-area insets 0/20/0/20) against the LAN URL of the running app (after pairing a device cookie); same thresholds.**
**Wave** 4 · **Depends** U1–U10, T0.4 · **Agent** gem-browser-tester · **Owns** `scripts/visual-diff.mjs`, `scripts/visual-capture.md` (the capture procedure), `docs/qa/visual/**`, `docs/qa/visual-report.md`; adds devDependencies `pixelmatch` and `pngjs` to the root `package.json`. Edits no UI file; failures go back as `BLOCKED <U-task>`.

**Interfaces — Consumes:** `npm run dev:mock -- --scenario=default --port=47822`, the wireframe at `file://…/docs/design/command-centre-v5.html`. **Produces:** `node scripts/visual-diff.mjs <a.png> <b.png> <out-diff.png> [--max=0.02]` → prints `diff=<ratio>` and exits 1 above `--max` or on size mismatch.

**Capture rules:**
- Wireframe viewport `1212×900` so its `fit()` scale is exactly 1; clip to the `#pad` padding box (inset 14 px: **1152×792**, bezel excluded). Ledge viewport `1152×792`, clip to `[data-stage]` (design size resolved by the orchestrator, see Resolutions).
- Both pages get the same injected stylesheet before capture: `*{color:transparent!important;caret-color:transparent!important;text-shadow:none!important;animation:none!important;transition:none!important}`.
- Masked data selectors (painted `background:#808080!important;border-color:#808080!important` on both sides): **`.ring, .bar i, .time, .big, #clock, #date, .art, canvas, pre`** and any element with `data-live`.
- Static copy strings are verified separately by DOM text, not pixels, against the index list ("Needs you", "Working", "Done", "Review request", "Allow once", "Deny", "Resets in", "5-hour limit", "Weekly limit").

**States (both sides, driven by accessible name; wireframe function in parentheses):**
- Screens: nav buttons by `aria-label` (`show(id)`) for `home claude dev canvas day mac`.
- Approval modal: the "Review request" button (`#review`), Ledge on `--scenario=needsYou`.
- Media sheet: the mini-player bar (`media(true)`). Home edit mode: the ✎ button (`editing(true)`).

- [ ] **Step 1: Failing check:** `node scripts/visual-diff.mjs fixtures/a.png fixtures/a-modified.png out.png` on two committed 100×100 PNGs differing in 3 % of pixels exits 1 (`--max=0.02`), identical pair exits 0, different sizes exits 1 with `size mismatch`. **Run** → FAIL (script missing). Implement; **Run** → PASS.
- [ ] **Step 2: Capture** the nine states from each side into `docs/qa/visual/<state>.{wireframe,ledge}.png` (states: `home claude dev canvas day mac approval-modal media-sheet home-edit`), run the diff script per state → `<state>.diff.png`.
- [ ] **Step 3: Report** `docs/qa/visual-report.md`: per state `diff %`, pass/fail (≤ 2 %), the masked selector list above, any size mismatch, and the owner (home → U8, home-edit → U2, claude and approval-modal → U3, dev → U4, day → U5, mac → U6, canvas → U7, media-sheet → U9, nav/chrome → U1). Commit `test(qa): visual parity report`.

**Acceptance:** all nine states ≤ 2 % or listed as `BLOCKED <owner>` with the diff image path.
**Review Focus pins:** none; guards "missing data is never zero" visually only through the `denied`/`empty` scenarios: also capture `home` with `--scenario=denied` and check no `0%`/`0 GB` text via DOM.

---

## Q2 — Security review

> **AMENDED — extend the checklist with the LAN threat model of index §3.8 / Review Focus #6 (unpaired access, DNS rebinding, scope bypass, loopback-only set, redaction, brute force, revoked device, public-address bind, TLS-off warning); run `scripts/e2e-lan.sh` from W5 as evidence.**
**Wave** 4 · **Depends** I1–I5 (I6 if built), C-tasks · **Agent** feature-dev:code-reviewer (reads diffs, judges) + gem-reviewer (runs the checklist) · **Owns** `docs/qa/security-checklist.md`, `docs/qa/security-report.md`, `docs/qa/fuzz-corpus.txt`, `scripts/security-check.sh`, `scripts/tests/security-check.selftest.sh`. Edits no product file.

**Checklist (each item has an ID, a command, the expected result, and severity if it fails; run against `ledge_start --as-dev` unless noted):**
- **S-01 Auth.** No token → 401; token in query string → 401; token + `-H 'Host: evil.test'` → 403; DNS rebinding (`--resolve evil.test:$PORT:127.0.0.1 http://evil.test:$PORT/api/snapshot` with token) → 403; `Origin: http://evil.test` and `Origin: null` on POST → 403; cross-origin form POST (`Content-Type: application/x-www-form-urlencoded` or `text/plain` JSON, cookie sent, no `X-Ledge`) → 403; no `Access-Control-Allow-*` header on any response. Critical.
- **S-02 Sockets.** `stat -f %Lp` of `run/` is `700`, of `ingest.sock` `600`; token file `600`; peer-uid refusal: unit test cited, plus a live attempt with `sudo -n -u nobody` if passwordless else `UNTESTED-LIVE`. High.
- **S-03 No sensitive text at rest or in logs.** Fire hooks (via `ledge-hook`) and statusline payloads whose `tool_input.command`, prompt and `last_assistant_message` contain `LEDGE_SENTINEL_<rand>`, create approvals, copy the sentinel to the pasteboard; then `grep -rIl` the sentinel under `$LEDGE_HOME`, `~/Library/Application Support/Ledge`, `~/Library/Logs`, and `log show --last 10m --predicate 'process == "Ledge"'` → zero hits (clipboard and approvals are memory-only). Critical.
- **S-04 Injection fuzz.** `docs/qa/fuzz-corpus.txt` (≥ 40 lines: `"`, `\`, `'`, `$(touch PWNED)`, backticks, `"; do shell script "touch PWNED"; "`, AppleScript fragments, emoji, `ü`, RTL, 2000-char line). A Terminal tab running `cat > $OUT` stands in for Claude; `claude.inject` each line → `$OUT` is byte-identical to the corpus and no `PWNED` file exists; a `\n` line → `badRequest`. Shell commands for `server.restart/logs` come only from the `settings` slice: `server.restart {key, startCommand:"touch PWNED"}` ignores the extra param. Critical.
- **S-05 Kill guards.** Re-run I2's guard assertions; plus start time mismatch refused. High.
- **S-06 Installer.** Temp `CLAUDE_CONFIG_DIR`: backup byte-identical (`cmp`), apply twice leaves the file byte-identical to after the first apply, uninstall leaves `jq -S .` equal to the original; `grep -rnE '(~|\$HOME|NSHomeDirectory|homeDirectoryForCurrentUser)[^"]*\.claude' Tests scripts spikes Sources` lists only allow-listed read-only lines (I3 copy, S3 `jq` read); any other hit is High.
- **S-07 Path traversal.** `/api/assets/capture/..%2f..%2fetc%2fpasswd`, `/api/assets/artwork/%2e%2e`, `/api/assets/capture/a%00b`, `/..%2f..%2fPackage.swift`, `/%2e%2e/` → 404 and no body containing `root:`. High.
- **S-08 Vendored adapter.** `git ls-files | grep -i mediaremote` resolves the vendored path (recorded by N5); license file present; pinned commit equals the P2 doc. Medium.
- **S-09 Pins.** `Package.resolved` committed with a `revision` for every pin; no `branch:` in `Package.swift`; `npm ci --dry-run` succeeds from the lockfile; `npm audit --omit=dev --audit-level=high` clean or waived in the report. Medium.
- **S-10 Entitlements.** `codesign -d --entitlements - build/Ledge.app` equals the allowlist in `docs/spikes/S4-*`; none of `get-task-allow`, `cs.disable-library-validation`, `cs.allow-unsigned-executable-memory`; `codesign -dvv` shows `flags=…(runtime)`. High.
- **S-11 Session cookie.** `POST /api/session` sets `HttpOnly; SameSite=Strict`; token never in a response body except the one-time fragment flow. Medium.
- **S-12 Network surface.** `lsof -nP -a -iTCP -sTCP:LISTEN -p $LEDGE_PID` shows only `127.0.0.1:$PORT`; outbound destinations during a 5-minute run (`nettop -p $LEDGE_PID -L 1`) only Open-Meteo. High.
- **S-13 WebView.** `WebWindow` navigation delegate refuses non-`127.0.0.1` navigation (opens externally), no `WKScriptMessageHandler` bridge to native, no ATS exception in `Info.plist`. Medium.
- **S-14 Shim stdout.** `ledge-hook` with garbage stdin and with no socket prints nothing and exits 0; `ledge-statusline` prints only the original's bytes. High.

- [ ] **Step 1: Failing self-test** `scripts/tests/security-check.selftest.sh`: runs `scripts/security-check.sh` against `scripts/mock-server.mjs` (which has no auth) and asserts it prints `FAIL S-01` and exits non-zero (negative control proving the check can fail). **Run** → FAIL (script missing).
- [ ] **Step 2: Write the checklist and implement `security-check.sh`.**
  - Automated: S-01, S-02, S-03, S-05, S-07, S-09, S-10, S-11, S-12, S-14, each printing `PASS|FAIL <id>`.
  - Scripted partially and completed by review: S-04, S-06, S-08, S-13.
  - **Run** selftest → PASS; **Run** `scripts/security-check.sh` against the real app.
- [ ] **Step 3: Code-reviewer pass** over `Sources/LedgeServer`, `Sources/LedgeClaude/{Ingest,Installer,TerminalBridge}*`, `Sources/LedgeApp/WebWindow.swift`, each shim, against S-01…S-14; report `docs/qa/security-report.md`: table `ID | result | severity | owner task | evidence path`. Commit `docs(qa): security checklist and report`.

**Acceptance:** report has zero open Critical/High; each finding has an owner and a re-test command. Q4's gate reads this file.
**Review Focus pins:** 1 (S-14), 2 (S-01 CSRF/stale), 4 (S-04), 5 (S-12/S-13).

---

## Q3 — Performance budgets

> **AMENDED — measure with 1 loopback + 2 paired LAN SSE clients: CPU/RSS budgets still hold; slice fan-out ≤ 1 `system` update/s per client; a stalled client (no reads for 30 s) is dropped without blocking others.**
**Wave** 4 · **Depends** I1–I5, C1, C3 · **Model** sonnet · **Owns** `scripts/perf.sh`, `scripts/shim-latency.sh`, `scripts/lib/perf.py`, `scripts/tests/test-perf-lib.sh`, `docs/qa/perf-report.md`, `docs/qa/perf/**`.

**Interfaces — Produces:** `perf.py` subcommands `percentile <p> <numbers…>`, `budget <metric> <value>` (prints `PASS|FAIL <metric> <value> <limit>`, exit 1 on FAIL). Budgets (index Global Constraints): idle CPU < 3 % of one core, total RSS < 300 MB, hook p95 < 30 ms up / < 50 ms down, statusline overhead < 40 ms, `system` ≤ 1 update/s and no update when the rounded values did not change.

- [ ] **Step 1: Failing tests** `scripts/tests/test-perf-lib.sh`: `percentile 95` of 1..100 prints `95`; `percentile 50` of `10 20 30 40` prints `25`; `budget idle_cpu_pct 2.9` → `PASS`, exit 0; `budget idle_cpu_pct 3.1` → `FAIL`, exit 1; `budget rss_mb 300` → FAIL (strict `<`). **Run** → FAIL. Implement. **Run** → PASS.
- [ ] **Step 2: `perf.sh`** (`ledge_start --as-dev`, real services, no mock):
  - Precondition: no other WebKit process (`pgrep -f com.apple.WebKit` empty, else abort naming them). WebKit helpers are not children of the app, so the total is the delta of all `com.apple.WebKit.*` processes.
  - Phase A: 10 min with the window hidden (`orderOut` via the menubar). Phase B: 10 min visible. Every 5 s sample `ps -o %cpu=,rss= -p $LEDGE_PID` plus the WebKit sum; budget on the phase mean CPU and the max RSS.
  - During B record `/api/events` for 5 min with `scripts/lib/perf.py sse-rate`: per-slice events/s, and the count of consecutive `system` events whose `data` is identical (must be 0).
  - On any CPU failure run `sample $LEDGE_PID 5 -file docs/qa/perf/sample-<ts>.txt` and print the top five frames.
- [ ] **Step 3: `shim-latency.sh`** (200 runs each, `ledge-hook SessionStart < contracts/fixtures/hooks/SessionStart.json`):
  - App up → p95 < 30 ms; socket file missing → p95 < 50 ms; stale socket file (bound by `python3` then closed) → p95 < 50 ms.
  - Accept-but-never-answer listener → exit 0, empty stdout, within the shim timeout.
  - Timing is wall time around spawn minus the p95 of `/usr/bin/true` measured the same way (the baseline is printed).
  - Statusline: wrapper vs the S3 original on `statusline-stdin.json`, 100 runs, `p95(wrapper) − p95(original) < 40 ms`, up and down.
- [ ] **Step 4: Run** `scripts/perf.sh && scripts/shim-latency.sh` (≈ 25 min) → `docs/qa/perf-report.md` with each metric, value, limit, PASS/FAIL. Each FAIL becomes `BLOCKED <service/slice>` naming the offender from the `sample` output or the slice rate table. Commit `test(perf): budgets and report`.

**Acceptance:** all budgets PASS or each failure has a BLOCKED note and an issue owner; report committed.
**Review Focus pins:** 1 (down-path latency bound).

---

## Q4 — Packaging, install, uninstall, release gate
**Wave** 4 · **Depends** Q1, Q2, Q3 passing · **Model** haiku → orchestrator gate (escalate to sonnet after two failed haiku attempts) · **Owns** `scripts/{build-app,install,uninstall,release-gate}.sh` (finalize `build-app.sh` from T0.1), `scripts/tests/test-install.sh`, `Sources/LedgeApp/CLI.swift` (extends I1's file), `Tests/LedgeAppTests/CLITests.swift`, `Sources/LedgeApp/main.swift` (one dispatch line to `CLI.run` before UI start), `ui/src/screens/settings/FirstRunGuide.tsx` + test and one import line in `ui/src/screens/settings/index.tsx`, `docs/qa/release-checklist.md`.

**Interfaces — Produces:** `CLI.run(args: [String], env: [String:String], installer: Installing) async -> Int32` (0 ok, 1 failure, 64 usage); flags `--uninstall-hooks [--config-dir <dir>]` (default `$CLAUDE_CONFIG_DIR` else `~/.claude`) and `--print-paths`. Scripts take `--dest <dir>` (default `/Applications`) and `--home <dir>` (default `$HOME`) so tests never touch the real locations. `build-app.sh` signs with `--options runtime --entitlements Resources/Ledge.entitlements`, stamps `CFBundleVersion` from `LEDGE_BUILD_NUMBER` (default `git rev-list --count HEAD`), prints `codesign -d -r-` (designated requirement).

- [ ] **Step 1: Failing tests.**
  - `CLITests.testUninstallHooksRestoresFixture`: temp dir with a fixture `settings.json` in fake-installed state → afterwards `canonicalJSON` equals the original fixture.
  - `testUninstallHooksIdempotentWhenNothingInstalled` (exit 0, file untouched); `testUnknownFlagExits64`; `testUninstallFailureExits1`.
  - `scripts/tests/test-install.sh` (temp `--dest`/`--home`): install → `Ledge.app` present, `~/.ledge/bin/ledge-hook` and `ledge-statusline` executable.
  - Uninstall with a fake `Ledge` binary exiting 1 → `~/.ledge` is **kept** (shims must not vanish while hooks may remain) and the exit is non-zero.
  - Uninstall with the real flag → `~/.ledge` removed; app-support removal only after `--yes` or an interactive `y`.
  - `FirstRunGuide.test.tsx`: `testApplyNeverCalledBeforeDiffShownAndConfirmed` (mock API: no `claude.install.apply` until `claude.install.preview` rendered and the "I reviewed the diff" box ticked); `testStepsInOrder` (permissions, preview, install, verify).
  - **Run** → FAIL.
- [ ] **Step 2: Implement** CLI, scripts (`install.sh` uses `ditto`; `uninstall.sh` calls `<dest>/Ledge.app/Contents/MacOS/Ledge --uninstall-hooks` first and aborts on failure), the guide component. **Run** `swift test --filter CLITests && scripts/tests/test-install.sh && npm --prefix ui test` → PASS. Commit `feat(release): packaging, install/uninstall scripts, cli, first-run guide`.
- [ ] **Step 3: `scripts/release-gate.sh`** exits non-zero unless: `swift build && swift test`, `npm --prefix ui test && npm --prefix ui run build`, `npm run contract:check`, `docs/qa/visual-report.md` has no `FAIL`, `docs/qa/security-report.md` has no open Critical/High, `docs/qa/perf-report.md` has no `FAIL`, `docs/qa/e2e-claude-report.md` shows `10/10`.
- [ ] **Step 4: Release checklist** `docs/qa/release-checklist.md`, executed by the orchestrator in this order:
  1. `scripts/build-app.sh` → note `codesign -d -r-` output and the `permissions` slice (human grants once).
  2. Run the app, confirm slices. Rebuild after a trivial change (`LEDGE_BUILD_NUMBER=$(date +%s) scripts/build-app.sh`): the designated requirement string is identical and the `permissions` slice is unchanged (TCC grants survive); if either differs, stop (S4 decision reopens).
  3. **Copy first:** `scripts/install.sh --dest $TMP/Applications --home $TMP/home`; copy the real `~/.claude/settings.json` (read-only) to `$TMP/claude/`; start the app with `CLAUDE_CONFIG_DIR=$TMP/claude`, preview and apply from the Settings screen; `cmp` the backup (`backupPath` from the apply result) with the copied original (byte-identical); settings now hold seven hook events and the Ledge `statusLine`; run uninstall → `jq -S .` of the file equals `jq -S .` of the original.
  4. `scripts/release-gate.sh` green.
  5. **HUMAN GATE (real install):** the user opens Settings, reads the diff and clicks Install; then in a new terminal runs `claude` and confirms the card appears in Ledge within 2 s of the first prompt; rollback = `/Applications/Ledge.app/Contents/MacOS/Ledge --uninstall-hooks`, and after it the user diffs `~/.claude/settings.json` against the pre-install backup.
  6. Uninstall the real install once (`scripts/uninstall.sh`), verify the settings file is semantically identical to the original, then reinstall if desired.

**Acceptance:** steps 1–4 green on this Mac; step 5 recorded by the user in the checklist file with date and result.
**Review Focus pins:** 1 and 5 (uninstall leaves no dangling hook command; first-run never installs silently).

---

## Q5 — README and runbooks

> **AMENDED — add `docs/runbooks/ipad-setup.md`: switching modes, pairing by QR/code, Add to Home Screen, iPad Auto-Lock/Guided Access tips, enabling HTTPS with `tailscale cert` or mkcert, revoking a device, firewall prompt, and what the iPad can never do (settings, hooks install, pairing).**
**Wave** 4 · **Depends** Q4 · **Agent** gem-documentation-writer · **Owns** `README.md`, `docs/runbooks/{reset-permissions,hooks-stuck,rotate-token}.md`, `scripts/check-docs.sh`.

**Interfaces — Consumes:** Q4 scripts and flags, the permission kinds and Privacy pane names from I1, `docs/spikes/S1-*` fall-back behaviour. **Content requirements:**
- `README.md`: what Ledge is (one paragraph, local only, no telemetry, Open-Meteo is the only network call), requirements (macOS 15+, arm64, Xcode 27.2 / Swift 6.4, node ≥ 22), build (`scripts/make-dev-cert.sh`, `scripts/build-app.sh`), first run, a permissions table `permission | used for | Settings pane | what you lose without it` covering all eight kinds, connect/disconnect Claude (Settings screen, diff preview, `--uninstall-hooks`), troubleshooting table.
- `reset-permissions.md`: `tccutil reset Calendar|Reminders|Accessibility|ScreenCapture|AppleEvents|Microphone|SpeechRecognition dev.ledge.app`; Location is reset in System Settings (Location Services toggle), not by `tccutil`; says `AppleEvents` resets all Automation targets for the app; relaunch after reset.
- `hooks-stuck.md`: symptom (Claude waits on a permission prompt), step 1 quit Ledge (shims fall back to the terminal), step 2 `/Applications/Ledge.app/Contents/MacOS/Ledge --uninstall-hooks`, step 3 manual restore from the backup path with `cp` and a `jq -S` comparison, how to read `approvalTimeoutSec`.
- `rotate-token.md`: quit Ledge, delete the token file (path from `Ledge --print-paths`), relaunch, reopen via the window (fragment flow); old cookies stop working; hooks are unaffected because the socket needs no token.

- [ ] **Step 1: Failing check** `scripts/check-docs.sh`: every relative Markdown link resolves; every `tccutil reset <service>` line in `docs/runbooks/reset-permissions.md` runs with a throwaway bundle id (`dev.ledge.app.docs-check`) and exits 0; each of the eight permission kinds appears in the README table; each documented script path exists and is executable; no `TBD`. **Run** → FAIL (docs missing).
- [ ] **Step 2: Write the docs; Run** `scripts/check-docs.sh` → PASS. Commit `docs: readme and runbooks`.

**Acceptance:** `scripts/check-docs.sh` exits 0; a reader can build and reach the Settings screen using only the README.

---

## Release gate checklist (index §8 → proof)

| Definition-of-done line | Proof (task / test / script) |
|---|---|
| All P0 rows of §1.4 work against live data on this Mac | Home/system widgets, Quit process, Servers, Repos: I2 `verify-system.sh`, `verify-dev.sh`; Claude ring, cards, Review/Allow/Deny: I3 scenarios 1, 2, 8; Up next/Join, Schedule/Tasks, Keep awake, Volume: I4 `e2e-mac.sh`; Dock launcher: N3 tests + I4 TextEdit launch; Display off/Sleep: N2 fake-runner tests (live click not run in W4, see gap 9); Clock/timer, Settings screen: U5/U10 tests + Q1 states; all 25 slices present: I1 `e2e-snapshot.sh` |
| Every slice has loading/denied/unavailable states | T0.2 fixtures (`ok` + one non-ok per slice), U8 permission-state UI tests, I1 denied-not-blank assertions, Q1 `denied` scenario capture |
| Review Focus 1: app down never blocks Claude | C1, C2 tests; I3 scenario 7; Q2 S-14; Q3 down-path latency |
| Review Focus 2: stale click | C2, U3 tests; I3 scenario 4; Q2 S-01 |
| Review Focus 3: out-of-order events, dead sessions | C2, C6 tests; I3 scenario 6 |
| Review Focus 4: injection target | C5 tests; I3 scenario 9; Q2 S-04 |
| Review Focus 5: denied TCC, never blank | I1 snapshot test and service audit, N1–N6, U8, I4 live stop-with-message, I5 no-data notifications |
| `build-app.sh` produces a signed `Ledge.app`; TCC grants survive a rebuild | S4 decision; Q4 release-checklist step 2 (designated requirement identical, `permissions` unchanged); `codesign --verify --deep --strict` |
| Hooks install, run and uninstall cleanly on a copy of the real settings | C4 tests; I3 `e2e-installer-dryrun.sh`; Q4 `CLITests` and checklist step 3 (backup `cmp` byte-identical; `jq -S` equal after uninstall); Q2 S-06 |
| Budgets measured | Q3 `perf.sh`, `shim-latency.sh`, `docs/qa/perf-report.md` |
| Quality gates beyond §8 | Q1 visual report, Q2 security report, `scripts/release-gate.sh` aggregates all |

## Contract gaps found

1. **Design canvas size.** Index §Constraints says logical design size 1180×820 and the bezel is not ported, but the wireframe `#pad` is `width:1180px` with `box-sizing:border-box` and a 14 px border, so its drawable area is 1152×792 and the `left:100px; bottom:92px` geometry is relative to that. Q1 compares the 1152×792 padding box and fails with `size mismatch` against any other Ledge stage size. U1 must either use 1152×792 as the design canvas or restate the geometry. It also needs a stable stage selector.
2. **`modes` has two writers.** B7 publishes the whole `modes` slice; I4 `ModesService` must set `active` in the same slice. A B7 republish after a preset edit would clobber `active`. I4 merges from the current slice and a test pins it, but the real fix (B7 preserves `active`, or `active` moves to its own field or action) needs the contract-change protocol.
3. **Settings-screen visibility is not in the contract.** `appinfo.connectedClients` is a count; there is no field or action saying a client shows the Settings screen. I1 polls every 5 s while `connectedClients > 0` (cheap, non-prompting queries) instead of "only while Settings is visible". Proposal: `ui.setScreen {screen}` action or an `X-Ledge-Screen` header on the SSE request.
4. **No SSE client count in `Hub`/`Routes`.** `connectedClients` needs it; I1 adds `ClientTracker` and two call lines in `SSE.swift` (additive; §3.4 signatures unchanged). Orchestrator should accept this as an addendum to T0.3.
5. **Net interface filter ambiguity.** Index §1.2 says "up, non-loopback interfaces (`en*`, `utun*` excluded by default)", which contradicts physical NICs being `en*`. I2 assumes `en*` is included and `utun*`/`awdl*`/`bridge*`/`lo*` are excluded; B1 must confirm or the ±25 % check fails.
6. **Disk free semantics.** B1's `volumeAvailableCapacityForImportantUsage` includes purgeable space, so the plan's "±1 GB vs `df -k /`" cannot hold; I2 uses a one-sided bound and prints the delta. Contract text for `system.disk.freeBytes` should name the definition.
7. **Action body limit.** `canvas.save` carries up to ~13.4 MB base64; T0.3's server has no stated body limit. I4 sets 16 MB in `Routes.swift` (permitted frozen edit) with tests.
8. **`CLI.swift` ordering.** Q4 owned `CLI.swift`, but I1's harness needs `--print-paths` earlier (to find the token under `LEDGE_HOME`, whose layout T0.3 does not fix). I1 creates the file; Q4 extends it.
9. **Notification and Display-off live coverage.** `permissions` has no `notifications` kind, so Settings cannot show or request Notification authorization (I5 requests it on first launch and handles denial silently). `display.sleep`/`power.sleep` are not exercised live by any W4 script (they would blank or sleep the Mac mid-run); proof is N2's fake-runner tests plus an optional human click.
10. **LAN mode (only if I6 is built).** The Auth rule `Host == 127.0.0.1:<port>` and `Origin` equality forbid LAN access, and `settings.json` has no `lanMode`; I6 needs a contract change before starting.
11. **Webview state hooks.** Q1 drives Ledge by accessible names (nav `aria-label`, "Review request", mini-player bar, ✎ button) because no test hook is specified. U-tasks must keep those names identical to the wireframe, or U1 should expose a mock-only hook.

## Resolutions (orchestrator, applied to index and tracks)

1. **Design size:** 1152×792 (interior of `#pad`), stage selector `[data-stage]`; U1's `fitScale` defaults updated. Q1 compares like with like.
2. **`modes` single writer:** B7 is the only publisher; I4 calls the internal action `modes.setActive{id?}`. Drop I4's "merge from the current slice" logic; keep the test that a presets edit preserves `active`.
3. **Settings-visible signal:** not added; permission polling every 5 s while `Hub.connectedClients > 0` (index §3.7).
4. **Client count:** `Hub.connectedClients` now belongs to T0.3 (index §3.4). I1 does **not** add a `ClientTracker`; it consumes the property.
5. **Net filter:** `en*` included; `lo*/awdl*/llw*/utun*/bridge*` excluded (index §1.2). B1 implements exactly this.
6. **Disk:** `freeBytes` is "important usage" capacity (≥ `df`); I2's one-sided bound stands.
7. **Body limit:** 16 MB set once in T0.3 (index §3.7); I4 no longer edits `Routes.swift` for it (keeps its 17 MB → 413 test against the server).
8. **`CLI.swift`:** created by I1 (`--print-paths`), extended by Q4 (`--uninstall-hooks`).
9. **`notifications` permission kind:** added to the contract; I1 queries `UNUserNotificationCenter.getNotificationSettings`; I5 requests authorization on first launch. `display.sleep`/`power.sleep` stay unit-tested only.
10. **LAN mode:** requires a contract change first (index §3.7); I6 starts only after the CHANGE note is merged.
11. **UI hooks:** Global Constraints now require wireframe accessible names, `data-stage`, and `data-screen` (index). Q1 drives the UI with these.
12. **Shared display picker:** `DisplayChooser`/`ScreenInfo` now live in `LedgeCore` (T0.3, index §3.4). I5 consumes them instead of defining its own `DisplayChooser`; keep I5's tests but point them at the shared type.
