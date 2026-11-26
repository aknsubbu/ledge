# S3 — Statusline wrapper and `rate_limits`

Status: **PENDING human run** (Phase A done, probes tested with synthetic stdin). Claude Code 2.1.332.

## Question
1. Is `rate_limits` present on this account, and which windows?
2. Type of `resets_at` (int epoch seconds?)
3. Is `context_window.used_percentage` null early?
4. Is `refreshInterval` honoured while idle?
5. Are `COLUMNS`/`LINES` set for the command?
6. Is a tee-and-forward wrapper byte-identical, and what is its added latency (budget < 40 ms p95)? Does a kill mid-write leave a partial file?
7. What is the user's existing `statusLine` (for C1/C4 fixtures)?

## Procedure
Sandbox `spikes/sandbox/s3/.claude/settings.json` (project-scoped): `statusLine` -> `spikes/S3/capture.sh`,
`refreshInterval: 5`; async hooks `SessionStart/UserPromptSubmit/Stop/SessionEnd` -> `spikes/S3/mark.sh`
(timestamps, used to find the idle window). Human runs `spikes/S3/RUNBOOK.md`: two tool-free prompts, 60 s idle.
`passthrough_test.sh` tests `wrapper.sh` (spool stdin to a file, atomic rename, `exec` the original with the
same stdin) against 4 fixtures plus the user's command, 100 interleaved runs, and TERM/KILL mid-write.

## Raw evidence
`spikes/S3/out/` (gitignored): `statusline-<ns>-<pid>.json`, `env-*.txt`, `marks.tsv`, `passthrough-report.json`,
`user-statusline.*`. Scrubbed fixtures: `docs/spikes/S3-fixtures/`.

## Answer table
_Filled from `python3 spikes/S3/analyze.py --md` after the human run._

## Decision
`rate_limits` absent -> usage ring renders "—" with hint "Not reported by Claude Code on this plan/version"
(C3 acceptance and U3 state change; CHANGE note to orchestrator). Present -> proceed as indexed.
Wrapper note from Phase A: keep the wrapper fork-light (no perl/python in the hot path; order captures by mtime).
