# Ledge: handoff state (updated 2026-12-04 09:50 EST, session closing; all agents stopped)

A fresh agent can pick up from here. Read this first, then the plan index.

## What this is
Ledge is a native macOS "command centre" app built from the wireframe `docs/design/command-centre-v5.html`.
One signed Swift app (AppKit + WKWebView) with embedded Hummingbird servers and a Vite + React 19 + TS UI.
It shows system stats, Claude Code sessions, usage limits and approvals, and runs on a Mac window and/or iPad Safari over the LAN.

- Plan index: `docs/superpowers/plans/2026-11-26-ledge-mac-app.md`
- Track files: `docs/superpowers/plans/2026-11-26-ledge/` (W0 to W5, `KICKOFF-PROMPTS.md`)
- Spike findings: `docs/spikes/` (S1 to S5, P2, P3 done and applied to the plan). P1 and P4 were run on 2026-12-01 and are partial. Read `docs/spikes/P1-P4-run-analysis.md` before L1–L3 or I5. Do not rerun the rows that file marks as answered.
- Contract: JSON Schema in `contracts/`, tag `contract-v1` (frozen: 25 slices, 51 actions)

## Branch and gate state
`main` (HEAD `413eed1`, plus this doc commit) is clean, tags `skeleton` and `contract-v1`. All merged work passed these gates on `main`:
- `swift test` (all suites green on 2026-12-04: 108 system, 51 shim, 120 server, 37 contract, 52 core, plus the claude and mac suites, 209 and 187 tests)
- `npm --prefix ui test -- --run` (292 tests, 43 files) and `npm --prefix ui run build`
- `npm run contract:check`
Run UI tests through `npm --prefix ui test`, not `npx vitest` from the repo root (wrong environment).

## Done and merged to `main`
T0.1 to T0.4, B1 to B7 (and B7-fix), C1 to C7, N1 to N6, L1, U1 to U10. Also the spikes S1 to S5, P2 and P3.

Merged by the other agent since the last handoff (all gates re-run and green by me afterwards): U10 (settings screen), C5 (terminal bridge), C7 (managed sessions via `claude --bg`), N3 (windows map/snap and app launcher), N5 (media service with adapter and AppleScript providers). Afterwards (2026-12-02) the same agent also merged N4 (capture, OCR, clipboard history, camera indicator), N6 (focus via Shortcuts, dictation) and L1 (LAN service: listener lifecycle, pairing, device auth, scopes, redaction). All gates re-run green by me on 2026-12-04. Frozen-file notes: L1 changed `Sources/LedgeServer/ListenerRegistry.swift` (a T0.3 file) to support `spec.tls` via HummingbirdTLS, documented in `docs/spikes/CHANGE-L1.md`; `Package.swift` and `contracts/` were not changed. Earlier check: no frozen files were touched (checked with `git diff --stat` on `Package.swift`, `contracts/`, `Sources/LedgeApp`).

## Not done (13 build tasks)
| Task | State |
|---|---|
| L2 (iPad settings and pairing UI) | Not started. Depends U1, U10, L1 (all merged) and L3's `lib/pwa/{wakeLock,credential}` signatures (mock them). Plan: `W5-ipad-network-access.md`, section L2. |
| L3 (PWA client: Wake Lock, credential, SSE resume) | Not started. Must not lock the SSE reconnect order, the bearer token, or the keep-awake technique until the open P4 rows in `docs/spikes/P1-P4-run-analysis.md` are filled. Wake Lock API is missing on plain HTTP: ship a video fallback and have L2 recommend TLS. |
| I1 to I6 | Not started. All N-tasks are now merged, so I1 can start. I1 is the only task allowed to edit a frozen file (`Composition.swift`, constructor injection). I3 must add `extension ClaudeService: IngestHandling {}` and register the new services (Terminal, ManagedSession, Media, Windows, Launcher, Usage, Reaper, Installer, Repos, Weather, Power, Capture, Clipboard, Camera, Focus, Dictation, LAN). Order: I1, then I2 to I5 in parallel, then Q1 to Q3, then Q4 and Q5. I6 (iPad end-to-end) needs L1 to L3 and I1, I5. I5's display name is `Sidecar Display (AirPlay)` at 1259x918 points, scale 2; place the window when the screen appears; reattach is untested. |
| Q1 to Q5 | Not started. Q4 is the real hook install and must be done by the user with a diff preview. |

Dependency order is in `KICKOFF-PROMPTS.md` section 1 (rounds R7 to R11).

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
  - I3 (composition root) must add `extension ClaudeService: IngestHandling {}`.
  - `InstallChangeKind` has no "update" kind (stale timeouts are reported as `addHook`).
  - Nothing yet runs the live check that PostToolUse and PostToolUseFailure hooks fire (belongs with Q4).
  - Real battery, audio and power adapters have live tests that are off by default (`LEDGE_LIVE_TESTS=1`); the audio and power ones change real system state, so ask the user first.
  - U2, U3 and others have not been driven in a real browser against `scripts/mock-server.mjs`; Q1 is meant to do that.
  - "+ New session" is disabled (no directory source in the spec). Diff, Summary and Commit buttons need default prompt templates from settings.
  - `vitest-canvas-mock` was never added to the UI project; the canvas tests stub the context themselves.
  - The Record button is hidden (no action exists).

## Suggested next steps
1. Check `git status`, `git worktree list` and `ps aux | grep -i gemini` so you do not collide with another agent.
2. Start I1 (needs only merged work), and L3 and L2 in parallel (at most 3 agents). Merge each into `main` and run the gates above.
3. Then I2, I3, I4, I5 (parallel), then Q1 to Q3, then I6 and Q4/Q5. Q4 (real hook install) is the user's, with a diff preview.
4. Human-only leftovers (agents must not do these): the P1 and P4 remainders listed above, and Q4. Do not rerun the P1/P4 rows that `docs/spikes/P1-P4-run-analysis.md` marks as answered.
5. Do the cleanup noted above when the build is done.
