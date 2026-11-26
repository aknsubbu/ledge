# S3 runbook: statusline wrapper and `rate_limits` (human, about 10 min)

Claude Code under test: 2.1.332. Nothing here writes to the real `~/.claude`. The only read of it is
step 3 (`jq .statusLine`, read-only). Do not run S1/S2 at the same time as S3.

Everything runs from the repo root:

```bash
cd /Users/anandkumarnuranisubramanian/Dev/ledge
```

## Step 0. Clean slate, then LOUD SELF-CHECK

```bash
rm -rf spikes/S3/out && mkdir -p spikes/S3/out
cd spikes/sandbox/s3 && claude
```

1. Accept the **trust this folder** prompt. The project `statusLine` does not run until you do.
2. Look at the bottom status bar. It must read exactly `S3`. If you see your normal statusline instead, STOP.
3. In a second terminal tab (repo root): `bash spikes/S3/selfcheck.sh`
   - `SELF-CHECK PASS` -> continue.
   - `SELF-CHECK FAIL` -> STOP, do not continue, use the fallback below.

**Fallback sandbox** (project settings not loaded, or Claude resolved a different project root):

```bash
mkdir -p ~/ledge-sandbox-s3/.claude && cd ~/ledge-sandbox-s3 && git init -q
cp /Users/anandkumarnuranisubramanian/Dev/ledge/spikes/sandbox/s3/.claude/settings.json .claude/
claude
```

The settings use absolute script paths, so captures still land in `spikes/S3/out/`. Re-run the self-check,
then continue and tell the orchestrator you used the fallback.

## Step 1. The session (in the claude you already started)

Type these, waiting for each answer to finish. Do not approve any tools; these prompts use none:

1. `Reply with the single word PONG. Do not use any tools.`
2. `Reply with the single word PING. Do not use any tools.`
3. Now **do nothing for 60 seconds**: no typing, no resizing, do not click away from the window. Use a timer.
4. Type `/exit`.

## Step 2. Analyze the session

```bash
python3 -I spikes/S3/analyze.py
```

Expected: about 15 to 40 captures; Q1 `PRESENT`/`ABSENT`; Q3 first value probably `None`/absent
(context % may be null before the first API response); Q4 about 12 idle captures with median gap about 5 s;
Q5 whatever `COLUMNS`/`LINES` are. Any outcome is a valid answer, since the spike exists to find out.
`spikes/S3/out/marks.tsv` should show `SessionStart`, `UserPromptSubmit`, `Stop` (x2), `SessionEnd`.

## Step 3. Your existing statusLine (Q7, read-only)

```bash
bash spikes/S3/user_statusline.sh
```

Prints your configured `statusLine` and renders it once against the latest captured stdin.

## Step 4. Wrapper passthrough test (about 15 s)

```bash
bash spikes/S3/passthrough_test.sh
```

Expect `byte-identical=true` on every fixture (ascii with no trailing newline, ANSI, multi-byte, stdin-echo,
plus your own command from step 3), added median latency about 10 ms (budget: p95 under 40 ms),
`kill-TERM`/`kill-KILL` `partial_final_files=0`. A leftover `.tmp.*` after KILL is expected and acceptable.

## Step 5. Send back to the orchestrator

```bash
python3 -I spikes/S3/analyze.py
python3 -I spikes/S3/analyze.py --md
python3 -I spikes/S3/analyze.py --scrub      # writes scrubbed fixtures to docs/spikes/S3-fixtures/
```

Paste the first two outputs and the step 4 output. Also mention anything odd you saw on screen
(statusline flicker, `S3` missing at any point, any prompt appearing).
