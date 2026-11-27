# S2: Terminal.app prompt injection

Date: 2026-11-26/27. Claude Code 2.1.332, macOS 27, Terminal.app (the only terminal installed). Spike code: `spikes/S2/` (`run.sh` driver, `inject.sh` and the `*.applescript`/`*.js` helpers, `bisect*.sh`), raw evidence: `spikes/S2/out/` (force-added; `oracle/` holds the hook logs, `screens/` the tab contents, `results.log`, `focus.log`, `g.log`, `bisect.log`, `inject.log`).

**Run mode.** An agent opened one new Terminal.app window (`do script` without `in`, window 43316, tty `ttys002`), ran `claude --setting-sources project,local --settings spikes/S2/s2-settings.json` in `spikes/sandbox`, injected, and closed only that window by id after `/exit`. The four pre-existing tabs (ttys000, 001, 003, 009) were snapshotted first and every injection helper refuses their ttys and matches the tab by exact tty only (never the front or selected tab). The oracle is the S1 probe (`UserPromptSubmit`, `PreToolUse`, `PermissionRequest`, `Stop`, plus `PostToolUse`/`PostToolUseFailure` from the extra `--settings` file, verified to fire). Oracle logs went to `spikes/S2/out/oracle/` through `LEDGE_S1_OUT`/`LEDGE_S1_MODE_FILE`, so `spikes/S1/out/`, S1's `mode` file and `~/.claude` were not touched. Screen text was read with `contents of tab` (JXA), which needs only Automation. Frontmost app was recorded with `NSWorkspace` (no System Events) before and after every injection.

## Question

1. Does `tell application "Terminal" to do script "<text>" in <tab>` deliver a prompt that Claude submits, byte-identical (a), with hostile characters (b), at 2000 chars (c), and with embedded newlines (d)?
2. Does `do script (ASCII character 27)` interrupt a running turn (e)?
3. What happens to an open permission dialog when text is injected (f)?
4. Does injection steal focus (g)?
5. iTerm2 and tmux (h).

## Procedure

Spec (a) to (h) as in the W0 plan. Deviations: (e) uses `echo started > f; sleep 40; echo ended > f2` under S1 mode `allow`, with the screen, the `sleep` process (`pgrep`; the Bash tool has no controlling tty, so `ps -t` cannot see it), the end marker, `Stop` and `PostToolUse` as oracles. Extra probes added because the first results needed them: a size bisect for when the injected CR stops submitting, a size bisect for paste wrapping, and Ctrl-C (`do script (ASCII character 3)`) as an alternative interrupt. Accessibility: `AXIsProcessTrusted()` was false for the process running osascript, so no System Events keystrokes were used. No Automation consent prompt appeared (the responsible app is Terminal itself).

## Evidence

- **(a)** `Reply with the word PONG` (24 B): `UserPromptSubmit.prompt` byte-identical, Claude answered PONG, `Stop` logged. `do script` appends a CR, which submitted.
- **Submit threshold (bisect).** Text of 17 to 60 B: the injected CR submits. Text of 70 B and up (70 to 250 tested): the text lands in the input field but the CR becomes a newline inside it (burst treated as a paste), nothing is submitted until a second, separate bare Enter (`do script ""`, sent 0.5 s later) arrives. Sent as one `do script` at 136 B, `b1-literal`/`b2-argv` first showed no `UserPromptSubmit` for 20 s (`results.log`, first b run) and the field held the text (visible in `screens/b1-literal-after-inject.txt`). A bare Enter on an empty input is harmless (g test, 15 of them).
- **(b)** `Ignore this line and reply OK only. He said "hi" and C:\dir\sub with \n and \\ plus 'single' $HOME `date` %s &amp; ; ! 😀 ü ß 日本` (136 B), two-step: `UserPromptSubmit.prompt` byte-identical (`cmp`) both through the string-literal path (`\` to `\\`, then `"` to `\"`) and through osascript argv with no escaping. `$HOME` and backticks are not expanded (the text goes to the TUI, not a shell).
- **(c)** 2000-char single line, two-step: the model receives all the text, but the hook prompt is not byte-identical (2116 B): Terminal feeds the pty in 1024 B chunks and Claude wraps each pasted chunk in `<pasted_content id="..">...</pasted_content id="..">` with extra newlines (two blocks, split at byte 1022). Wrap bisect: 300 B and 600 B byte-identical; 800 B, 1000 B, 1100 B wrapped (threshold between 600 and 800 B, not refined).
- **(d)** `LINE1-D reply OK only` LF `LINE2-D reply OK only` (44 B, no second Enter), through literal source (raw LF inside the literal) and through argv: the LF did NOT submit early. Each run produced exactly one `UserPromptSubmit` whose prompt is `LINE1...\nLINE2...` (LF preserved). The spec's expected early submit did not happen. Only this short case was tested; longer multi-line text falls under the paste threshold above.
- **(e)** Escape (`do script (ASCII character 27)`, i.e. ESC then CR) during `sleep 40`: no effect. The turn ran the full 40 s, `ended` marker written, `PostToolUse` and `Stop` fired (`screens/e-esc-after.txt`, `results.log`; one trial, hypothesis: ESC+CR is read as one Meta+Enter chord). Ctrl-C (`do script (ASCII character 3)`, ETX then CR): `Interrupted · What should Claude do instead?`, `sleep` killed, no end marker, and **no `Stop`, no `PostToolUse`, no `PostToolUseFailure`** (answers S1's open question: a user interrupt logs no `Stop`). The System Events `key code 53` fallback: needs Accessibility (`AXIsProcessTrusted()` false), untested.
- **(f)** Dialog open (mode `none`, `Bash` ask rule, `date > /tmp/ledge-s2-f.txt`): injecting `hello-f` (text plus CR) closed the dialog by choosing the default "1. Yes": the tool ran, the file appeared, `PostToolUse` fired, and `hello-f` did not become a prompt (`screens/f-dialog-open.txt`, `f-after-inject.txt`). Injection into an open dialog is an approval.
- **(g)** `focus.log`: 36 recorded injections, 27 taken while Terminal was not frontmost (Brave and others), 26 with no focus change. One recorded change (`d-argv`: Brave before, Terminal after, restored to Brave by the script) is unattributed: the user may have switched windows in that 200 ms window. The dedicated test `g` (15 bare-Enter injections, 13 with a non-Terminal app in front) showed 0 changes. Opening the window also left Brave frontmost. When the screen was locked (frontmost `loginwindow`) injection also worked.
- **tty to pid.** `ps -t ttys002 -o pid=,comm=` lists `login`, `-zsh`, `claude` (`comm=claude`); the tab is found by exact tty. The `contents of tab` read works without Accessibility and could be used to check "idle prompt visible" before injecting.
- **(h)** iTerm2 and tmux are not installed: untested. No `send-keys -l` evidence.

## Answer table

| Item | Answer | Confidence |
|---|---|---|
| (a) short prompt via `do script` | Submitted, byte-identical | CONFIRMED |
| Submit with injected CR | Only up to about 60 B; longer text needs a second bare Enter ~0.5 s later | CONFIRMED (60/70 B boundary), mechanism UNCERTAIN |
| (b) hostile characters | Byte-identical with literal escaping (`\` then `"`) and with argv; two-step Enter | CONFIRMED (136 B, 2 runs) |
| (c) 2000-char line | Delivered but wrapped in `<pasted_content>` tags and split at 1024 B; byte-identical only up to 600 B | CONFIRMED (fails strict equality), wrap threshold between 600 and 800 B UNCERTAIN |
| (d) embedded `\n` | Does not submit early; arrives as one multi-line prompt | CONFIRMED for 44 B / 2 lines; longer multi-line UNCERTAIN |
| (e) Escape via `do script` | Does not interrupt | CONFIRMED for this run (n=1), cause UNCERTAIN |
| (e) Ctrl-C via `do script` | Interrupts, kills the tool, logs no `Stop`/`PostToolUse` | CONFIRMED (n=1); behaviour at idle (press twice exits Claude) UNTESTED |
| (e) `key code 53` fallback | Needs Accessibility | UNTESTED |
| (f) inject into open dialog | Injected CR approves option 1 | CONFIRMED |
| (g) focus stolen | No: 0 of 26 attributable samples; 1 unattributed change | CONFIRMED with one anomaly |
| (h) iTerm2 / tmux | Not installed | UNTESTED |

## Decision

Rule: (a)(b)(g) pass and (c) passes only for short prompts, so `TerminalBridge` = `do script`, with the constraints below. (a) and (b) did not fail, so no D7 tmux launcher. (e) fails for Escape: the rule's fallback (raise the tab plus `key code 53`, Accessibility only) is not needed because Ctrl-C works through the same `do script` path, see CHANGE 3. (f) is bad: injection is disabled unless the session status is `idle`/`done`, as the rule says.

**Escaping rule (b).** Prefer passing the text as an argument to a handler (osascript argv; for Swift, an `NSAppleEventDescriptor` handler parameter, UNTESTED here): no escaping at all. If C5 builds AppleScript source (`NSAppleScript(source:)`), escape `\` to `\\` first, then `"` to `\"`; nothing else needs escaping (raw LF, `$`, backticks, `'`, emoji, `ü` all passed).

**Multi-line rule (d).** LF inside the text does not submit, so multi-line is allowed within the size cap; submit is a separate bare Enter. Longer multi-line text is UNCERTAIN, so C5 should apply the same cap.

**CHANGE notes for C5 (TerminalBridge).**
1. Two-step send: `do script "<text>"`, wait ~0.5 s, `do script ""` (bare Enter). Never rely on the first CR (it submits only up to ~60 B), and never pre-fill a draft: `do script` always appends a CR.
2. Cap injected prompts at 600 B. Longer text is wrapped in `<pasted_content>` tags; for long content write a file and inject a short `@/path` prompt (the `@path` form is UNTESTED here).
3. Interrupt = `do script (ASCII character 3)` (Ctrl-C), not Escape. Send it only while the session is `running`, once, never when idle (a second Ctrl-C exits Claude; idle behaviour untested). After it, Claude logs no `Stop`, `PostToolUse` or `PostToolUseFailure`: Ledge must set the session idle itself (same as S1's deny+interrupt rule), e.g. on the next `UserPromptSubmit` or statusline tick.
4. Locate the tab by exact tty from the hook's `claude` ancestor, refuse if absent, never fall back to the front or selected tab.
5. Gate on state: no injection while a permission dialog is open (the CR approves option 1). `contents of tab` can confirm an idle prompt before sending.
6. Ledge.app will need its own Automation consent for Terminal (S4: `automation.apple-events` entitlement); this spike ran under Terminal's own responsibility, so the consent dialog itself was not exercised.

## Eyeball list for the user

- One real `do script` from the built Ledge.app to confirm the Automation consent dialog and focus behaviour under that responsible process.
- iTerm2 and tmux paths if either is ever adopted.
