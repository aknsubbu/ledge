# S1: PermissionRequest behaviour

Date: 2026-11-26. Claude Code 2.1.332, macOS 27, Sonnet 5.5, Claude Pro. Spike code: `spikes/S1/` (probe, runbook, analyzer), raw evidence: `spikes/S1/out/` (gitignored), analyzer output: `docs/spikes/S1-analysis-output.md`, scrubbed payload fixtures: `docs/spikes/S1-fixtures/`, pty transcripts: `spikes/driver/out/S1-*.log`.

**Run mode.** Nobody sat at a terminal. An agent drove a real interactive `claude --setting-sources project,local` (cwd `spikes/sandbox`, 160x50 pty, env stripped of inherited `CLAUDE*` vars) with `spikes/driver/ptydriver.py` and did the runbook steps itself: Step 0, scenarios B to J, `set-mode.sh`/`obs.sh`/`swap-settings.sh` at the runbook's points, always answering with option 1 (plain Yes). Observations were read from the emulated screen and are tagged `source=agent-pty` in the `OBS-*` files. Three extra scenarios (X1 to X3, not in the runbook) were added because Q1/Q4 left the core long-poll question open. Settings were restored to `default` afterwards.

## Question

1. Does the terminal permission dialog appear while the hook is pending?
2. Mode `none` (exit 0, empty stdout): normal dialog? Anything printed in the transcript?
3. Mode `allow`: tool runs without dialog? `deny` with message: does Claude receive it? Does `interrupt:true` stop the turn?
4. If the user answers in the terminal while the hook is pending, is the probe killed?
5. Does a hook `timeout` shorter than the sleep produce a dialog afterwards?
6. Ancestor chain: is `claude` found by walking `ppid`; `tty` and `TERM_PROGRAM`?
7. Event order with async hooks (inversions?).
8. Exact `Notification` payload at the ~6 s mark.

## Procedure

Sandbox `spikes/sandbox/.claude/settings.json` (project-scoped) hooks `PermissionRequest` (sync, timeout 120; variant `timeout10` for J) and `SessionStart, UserPromptSubmit, PreToolUse, Notification, Stop, SessionEnd` (async) to `spikes/S1/probe.sh`, which logs stdin JSON, the ancestor chain, and traps TERM/HUP/INT/PIPE (`KILLED-*` marker), then acts per `spikes/S1/mode`. `Bash` is in the project `ask` list so every probe prompt raises the dialog (this dialog has only "1. Yes / 2. No" because a rule forces the ask). Prompt every time: `Use Bash to run: date > /tmp/ledge-s1.txt`. Step 0 passed (`*-SessionStart.json` and `*-UserPromptSubmit.json` appeared, so project settings load from `spikes/sandbox`; no fallback sandbox needed).

## Evidence

Timings are relative to prompt submission; the model issues the tool call about 2.5 s later and the hook starts then (`PermissionRequest` at about +2.4 to +3.1 s).

| Scenario | Mode | What the pty showed | Probe fate |
|---|---|---|---|
| B | none | dialog; after Yes the tool ran; no hook text anywhere | exit 0 after 63 ms |
| C | sleep:20, answered at 8.3 s | dialog visible at 3 s, still there at 5 and 7 s; after Yes the tool ran and the turn finished (`Stop` at +9.9 s) while the status line still read `running PermissionRequest hook · Ns` | **not killed**: ran the full 20091 ms, no `KILLED-*` file |
| D | sleep:20, no answer 26 s | dialog stayed at 4, 12, 19, 21.5, 23, 26 s (including after the hook ended at about 22.6 s); Yes at 26 s ran the tool; `Notification` fired 6.0 s after the hook started | exit 0 after 20066 ms, no effect on the dialog |
| E | allow | no dialog; transcript `Allowed by PermissionRequest hook`; tool ran | exit 0 after 63 ms |
| F | deny | no dialog; transcript `Denied by PermissionRequest hook` plus an `Error: LEDGE-S1-DENY-MARKER: ...` line; Claude quoted the marker in its reply; tool did not run | exit 0 after 63 ms |
| G | deny-interrupt | `Bash(...)` then `Interrupted · What should Claude do instead?`; no further assistant text for 10 s; marker text not shown; **no `Stop` event was logged** | exit 0 after 63 ms |
| H | exit1 | normal dialog (+ `Notification` at 6 s); no stderr or hook-error line anywhere; Yes ran the tool | exit 1 after 70 ms |
| I | exit2 | same as H | exit 2 after 63 ms |
| J | sleep:20, settings `timeout:10` | dialog visible at 4, 8, 11, 13, 20, 25.5 s; not auto-denied, not auto-run; Yes at 26 s ran the tool | **TERM at 10016 ms** (`KILLED-TERM`), so the timeout is enforced and the dialog survives it |
| X1 (extra) | sleep:12:allow, no answer | dialog visible 3 to 14 s, then it disappeared on its own, `Allowed by PermissionRequest hook`, tool ran | exit 0 after the full sleep |
| X2 (extra) | sleep:12:deny, no answer | dialog visible, then dismissed at about 14 s, `Denied by PermissionRequest hook`, Claude quoted the marker | same |
| X3 (extra) | sleep:15:deny, Yes at 8.4 s | tool ran; the deny emitted at about 17.5 s (deny-json, probe not killed) had no visible effect: no marker, no denial line, turn already finished | exit 0 after 15097 ms |

Q6 (`*-SessionStart.ancestors.txt`, `.exe.txt`): the probe's parent chain is `probe.sh` (bash) > `claude` (`ps comm=claude`, argv `claude --setting-sources project,local`) > launcher. The real executable path is `~/.local/share/claude/versions/2.1.332`, so the `proc_pidpath` basename is `2.1.332`, not `claude`. `claude` has a real tty (`ttys002` here); the hook's own bash has no controlling terminal in `ps` (printed `??`/`s3`), so the shim must report the tty of the claude ancestor, never its own.

Q7: in every scenario the order was `UserPromptSubmit < PreToolUse < PermissionRequest < Notification(if reached) < Stop`, no inversions. `PreToolUse` and `PermissionRequest` are 1 to 20 ms apart. Scenario G logged no `Stop`.

Q8: `Notification` payload keys: `hook_event_name, message, notification_type, prompt_id, scratchpad_dir` (plus common `session_id, transcript_path, cwd`). `notification_type = "permission_prompt"`, `message = "Claude needs your permission"`, at 6.0 s after the `PermissionRequest` started, whether or not a hook is still pending. It did not fire in C (answered at about 5.9 s) or when the hook decided first (E, F, G, X1, X2).

Correlation: `PreToolUse` carries `tool_use_id`; `PermissionRequest` does **not** (its keys are `session_id, transcript_path, cwd, prompt_id, permission_mode, effort, hook_event_name, tool_name, tool_input, scratchpad_dir`, no `permission_suggestions` in these payloads). The only shared keys are `session_id`, `prompt_id`, `tool_name`, `tool_input`.

Caveat on the auto table: `obs.sh` ran about 0.1 s after the key press in C, before the tool finished, so `docs/spikes/S1-analysis-output.md` prints `tool_ran=no` for C. The file `/tmp/ledge-s1.txt` did appear (15:53:33) and the pty showed the tool completing.

## Answer table

| Q | Answer | Confidence |
|---|---|---|
| 1 Dialog while hook pending | Yes, visible from about 0.5 s after the hook starts, and the user can answer it | CONFIRMED (C, D, J, X1 to X3 screens) |
| 2 `none` | Normal dialog; nothing hook-related printed | CONFIRMED |
| 3a `allow` | No dialog, tool runs, transcript line `Allowed by PermissionRequest hook` | CONFIRMED |
| 3b `deny` | Claude receives the message verbatim (`LEDGE-S1-DENY-MARKER...` quoted in its reply); transcript shows `Error: <message>` and `Denied by PermissionRequest hook` | CONFIRMED |
| 3c `interrupt:true` | Turn stops (`Interrupted · What should Claude do instead?`), no further text, deny message not shown; no `Stop` hook fires | CONFIRMED (10 s of screen plus event log) |
| 4 Killed on terminal answer | **No.** Probe ran to completion; the turn continued past it. | CONFIRMED (no `KILLED-*`, `.end` at 20091 ms, spinner `running PermissionRequest hook` after the answer) |
| 5 `timeout` < sleep | Hook gets SIGTERM at the timeout (10016 ms); the dialog stays up, no auto-deny; user can still answer | CONFIRMED |
| 2c/2d exit 1 / exit 2 | Both fall through to the normal dialog; stderr text is not displayed | CONFIRMED (screen and stream grep) |
| Late hook decision while dialog is up (X1/X2) | `allow`/`deny` returned after N s dismisses the open dialog and applies | CONFIRMED |
| Late hook decision after the user answered (X3) | Ignored, no visible effect | CONFIRMED for deny after Yes; allow after No UNTESTED |
| 6 Ancestor walk | `claude` found by `ps comm`/argv basename; exe basename is `2.1.332` (match comm/argv[0], not the exe basename) | CONFIRMED. tty value and `TERM_PROGRAM=Apple_Terminal`, `TERM_SESSION_ID` are UNCERTAIN here: the parent was the pty launcher and those two env vars were inherited from the agent's shell |
| 7 Order | No inversions | CONFIRMED |
| 8 Notification | `permission_prompt`, 6.0 s after PermissionRequest start, keys above | CONFIRMED |

## Decision

No rule in the plan matches exactly. Chosen:

1. **Keep the long-poll design.** The dialog shows while the hook is pending, and a hook `allow`/`deny` issued while it is up dismisses it (X1/X2), so Ledge can answer from its UI while the user can still answer in the terminal.
2. **Keep fall-through and `approvalTimeoutSec` default 50.** `none`, exit 1, exit 2 and a hook killed by its own `timeout` all fall through to the dialog. The hook `timeout = approvalTimeoutSec + 20` is honoured (TERM at exactly the timeout), so the broker always decides first. No change to D2 or the 25 s fallback.
3. **CHANGE: `resolvedElsewhere` cannot be "connection closed".** The probe is not killed when the user answers in the terminal; the shim stays alive (and the connection open) until its own deadline. C2 needs another resolution signal, and the shim must self-terminate at the deadline (already designed). Proposed: subscribe an async `PostToolUse` (and `PostToolUseFailure`) hook (UNTESTED here, add to the install plan and verify in S-wave), and in addition resolve every pending approval of a session as `resolvedElsewhere` on its next `PreToolUse`, `Stop`, `UserPromptSubmit` or `SessionEnd`. Match PostToolUse to the pending request by `session_id + prompt_id + tool_name + tool_input` (PermissionRequest has no `tool_use_id`; a `PreToolUse` seen 1 to 20 ms earlier with the same four keys supplies the `tool_use_id`). Identical parallel tool calls are an UNCERTAIN edge.
4. **CHANGE: no `Stop` after a deny with `interrupt:true`.** When Ledge itself replies deny+interrupt, it must set the session idle itself rather than wait for `Stop`.
5. A late reply after a terminal answer is harmless (X3), so RF2's stale-click protection is about Ledge's own state, not Claude's.

## Eyeball list for the user

- Run one B/E pass in a real Terminal.app tab to confirm tty (`ttysNNN`) and `TERM_PROGRAM=Apple_Terminal` reach the shim (Q6 values here came from a pty launcher).
- Confirm the dialog text in your own session (the "1. Yes / 2. No" form without "don't ask again" came from the `ask` rule).
- Whether an Esc pressed by the user (not hook-driven) also suppresses `Stop` (S2 territory).
