# Q3 performance budgets

The metric library passed its synthetic checks, including percentile selection,
strict CPU and RSS limits, and SSE duplicate detection. Those checks exercise
the arithmetic and event parser.

| Measurement | Target | Status |
|---|---|---|
| Headless and visible idle CPU | < 3% of one core | Blocked on isolated app launch. The sandbox refuses local binds. |
| App and WebKit peak RSS | < 300 MB | Blocked. Visible phase and WebKit accounting remain open. |
| Shim p95, app up | < 30 ms after spawn baseline | Blocked on Unix socket bind. |
| Shim p95, missing socket | < 50 ms after spawn baseline | PASS in two optimized standalone runs, 13.865 and 19.096 ms. |
| Shim p95, stale socket | < 50 ms after spawn baseline | Blocked on Unix socket bind. |
| Shim, accept without reply | Exit quietly within timeout | Blocked on Unix socket bind. |
| Statusline, missing socket | < 40 ms incremental p95 | PASS in two optimized standalone runs, 39.510 and 35.169 ms. |
| Statusline, app up | < 40 ms incremental p95 | Blocked on Unix socket bind. |
| System SSE | ≤ 1 update/s per client, zero consecutive equal values | Synthetic parser check passed. Live single-client and paired-client checks blocked. |
| Stalled paired client | Closes without blocking active clients | Open with L1 and T0.3. The current SSE response uses an unbounded per-connection queue. |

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
its budget. Final release-bundle measurements remain open.

The headless runner also failed its WebKit process preflight here because
the sandbox denies process enumeration. The shim runner supports
`--connected` with an isolated app bundle and `--socket-fixtures` for stale
and silent peer cases on a host that permits Unix socket binds.
