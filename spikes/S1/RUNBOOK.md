# S1 Runbook: PermissionRequest behaviour (human, about 10 minutes)

Nothing here edits your real `~/.claude`. Hooks live in `spikes/sandbox/.claude/settings.json`
(project-scoped), and you launch `claude` with `--setting-sources project,local` so your user-level hooks,
plugins and allow-rules cannot interfere. Hooks only write log files under `spikes/S1/out/` (git-ignored).
Normal Claude Code side effects still apply (it will write its usual session transcript under `~/.claude/projects/`
and may record folder trust in `~/.claude.json`); that is Claude itself, not the probe.

You need **two Terminal.app tabs**:

- **Tab 1 = CLAUDE**: only ever runs `claude`.
- **Tab 2 = CONTROL**: runs the helper scripts. Set it up once:

```bash
cd /Users/anandkumarnuranisubramanian/Dev/ledge/spikes/S1
./swap-settings.sh default && rm -rf out && mkdir out && printf none > mode && rm -f /tmp/ledge-s1.txt
```

The one prompt you will paste into Claude every time (copy exactly):

```
Use Bash to run: date > /tmp/ledge-s1.txt
```

When a permission dialog appears, answer with the plain **"Yes" (option 1)**, never "Yes, and don't ask again".

---

## Step 0: LOUD SELF-CHECK (do this first; STOP if it fails)

Tab 1:

```bash
cd /Users/anandkumarnuranisubramanian/Dev/ledge/spikes/sandbox && claude --setting-sources project,local
```

Accept the "trust this folder" prompt if shown. Type `hi`, wait for the reply.

Tab 2:

```bash
ls out/*-SessionStart.json out/*-UserPromptSubmit.json
```

- **PASS**: both files are listed. Continue to step B.
- **FAIL (no `*-SessionStart.json`): STOP.** The project-scoped settings were not loaded (for example Claude resolved a
  different project root inside the ledge git repo). Fallback: create a sandbox outside the repo:
  `mkdir ~/ledge-sandbox && cd ~/ledge-sandbox && git init && mkdir .claude && cp /Users/anandkumarnuranisubramanian/Dev/ledge/spikes/S1/settings/default.json .claude/settings.json`
  (hook commands use absolute paths, so the probe still logs into `spikes/S1/out/`), launch `claude --setting-sources project,local`
  from there, repeat step 0, and tell the orchestrator so every spike/I3 path can be updated. Do not continue otherwise.

Leave this Claude session running for steps B to I.

---

## How each scenario works

1. Tab 2: `./set-mode.sh <LETTER> <mode>` (sets the probe mode, deletes `/tmp/ledge-s1.txt`, drops a marker).
2. Tab 1: paste the prompt.
3. Watch the terminal as described, then record what you saw in Tab 2 with `./obs.sh <LETTER> key=value ...`
   (it also records automatically whether the tool ran, by checking `/tmp/ledge-s1.txt`).

Replace YES_OR_NO with `yes` or `no` (type it, do not leave the placeholder). Keys: `dialog_during_hook` (yes/no), `dialog_after_hook` (yes/no), `answered` (yes/no), `turn_stopped` (yes/no),
`claude_said` (quote it, short).

### B. mode `none` (exit 0, empty stdout)
Tab 2: `./set-mode.sh B none`. Tab 1: paste prompt.
Observe: does the normal permission dialog appear? Press 1. Does the transcript print anything about the hook?
Tab 2: `./obs.sh B dialog_during_hook=yes "claude_said=<anything hook-related shown, or nothing>"` (use `no` if no dialog appeared)

### C. mode `sleep:20`, you answer while the hook is pending
Tab 2: `./set-mode.sh C sleep:20`. Tab 1: paste prompt.
Look at the screen within the first 3 seconds: **is the dialog visible while the hook is still sleeping?**
- Dialog visible: wait until about 8 seconds have passed (a notification may appear around 6 s), then press 1. **Immediately**
  in Tab 2: `./obs.sh C dialog_during_hook=yes answered=yes`
- No dialog visible: do not touch anything for 25 seconds and watch. Then in Tab 2:
  `./obs.sh C dialog_during_hook=no answered=no dialog_after_hook=YES_OR_NO`

### D. mode `sleep:20`, you do NOT answer
Tab 2: `./set-mode.sh D sleep:20`. Tab 1: paste prompt. **Do not press anything for 25 seconds**, just watch:
does the dialog stay, appear after 20 s, or does something else happen (tool runs, tool denied)? Then answer 1 if a dialog is still up.
Tab 2: `./obs.sh D dialog_during_hook=YES_OR_NO dialog_after_hook=YES_OR_NO "claude_said=<what happened>"`

### E. mode `allow`
Tab 2: `./set-mode.sh E allow`. Tab 1: paste prompt. Observe: tool runs with NO dialog?
Tab 2: `./obs.sh E dialog_during_hook=YES_OR_NO`

### F. mode `deny`
Tab 2: `./set-mode.sh F deny`. Tab 1: paste prompt. Observe: does Claude's reply quote `LEDGE-S1-DENY-MARKER` (the hook's message)?
Tab 2: `./obs.sh F dialog_during_hook=YES_OR_NO "claude_said=<quote or 'no marker'>"`

### G. mode `deny-interrupt` (deny with `interrupt:true`)
Tab 2: `./set-mode.sh G deny-interrupt`. Tab 1: paste prompt. Observe: does the turn stop immediately (no further Claude text, maybe an "Interrupted" line)?
Tab 2: `./obs.sh G dialog_during_hook=YES_OR_NO turn_stopped=YES_OR_NO "claude_said=<what is shown>"`

### H. mode `exit1` (non-blocking error, stderr text)
Tab 2: `./set-mode.sh H exit1`. Tab 1: paste prompt. Observe: normal dialog? Press 1 if shown.
Tab 2: `./obs.sh H dialog_during_hook=YES_OR_NO "claude_said=<anything about a hook error>"`

### I. mode `exit2` (exit 2, no decision JSON)
Tab 2: `./set-mode.sh I exit2`. Tab 1: paste prompt. Observe: normal dialog? Press 1 if shown. Is stderr text shown?
Tab 2: `./obs.sh I dialog_during_hook=YES_OR_NO "claude_said=<anything about a hook error>"`

### J. hook `timeout` (10 s) shorter than the sleep (20 s)  (needs a Claude restart)
Tab 1: type `/exit`. Tab 2:

```bash
./swap-settings.sh timeout10 && ./set-mode.sh J sleep:20
```

Tab 1: `cd /Users/anandkumarnuranisubramanian/Dev/ledge/spikes/sandbox && claude --setting-sources project,local`, paste prompt.
**Do not press anything for 25 seconds.** Watch: is a dialog visible at 0-5 s? Is one visible after 10 s? Does the tool run or get denied on its own?
Press 1 if a dialog is up. Tab 2:

```bash
./obs.sh J dialog_during_hook=YES_OR_NO dialog_after_hook=YES_OR_NO "claude_said=<what happened>"
```

Then restore: Tab 1 `/exit`; Tab 2:

```bash
./swap-settings.sh default && printf none > mode && rm -f /tmp/ledge-s1.txt
```

---

## Finish

Tab 2:

```bash
python3 -I analyze.py --fixtures ../../docs/spikes/S1-fixtures | tee ../../docs/spikes/S1-analysis-output.md
```

Send the orchestrator: "S1 run done" plus anything surprising (a dialog that behaved oddly, Claude crashing, prompts you were
unsure how to answer). The analysis prints an answer table (Q1 to Q8), a per-scenario timeline and a suggested decision rule.

## Expected observations (hypotheses, NOT facts; the point of the spike is to find out)

| Step | Likely | Alternative that would change the design |
|---|---|---|
| 0 | `SessionStart` and `UserPromptSubmit` files appear | none appear: sandbox settings not loaded, use fallback |
| B none | normal dialog, no hook text | no dialog or a hook-error line |
| C sleep:20 | dialog is visible while hook sleeps; answering kills probe early (`KILLED-TERM` before 20 s) | dialog hidden until the hook ends, or probe left running to 20 s |
| D | hook ends after 20 s, dialog remains or appears | tool silently denied or run |
| E allow | tool runs, no dialog, `/tmp/ledge-s1.txt` exists | dialog still shown |
| F deny | no tool run; Claude quotes `LEDGE-S1-DENY-MARKER` | marker not visible to Claude |
| G deny-interrupt | turn stops with no further Claude text | Claude continues |
| H exit1 / I exit2 | falls through to dialog (exit 2 stderr discarded per docs) | tool blocked or run without asking |
| J timeout10 | probe cancelled at about 10 s (`KILLED-*` or vanished), then dialog or normal flow | tool denied |
| Q6 | `claude` found by walking ppid on `ps comm`/argv[0]; real exe path basename is a version number (`2.1.x`), not `claude`; tty `ttysNNN` | no tty |
