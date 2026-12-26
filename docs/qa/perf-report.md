# Q3 performance budgets

The December 6 headless run used the isolated signed SSE release build. It
sampled Ledge every five seconds for ten minutes and read one loopback SSE
stream for the first five minutes. Other QA commands ran on the same Mac.
The metric library also passed its synthetic checks.

| Measurement | Target | Status |
|---|---|---|
| Headless idle CPU | < 3% of one core | PASS, 0.588% mean over 120 samples. Visible phase open. |
| App and WebKit peak RSS | < 300 MB | PASS headless, 59.86 MiB peak for Ledge. Visible WebKit accounting remains open. |
| Shim p95, app up | < 30 ms after spawn baseline | PASS, 3.392 ms on the signed release bundle. |
| Shim p95, missing socket | < 50 ms after spawn baseline | PASS, 2.722 ms on the signed release bundle. |
| Shim p95, stale socket | < 50 ms after spawn baseline | PASS, 2.488 ms on the signed release bundle. |
| Shim, accept without reply | Exit quietly within timeout | PASS, 25.193 ms on the signed release bundle. |
| Statusline, missing socket | < 40 ms incremental p95 | PASS, 6.881 ms on the signed release bundle. |
| Statusline, app up | < 40 ms incremental p95 | PASS, 7.502 ms on the signed release bundle. |
| System SSE | ≤ 1 update/s per client, zero consecutive equal values | PASS with one loopback client, 0.9633 updates/s and zero duplicates over five minutes. Paired-client rate checks remain open. |
| Stalled paired client | Closes without blocking active clients | Overflow closed a stalled paired fixture while a second paired fixture and a loopback client continued receiving updates. The separate loopback write-deadline case passed. Paired-device RSS and update rates remain open. |

`scripts/perf.sh` implements the headless loopback sampling phase.
Use `LEDGE_APP_BUNDLE` to point at an isolated release bundle. The visible
window, WebKit attribution, sample-on-failure and paired fan-out phases
remain to be added to the runner.

The initial missing-socket timing used debug binaries while Swift was
building dependencies. It exceeded both limits (59.154 ms adjusted shim
p95 and 275.024 ms statusline overhead, with a 75.839 ms process-spawn
baseline). Two subsequent runs used standalone shims built from this checkout
with Swift `-O`, 200 invocations each for the hook and process baseline and
100 each for the wrapper and original. The spawn baselines were 12.609 ms
and 10.102 ms. The statusline result in the first run was within 0.5 ms of
its budget. The December 6 signed release checks in the table used 200 hook and spawn samples and 100 statusline samples per mode. Spawn baselines were 2.514 ms with the app up and 2.182 ms for the socket fixtures.

The headless runner measures only the app PID while the window is disabled. A clean WebKit process baseline is still needed for the visible phase. The shim runner supports
`--connected` with an isolated app bundle and `--socket-fixtures` for stale
and silent peer cases on a host that permits Unix socket binds.

## December 26 re-run

`scripts/perf.sh` and `scripts/shim-latency.sh` against a copy of the signed
release build from `main` (1127e23). Another Ledge instance and a Claude Code
session were running on the same Mac.

| Measurement | Target | Result |
|---|---|---|
| Headless idle CPU, ten minutes | < 3% of one core | PASS, 0.965% mean |
| App peak RSS, headless | < 300 MB | PASS, 55.7 MiB |
| System updates, loopback, five minutes | ≤ 1/s, no consecutive equal values | PASS, 0.96/s, none |
| Hook p95 over spawn baseline, app up | < 30 ms | PASS, 5.0 ms |
| Hook p95 over spawn baseline, no socket | < 50 ms | PASS, 5.3 ms and 6.1 ms in two runs |
| Hook p95 over spawn baseline, stale socket | < 50 ms | PASS, 5.5 ms |
| Hook, socket accepts and never replies | exits quietly | PASS, 30.1 ms for one call |
| Statusline overhead p95 | < 40 ms | PASS, 9.4 ms with the app up; 10.3 ms and 12.7 ms with no socket |

Not measured: the visible window and its WebKit processes, and update rates and
memory with a paired device. They need a run by hand, so the acceptance line is
not recorded.
