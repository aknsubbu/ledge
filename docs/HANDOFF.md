# Ledge handoff (updated 2026-12-06)

For the December 9 hands-on session, start with the [Wednesday test plan](qa/wednesday-test-plan.md).

## What this is
Ledge is a native macOS "command centre" app built from the wireframe `docs/design/command-centre-v5.html`.
One signed Swift app (AppKit + WKWebView) with embedded Hummingbird servers and a Vite + React 19 + TS UI.
It shows system stats, Claude Code and Codex sessions, usage limits and approvals, and runs in a Mac window or iPad Safari over the LAN.

- Plan index: `docs/superpowers/plans/2026-11-26-ledge-mac-app.md`
- Track files: `docs/superpowers/plans/2026-11-26-ledge/` (W0 to W5, `KICKOFF-PROMPTS.md`)
- Spike findings: `docs/spikes/` (S1 to S5, P2, P3 done and applied to the plan). P1 and P4 were run on 2026-12-01 and are partial. Read `docs/spikes/P1-P4-run-analysis.md` before L1–L3 or I5. Do not rerun the rows that file marks as answered.
- Contract: JSON Schema in `contracts/`, tag `contract-v1` (frozen: 25 slices, 51 actions). One action has been added since, `clipboard.copyImage` for the canvas, so there are now 52.

## Apple-style widgets (December 10, branch `feat/apple-widgets`)
The UI was restyled to look like iOS Home Screen widgets, with a weather forecast. Spec: `docs/superpowers/specs/2026-12-09-apple-widgets-design.md`. Plan: `docs/superpowers/plans/2026-12-09-apple-widgets.md`.

- The visual reference is now `docs/design/apple-widgets/mockups.html`, not the wireframe. The 2% pixel gate against the wireframe (Q1) is retired.
- The weather slice moved past `contract-v1`: it now carries hourly and daily forecasts, sunrise, sunset and the city's UTC offset. All new fields are optional. The rest of the contract is unchanged.
- `.night` styles exist but nothing turns night mode on. (Since December 25 `ui/src/lib/night` turns it on from sunset to sunrise.)
- Verified on the branch: `swift test --no-parallel` (821 tests), `npm --prefix ui test` (405 tests), UI build, `contract:check`, `contract:selftest`. Screens were checked in a headless browser against the mock server, not yet in the real app.
- The server network tests fail intermittently when run in parallel on a busy Mac, on `main` too. Use `--no-parallel`.

## Fixes from hands-on use (December 10, same branch)
- Screen capture: asks for Screen Recording and shows why it was refused. Settings → Permissions offers "Open Settings".
- Music not shown: the AppleScript fallback never compiled (`st` is a reserved word), and one failed adapter self-test disabled the adapter until relaunch. The self-test is now retried five times. `testPlayerScriptsCompile` compiles the scripts for real.
- Album art stuck after a song change: artwork is published about 0.3 s after the title. A miss is now retried for a few seconds.
- The AppleScript media poll (main thread, every second) rests while the adapter has a song.
- Pop-up messages stay longer the longer they are (they all vanished after 1.3 s). Taps pass through them. A screen grab that fails to load now says so. The page title is "Ledge", not "ui".
- Accessibility was never requested, so Ledge might not be listed in System Settings. "Open Settings" for Accessibility or Screen Recording now asks first.
- While charging, the battery widget now says "to full" instead of "left".
- An iPad page left open across a Ledge restart could keep the old album art: the artwork version restarted at 1. It is now derived from the image itself.
- Flaky tests, both explained. The server tests could crash or fail at random because the test HTTP client closed its socket twice and the second close hit a server socket. The hook's 250 ms test was also timing macOS's one-off check of a newly built program.

## Codex live sessions (December 17)

1. Install the updated app and its matching `ledge-hook` helper. Open **Settings → AI tools → Codex → Connect**, review the diff, and select **Apply**. An older installation with only `PermissionRequest` also offers Connect. It keeps the approval hook and adds seven activity hooks.
2. Open [`/hooks` in Codex](https://developers.openai.com/codex/hooks/) to review and trust the new or changed Ledge hooks. Start a new session with Ledge running. Only events received while Ledge runs appear on the dashboard.
3. Open **AI → Live sessions**. Check that submitting a prompt changes the card to Working, a pending permission shows Review request, and finishing the turn shows Done. Interrupt returns to Idle. SessionEnd removes the card. If Codex exits without that event, Ledge removes the card after six hours of silence.

Cards show project, branch and model when available, elapsed time, last activity and a short tool or command summary. Paired devices can see that summary. Prompt text, tool output and assistant messages stay off the card. Only Claude sessions support sending text or images and interrupting from Ledge.

To preview without a Codex login, run `npm --prefix ui run build` and `npm run dev:mock -- --scenario=codex`. The Swift test `codexHooksPublishLiveSessions` runs the planned commands against a temporary Ledge socket.

## Other coding agents (December 11)

Ledge shows plan usage for Codex, Antigravity, Copilot and Grok next to Claude, and can approve their permission requests.
Design: `docs/superpowers/specs/2026-12-10-multi-agent-usage-approvals-design.md`. Plan: `docs/superpowers/plans/2026-12-11-multi-agent-usage-approvals.md`.

- Turn a tool on in Settings > AI tools: Connect, review the diff, Apply.
- Only an Allow tap produces "allow", except for Grok's list of read-only tools. With Ledge closed, Codex, Copilot and Antigravity ask in the terminal; Grok's other commands are blocked.
- Usage is read every 5 minutes by running each installed tool. `LEDGE_USAGE_POLL=0` turns this off; tests that start the usage service must set it.

**Not yet tried against the real tools.** No hook has been installed and no live approval has run. Do the checks in Task 8, step 4 of the plan, one tool at a time. Config paths and tool names come from each tool's documentation. If every real Grok request is denied, look first at the duplicate-key rejection in `Sources/LedgeShimCore/HookEnvelope.swift`.

Known gaps:
- Disconnect leaves an empty `ledge.json` behind for Copilot and Grok.
- After changing the approval timeout in Settings, press Connect again for each tool. Until then the hook still gives up after the old time.
- Grok reported 51% used while refusing work for a usage limit, so its figure can read low.
- Found in review and left alone:
  - The hook trusts whatever answers on the socket named by `LEDGE_HOME` or `HOME`, so a program already running as the owner could fake an Allow. The Claude hook has always worked this way.
  - Claude's own approval path (unchanged here) does not reject repeated JSON keys, and its Bash popup shows the command but not options such as `run_in_background`. Worth a task of its own.
  - A paired tablet shows only the last part of the working folder, so two folders with one name look alike. Showing full paths would send more to the device.
  - A number too large for 64 bits can display rounded. Very large config files make the diff use a lot of memory. A tool installed only through a version manager's `PATH` gets no usage row.
- The usage readers have only run against fake programs, including the process launcher in `Sources/LedgeClaude/AgentUsage/AgentUsageReading.swift`. Check the numbers on the AI screen against each tool's own the first time.

## Branch and gate state
`main` has tags `skeleton` and `contract-v1`. The December 6 verification passed these gates:
- `swift test` including 20 app tests and the process-runner shutdown regression
- `npm --prefix ui test -- --run` (336 tests, 54 files) and `npm --prefix ui run build`
- `npm run contract:check`
- The isolated signed headless snapshot gate returned all 25 slices with zero error states. Calendar and Reminders can report `unavailable` before the first permission request. Unconfigured Focus reports `supported: false`.
Run UI tests through `npm --prefix ui test`, not `npx vitest` from the repo root (wrong environment).

## Done and merged to `main`
T0.1 to T0.4, B1 to B7 (and B7-fix), C1 to C7, N1 to N6, L1, U1 to U10. Also the spikes S1 to S5, P2 and P3.

Merged by the other agent since the last handoff (all gates re-run and green by me afterwards): U10 (settings screen), C5 (terminal bridge), C7 (managed sessions via `claude --bg`), N3 (windows map/snap and app launcher), N5 (media service with adapter and AppleScript providers). Afterwards (2026-12-02) the same agent also merged N4 (capture, OCR, clipboard history, camera indicator), N6 (focus via Shortcuts, dictation) and L1 (LAN service: listener lifecycle, pairing, device auth, scopes, redaction). All gates re-run green by me on 2026-12-04. Frozen-file notes: L1 changed `Sources/LedgeServer/ListenerRegistry.swift` (a T0.3 file) to support `spec.tls` via HummingbirdTLS, documented in `docs/spikes/CHANGE-L1.md`; `Package.swift` and `contracts/` were not changed. Earlier check: no frozen files were touched (checked with `git diff --stat` on `Package.swift`, `contracts/`, `Sources/LedgeApp`).

## Remaining work
| Task | State |
|---|---|
| L2 (iPad settings and pairing UI) | Merged. Physical iPad verification remains with I6. |
| L3 (PWA client) | Uses native Screen Wake Lock over HTTPS. HTTP shows iPad Auto-Lock guidance. Media playback can switch Bluetooth audio to the iPad, so it is never used to keep the screen on. Physical iPad Auto-Lock verification is pending. P4 still gates automatic SSE resume and any bearer fallback. |
| I1 (app foundation) | Merged. The start audit covered all 30 services, including substituted failure-path adapters where available. An exhaustive per-service fault audit remains open. |
| I2 (system and Dev verification) | Harness and parser checks merged. All 11 live System comparisons passed. The December 6 Dev rerun passed after correcting the `top` sampling window and handling foreign-owned PIDs with restricted task metrics. See the [system verification report](qa/system-verify.md). |
| I3 (Claude ingest and live harness) | Shared ingest wiring and fixture harness merged. Two in-process tests, seven socket-backed fixture scenarios, and the fixture installer preview passed. Owner-run Claude checks and a real driver remain open. See [I3 report](qa/e2e-claude-report.md). |
| I4 (Modes, Canvas, and Mac checks) | Product and test harness merged. The seven interactive Mac checks are pending. Modes apply the inbound request's authorization to each preset action. An OS driver that ignores cancellation can finish a timed-out operation. |
| I5 (Mac app chrome) | Window, mode, status menu, hotkey, notifications and login controls merged. Seven Chrome tests passed. Sidecar fullscreen, reattach, and system integrations still need the [owner checklist](qa/i5-manual-checklist.md). |
| I6 (iPad end-to-end) | Open. Requires L3 completion, I5, and live Claude ingest for the LAN approval scenario. |
| Q1 (visual QA) | All nine desktop captures were scored. Each exceeded the 2% target. Screen owners and evidence are in the report. Paired-LAN captures remain open. See [visual report](qa/visual-report.md). |
| Q2 (defensive security QA) | SSE queue bounded with overflow and write-deadline regression coverage. Socket-backed server policy tests, pairing QR, signed app verification, isolated Claude privacy check, dependency audits, and default and weather-enabled network checks passed. Remaining checks are tracked in the [security report](qa/security-report.md). |
| Q3 (performance QA) | Signed release shim timings and headless CPU, RSS and single-client SSE budgets passed. A stalled paired fixture was dropped while two other clients continued. Visible WebKit measurements and paired-client RSS and update rates remain open. See [performance report](qa/perf-report.md). |
| Q4 (packaging and release) | Packaging scripts, uninstall CLI, first-run guide and fail-closed gate are on main. Temporary install/uninstall and diff confirmation passed. Full release acceptance and real hook installation remain open. See the [release checklist](qa/release-checklist.md). |
| Q5 (user docs) | Open after Q4. Write the root README and the permissions, stuck-hook, and token-rotation runbooks. |

Dependency order is in `KICKOFF-PROMPTS.md` section 1 (rounds R7 to R11).

### W4 integration

I3 and I5 implementation and Q1–Q3 QA preparation merged into
`main` at `07327b7`. The reviewed tree passed `swift test --no-parallel`,
all 335 UI tests, the UI build, contract validation, and the Claude
fixture harness with a temporary signed app. A concurrent Swift rerun
ended early in the LAN test target. The serial run included the LAN
tests and the pairing QR test. The fixture approval test now waits for
the actual published state. No real settings, hooks, or permissions
were used. W4 manual and release checks remain open.

## Human-only steps (agents must not do these)
- **P1 remainder:** fullscreen disconnect, abrupt drop, and `--reattach` (`spikes/P1/RUNBOOK.md` sections 3–4). The pointer and windowed-disconnect rows are done.
- **P4 remainder:** `.local` Host in `server.log`, 60 s lock, 60 s background, Home Screen cookie, keep-awake to the end, firewall probe (`spikes/p4/RUNBOOK.md`). Wake Lock on HTTP and Pencil pressure are done.
- **Q4:** installing the hooks into the real `~/.claude/settings.json`.
- **Q7 (optional):** `bash spikes/S3/user_statusline.sh` reads the real settings file read-only and needs the user's explicit say-so.

## How tasks were run (reuse this)
- Dispatch recipe and the task preamble are in `KICKOFF-PROMPTS.md`. Each task gets a worktree and branch `task/<ID>`, and edits only its "Owns" paths. The harness sometimes names the worktree branch itself, so create `task/<ID>` from HEAD if needed.
- Merge each finished task with `git merge --no-ff task/<ID>` into `main`, then run all the gates above. Commit messages end with the attribution line the harness gives.
- Keep at most 3 agents running. Five or six at once exhausted the user's 5-hour usage limit more than once.
- A usage-limit failure leaves the agent's work saved. Resume with SendMessage to the agent id, or restart if no commits exist.
- Automated security reviews run after commits. Several findings were real and were fixed (see below). Treat each as input to verify, not as an order.

## Hard rules
- Never read or write the real `~/.claude`, `~/.ledge` or `~/Library/Application Support/Ledge`. Tests use temp dirs and `LEDGE_HOME`.
- Never install a hook. Never lock the screen or run the user's Shortcuts. Never send keystrokes or `do script` to a real Terminal in tests.
- Do not touch frozen files (`Composition.swift`, `Routes.swift`, `ui/src/widgets/registry.ts`, `ui/src/screens/index.ts`, `Package.swift`, anything under `contracts/`) except where the plan allows.
- `ls` is aliased on this machine; use `command ls`.

## Decisions and findings worth knowing
- Stack and UI-mode decisions: both a Mac window (including Sidecar fullscreen) and iPad Safari/PWA, switchable live with `settings.ui.mode` = window | network | both.
- Claude approvals: a PermissionRequest hook is held while the dialog shows. A timeout or error never produces `allow` (fail closed). Answers given in the terminal are inferred (`resolvedElsewhere`). A deny with `interrupt:true` fires no Stop event, so Ledge sets the session idle itself.
- Usage limits come from the statusline `rate_limits` (appear about 5 s into a session; windows can be missing). Show last-known with an "as of" time, never 0%.
- Usage polling (owner decision 2026-12-08): `UsagePoller` runs `claude -p "/usage" --strict-mcp-config --mcp-config '{"mcpServers":{}}' --setting-sources project --no-session-persistence` every 30 s (about 0.7 s and little CPU; an unrestricted run is 9 s and ~24 CPU-s) and parses the two headline lines, so limits stay current for Claude sessions Ledge does not control. Claude Code does its own sign-in: Ledge reads no Keychain item and calls no endpoint. It backs off on failures, and while a probe is fresh the statusline numbers do not overwrite it. Env: `LEDGE_USAGE_POLL=0` off (set by the e2e harness), `LEDGE_CLAUDE_BIN`, `LEDGE_USAGE_CLAUDE_HOME` (`default` = probe with the normal login while the app runs with a throwaway `CLAUDE_CONFIG_DIR`). English output only. The slice still reports `source: statusline` because `UsageSource` is in the frozen contracts. A window with no readable reset time is omitted, never 0%.
- Terminal injection (S2): match the Terminal tab by exact tty, send text then a bare Enter after 0.5 s, cap prompts at 600 bytes, interrupt is Ctrl-C only while `working`, never inject while an approval is pending.
- Signing (S4): the self-signed "Ledge Dev Local" identity keeps Calendar, Reminders and Microphone grants across rebuilds.
- Security fixes made after review:
  - Repo scanner (`Sources/LedgeSystem/RepoService.swift`): status calls neutralise repo-local git config, ignore submodules, and skip repos whose own config defines filter or include entries.
  - Approval summaries (`Sources/LedgeClaude/ToolSummarizer.swift`): full detail with a TRUNCATED marker, symlink and dangling-symlink warnings, per-tool path key, all input fields shown, control and bidi characters replaced. The UI modal (`ui/src/components/approval/ApprovalModal.tsx`) shows the detail and a warning.
  - Installer temp files are created owner-only before writing.
- Review notes on the work merged by the other agent (I checked these, not every line):
  - C5 (`Sources/LedgeClaude/TerminalService.swift`, `TerminalDrivers.swift`) follows the S2 rules: exact-tty match with `/dev/ttys` validation, text then 0.5 s then bare Enter, never injects while the session is `needsYou`, busy `working` sessions need `force`. Its unit tests use fakes; the one test that touches a real Terminal needs both `LEDGE_LIVE_TESTS=1` and `LEDGE_LIVE_TERMINAL=1` plus `LEDGE_LIVE_TTY`. Do not set these without asking the user.
  - C5 also added a tmux driver and a clipboard fallback. The S2 spike concluded tmux is not needed (decision D7), so these are extra surface; keep them only if the plan's C5 text asks for them, otherwise they are candidates to remove or leave disabled by default.
  - The plan checkboxes (`- [ ]`) in the track files were not ticked for any finished task; do not infer state from them. Use `git log` and the lists in this file.
- Uncommitted-at-the-time work from other agents: N4 was uncommitted in a Gemini worktree on 2026-12-01 and was merged on 2026-12-02; check `git worktree list` for other leftovers before starting anything, since a Gemini process may still be running on this Mac (`ps aux | grep -i gemini`).
- The old N4 worktree (`subagent-N4-...-a0236153`, branch `task/N4`) still holds 12 uncommitted files from the first, abandoned N4 attempt. The merged N4 came from a different branch (`subagent-N4-...-e3f0aef1`). Those 12 files are stale; do not merge or copy them.
- Cleanup needed: the other agent's worktrees live outside the repo at `~/.gemini/antigravity/worktrees/afffec08-.../subagent-*` (branches `task/C5`, `task/C7`, `task/N3`, `task/N4`, `task/N5`) plus branches named `subagent-*`. All merged work is on `main`; once nobody needs them, `git worktree remove` them and delete the `subagent-*` and `worktree-agent-*` branches. My own worktrees under `.claude/worktrees/` are also merged and can be removed.
- Known gaps and loose ends:
  - Allow stays enabled for a truncated approval. A stricter option is for the broker to return "no decision" so Claude's native prompt shows.
  - `HookReply` has no `interrupt` field, so deny-and-interrupt works only inside Ledge.
  - `InstallChangeKind` has no "update" kind (stale timeouts are reported as `addHook`).
  - Nothing yet runs the live check that PostToolUse and PostToolUseFailure hooks fire (belongs with Q4).
  - Real battery, audio and power adapters have live tests that are off by default (`LEDGE_LIVE_TESTS=1`); the audio and power ones change real system state, so ask the user first.
  - Q1 desktop mock captures failed visual parity. The visual report identifies the screens and owners.
  - "+ New session" is disabled (no directory source in the spec). Diff, Summary and Commit buttons need default prompt templates from settings.
  - `vitest-canvas-mock` was never added to the UI project; the canvas tests stub the context themselves.
  - The Record button is hidden (no action exists).

## Suggested next steps
1. Check `git status` and `git worktree list` before starting more implementation.
2. Address the desktop parity failures and complete the remaining Q2, I3 and I5 checks.
3. Complete P1 and P4 on the Mac and iPad, then finish L3 and I6. The answered probe rows are recorded in `docs/spikes/P1-P4-run-analysis.md`.
4. Run the seven I4 live Mac checks with the user, finish Q1–Q3 against the integrated app, then do Q4/Q5 in plan order. The user installs real hooks during Q4 after reviewing the diff.
5. Clean up completed worktrees once no one needs them.
