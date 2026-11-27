# P3 — Brightness, Lock, Focus

Run 2026-11-26 on macOS 27.0.1 (26A434), MacBook Pro `Mac14,5` (M2 Max, arm64). Probe: `spikes/P3/probe.c`; raw evidence: `spikes/P3/out/`.

**Safety overrides applied (user was on the machine):** no call to `SACLockScreenImmediate`, no Ctrl-Cmd-Q; no user Shortcut run; no Focus toggled; no external display touched; no state changed (brightness was never set, see below). Nothing left running.

**Key environmental finding:** the MacBook is in clamshell mode (`AppleClamshellState = Yes`), so there is no built-in display online. Online displays are two externals only (2560x1440 main, 1080x1920 portrait). Built-in brightness Get/Set therefore could not be exercised at all. This is also the user's normal setup (lid closed, two externals), which shapes the decision.

## Feature 1 — Brightness (private `DisplayServices`)

**Question.** Can Ledge `dlopen` DisplayServices and read/set brightness on the built-in display? What about the two externals?

**Procedure.** C probe: `CGGetOnlineDisplayList` + `CGDisplayIsBuiltin`; `dlopen(".../DisplayServices.framework/DisplayServices")`; `dlsym` Get/Set/CanChange. If a built-in existed: Get, then Set to orig ±0.05 for ~1 s, restore the exact float, read back (signal handlers restore on SIGINT/TERM/HUP). External displays never touched (not even a read). `which m1ddc`.

**Evidence** (`out/probe-run1.txt`, `out/hardware.txt`, `out/displays.txt`, `out/m1ddc.txt`).
- `online_displays=2`, both `builtin=0`; `builtin_present=0`; ioreg shows no built-in panel; `AppleClamshellState = Yes`.
- `dlopen DisplayServices: OK`; `dlsym DisplayServicesGetBrightness / SetBrightness / CanChangeBrightness = OK` (the framework is served from the dyld shared cache; the on-disk path is a stub, dlopen still succeeds).
- Get/Set/readback/restore: SKIPPED (no built-in). No brightness value was ever written, so there is nothing to restore.
- `which m1ddc` → not found (exit 1). DDC for externals: untested.

| Item | Answer |
|---|---|
| dlopen + dlsym resolve | yes |
| Get on built-in | untested (no built-in online, clamshell) |
| Set on built-in | untested, same reason |
| Set-and-restore exactness | untested |
| Externals (DDC / m1ddc) | untested; m1ddc not installed |

**Decision.** Built-in brightness: **yes, provisional** — implement via `dlopen`/`dlsym` with every symbol optional (nil symbol or non-zero return → `unavailable`). It cannot work in the user's daily clamshell setup, so it must not be a P1 acceptance item. Fallback: none in software for externals; DDC (`m1ddc` or IOAVService) stays a P2 item and is the only route to brightness in clamshell. Opt-in re-run: open the lid, run `spikes/P3/probe` (rebuild: `clang -framework ApplicationServices -framework CoreGraphics probe.c`) to complete Get/Set/restore.
- **N2 acceptance changes:** the `display` slice reports `builtIn:false` and omits `brightness` when no built-in display is online (this is the normal case here, not an error); `display.setBrightness` returns a typed `unavailable` error in that state; the UI hides or disables the slider rather than showing 0. Set/restore behaviour is verified with a fake `DisplayServices` shim in unit tests; real-hardware verification is a manual lid-open check, not a gating test. Never write to a display where `CGDisplayIsBuiltin` is false.

## Feature 2 — Lock (`login.framework` `SACLockScreenImmediate`)

**Question.** Does the private lock symbol resolve, and would the keystroke fallback need Accessibility?

**Procedure.** `dlopen("/System/Library/PrivateFrameworks/login.framework/login")`, `dlsym("SACLockScreenImmediate")`, pointer printed, **never called**. `AXIsProcessTrusted()` (no prompt option) for the keystroke path.

**Evidence** (`out/probe-run1.txt`).
- `dlopen login.framework: OK`
- `dlsym SACLockScreenImmediate = OK (0x198101b3c)`
- `AXIsProcessTrusted = 0` for the probe's process tree (the responsible process is the terminal/agent host, not Ledge). The System Events keystroke fallback (`osascript … keystroke "q" using {control down, command down}`) needs Accessibility for the sender and an Automation grant for System Events; neither is present for this process tree. Not executed.

| Item | Answer |
|---|---|
| dlopen + dlsym | yes |
| Invocation locks the screen | **untested by design; user can opt in later** |
| Keystroke fallback needs Accessibility | yes (AX not trusted here; Automation for System Events also expected) |

**Decision.** **Yes, provisional.** Primary: dlsym `SACLockScreenImmediate` (`int (*)(void)` assumed, not verified) and call it only when `power.lock` is invoked. Fallback chain: symbol missing or non-zero → Ctrl-Cmd-Q via System Events, reported as `denied` (with a "Grant Accessibility" UI) if `AXIsProcessTrusted()` is false. Untested alternative with no extra permission: `pmset displaysleepnow`, which locks only if "Require password after screen saver/display sleep" is set to immediately. Opt-in re-run: add `--invoke-lock` to a probe copy and run it with the user present.
- **N2 acceptance changes:** `power.lock` unit tests use an injected locker (never the real symbol); acceptance for "actually locks" is a manual, user-opted check; the permissions slice lists Accessibility as required only for the fallback; no automated test may call the real lock or send the keystroke. Destructive-action revalidation per the index still applies.

## Feature 3 — Focus via Shortcuts and Focus state

**Question.** Latency and exit codes of `shortcuts`, and can Focus state be read from `Assertions.json`?

**Procedure.** `shortcuts list` x3 (time only, count lines only, names not recorded); `shortcuts run --help` and `man shortcuts` for documented exit codes; one `shortcuts run` with a deliberately nonexistent name to observe the error exit code and failure latency (no user Shortcut executed); read-only open of `~/Library/DoNotDisturb/DB/Assertions.json` (and `ModeConfigurations.json`).

**Evidence** (`out/shortcuts-list.txt`, `out/shortcuts-help.txt`, `out/misc.txt`, `out/focus-read.txt`).
- `shortcuts list`: exit 0 all three runs, 0.03 s / 0.01 s / 0.01 s wall; **5** shortcuts.
- Documented exit codes: **none**. Neither `shortcuts run --help` nor `man shortcuts` (dated 2021-09-08) documents any exit code or timeout; it only lists options (`--input-path`, `--output-path`, `--output-type`).
- Observed failure path: nonexistent name → stderr `Error: The operation couldn’t be completed. Couldn’t find shortcut`, **exit 1**, 0.194 s.
- Success-path exit code and latency of a real `shortcuts run`: untested by design. (Shortcut run latency depends on the actions inside it; assume hundreds of ms to seconds.)
- Focus state: file exists (`-rw-r--r--`, 4448 B, mtime today) but open fails: `head: /Users/anandkumarnuranisubramanian/Library/DoNotDisturb/DB/Assertions.json: Operation not permitted` (exit 1). Same error for `ModeConfigurations.json`. This is the TCC/Full Disk Access gate (EPERM, not EACCES, despite 0644 mode).

| Item | Answer |
|---|---|
| `shortcuts list` | works, ~10–30 ms, usable to validate configured names |
| `shortcuts run` exit codes | undocumented; failure observed = 1 (stderr text above); success untested |
| Focus state read (`Assertions.json`) | `unsupported` without Full Disk Access (exact error above); with FDA granted to Ledge: untested |
| Toggle Focus | untested by design (no Shortcut run) |

**Decision.** Focus toggle via `shortcuts run <configured name>`: **yes** (mechanism exists, name set in Settings; no Focus-specific API needed). Focus state: **no** by default → `focus {supported:false}`, `on` omitted; the UI shows an optimistic/last-requested toggle labelled as such, not as truth. Optional upgrade: if the user grants Ledge Full Disk Access, try reading `Assertions.json` (S4 covers signing/TCC stability); mark `supported:true` only after one successful read. Fallback: none that is reliable (no public API for Focus state).
- **N6 acceptance changes:** drop "focus slice reflects the real Focus state" as a default requirement; require instead (a) `focus.supported=false` when `Assertions.json` read fails with EPERM, (b) `focus.set` runs via `ProcessCommandRunner` with a timeout (suggest 10 s) and maps non-zero exit to a typed error carrying the stderr text, (c) a missing Shortcut name yields an error (observed: exit 1), validated against `shortcuts list` before running, (d) tests use `FakeCommandRunner`; no test runs a real Shortcut. Success exit code must be confirmed in the first manual run by the user.

## Summary

| Feature | Verdict | Fallback | Untested (opt-in later) |
|---|---|---|---|
| Brightness built-in | yes, provisional (symbols resolve) | none; DDC is P2 | Get/Set/restore (lid closed, no built-in); externals/DDC |
| Lock | yes, provisional (symbol resolves) | Ctrl-Cmd-Q via System Events (needs Accessibility; AX not trusted here) | actual lock invocation; keystroke path |
| Focus toggle | yes via Shortcuts | none | real `shortcuts run` success exit code and latency |
| Focus state | no / `unsupported` w/o FDA | optional FDA grant to Ledge | read with FDA |
