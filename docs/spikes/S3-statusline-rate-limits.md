# S3: Statusline wrapper and `rate_limits`

Date: 2026-11-26. Claude Code 2.1.332, Claude Pro. Spike code: `spikes/S3/`, raw evidence: `spikes/S3/out/` (gitignored), scrubbed fixtures: `docs/spikes/S3-fixtures/`, pty transcripts: `spikes/driver/out/S3-*.log`.

**Run mode.** No human at the keyboard. An agent drove a real interactive plain `claude` (as the runbook says; user-level settings and plugins loaded, project statusLine wins) from `spikes/sandbox/s3` in a 160x50 pty via `spikes/driver/ptydriver.py`, after S1 had finished and exited. Step 3 (`user_statusline.sh`) was deliberately skipped because it reads the real `~/.claude/settings.json`: **Q7 is pending the user**. The pty replaces Terminal.app, so `TERM_PROGRAM=Apple_Terminal` in the captured env was inherited, not real.
An earlier complete run with `--setting-sources project,local` (22 captures) gave identical answers; a third, aborted run (the account's 5-hour limit was hit, prompts were refused) is noted under Evidence.

## Question
1. Is `rate_limits` present on this account, and which windows?
2. Type of `resets_at` (int epoch seconds?)
3. Is `context_window.used_percentage` null early?
4. Is `refreshInterval` honoured while idle?
5. Are `COLUMNS`/`LINES` set for the command?
6. Is a tee-and-forward wrapper byte-identical, and what is its added latency (budget < 40 ms p95)? Does a kill mid-write leave a partial file?
7. What is the user's existing `statusLine` (for C1/C4 fixtures)?

## Procedure
Sandbox `spikes/sandbox/s3/.claude/settings.json` (project-scoped): `statusLine` -> `spikes/S3/capture.sh`, `refreshInterval: 5`; async hooks `SessionStart/UserPromptSubmit/Stop/SessionEnd` -> `spikes/S3/mark.sh`. Step 0: bar read exactly `S3` and `selfcheck.sh` printed `SELF-CHECK PASS` (the folder was already trusted, no prompt). Step 1: `Reply with the single word PONG. Do not use any tools.`, then `... PING ...`, then 60+ s idle (67.3 s measured from the last `Stop`), then `/exit`. `analyze.py`, `passthrough_test.sh` and `analyze.py --scrub` were run as in the runbook.

## Evidence
`analyze.py` (23 captures over 100.2 s, `marks.tsv` = SessionStart, UserPromptSubmit, Stop, UserPromptSubmit, Stop, SessionEnd):
- `rate_limits` is in 22/23 captures: `five_hour` and `seven_day` yes, `spend_limit` never. The first capture has none; from capture 2 (5.2 s after start) both windows are present. In fixture `02` `total_api_duration_ms` is 0 and no prompt had been sent yet, so it is reported **before any API response** in the session (index §1.3 says "only after the first API response").
- `resets_at` is an integer epoch in seconds (`1795761000`, `1796295600`); `used_percentage` is an integer 0 to 100.
- `context_window.used_percentage` and `remaining_percentage` and `current_usage` are `null` in the first 5 captures (before the first reply), numeric from capture 6.
- Idle: 15 captures in 67.3 s, gaps 5.0 s median (4.95 to 5.04), no capture-less gap: `refreshInterval: 5` is honoured while idle.
- `COLUMNS=160`, `LINES=50`, equal to the pty size (the launcher did not set them), `TERM=xterm-256color`; `CLAUDE_PROJECT_DIR` is set; other `CLAUDE_*` vars are inherited env.
- Wrapper (`passthrough_test.sh`, `all_pass=true`): byte-identical on ascii (no trailing newline), ANSI, multi-byte and stdin-echo fixtures; 100 interleaved runs: added median 7.0 ms, added p95 8.6 ms (budget 40 ms); kill TERM mid-write: 0 partial final files, 0 leftovers; kill KILL: 0 partial final files, 1 leftover `.tmp.*` (expected).
- New or notable stdin keys beyond index §1.3: `version`, `effort.level`, `session_name`, `output_style.name`, `fast_mode`, `thinking.enabled`, `exceeds_200k_tokens`, `workspace.added_dirs`, `prompt_id`, `context_window.remaining_percentage`, `context_window.current_usage{input,output,cache_creation,cache_read}_tokens`, `cost.total_duration_ms`, `cost.total_api_duration_ms`, and a `prompt_cache` object (`warm, ttl, expires_at, hit_ratio, requests, misses, ...`). `context_window_size` was 1000000 for Sonnet 5.5. `cost.total_cost_usd` is an int `0` at first and a float afterwards.
- Aborted run, observation only (not kept as evidence): with the 5-hour limit hit, captures showed `five_hour.used_percentage = 100` with its `resets_at`, `context_window` stayed null, and after the window reset the last capture contained only `seven_day`. So a window can disappear independently (cause of the disappearance UNCERTAIN).
- Scrub note: `--scrub` replaces `prompt_id` with the literal `<prompt>` and zeroes `session_id`; if C1/C4 fixtures expect UUID-shaped values, regenerate them. `session_name` ("PONG reply test"-style, model-generated) is kept.

## Answer table

| Q | Answer | Confidence |
|---|---|---|
| 1 | Present; windows `five_hour` and `seven_day`; `spend_limit` absent on this Pro account; first capture has no `rate_limits`, present from about 5 s | CONFIRMED |
| 2 | Integer epoch seconds; `used_percentage` int 0..100 | CONFIRMED |
| 3 | Yes, `null` for the first 5 captures (also `current_usage`, `remaining_percentage`); numeric after the first reply | CONFIRMED |
| 4 | Honoured: one capture per 5.0 s while idle | CONFIRMED |
| 5 | Set: `COLUMNS=160`, `LINES=50` (the terminal size) | CONFIRMED (value equals the pty size; not verified in Terminal.app) |
| 6 | Byte-identical on 4 fixtures; added p95 8.6 ms; no partial final file on TERM or KILL (one leftover `.tmp.*` after KILL) | CONFIRMED |
| 7 | Not run | PENDING USER |

## Decision
`rate_limits` is present -> proceed as indexed: usage ring from statusline `rate_limits`, each window rendered independently (a missing window shows "—", never 0 %). Wrapper stays fork-light as noted in Phase A (no perl/python in the hot path; order captures by mtime); the 40 ms budget has large headroom.

CHANGE notes for the orchestrator:
1. Index §1.3 / C3: `rate_limits` can appear before the first API response, and is absent only on the first render(s). Keep treating absence as "no data yet", not "unsupported". The plan's own ring rule (last-known plus "as of") still applies.
2. C3 slice: keep `spend_limit` optional (absent here); `used_percentage` is an `Int`; add the optional fields above only if a view needs them (`remaining_percentage`, `effort.level`, `session_name`, `prompt_cache`). `context_window.used_percentage` must decode `null`.
3. U3/C3: a window can vanish between captures (five_hour dropped after its reset in the aborted run): treat a missing window as "unknown", and an expired `resets_at` as "—".

## Eyeball list for the user
- Run `bash spikes/S3/user_statusline.sh` (reads your real `~/.claude/settings.json`, read-only) for Q7 and the faithful C1/C4 fixture; re-run `bash spikes/S3/passthrough_test.sh` afterwards so its 5th fixture is included.
- Optionally confirm `COLUMNS`/`LINES` in a real Terminal.app tab (here they are the pty size).
