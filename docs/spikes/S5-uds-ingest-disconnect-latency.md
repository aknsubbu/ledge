# S5: Unix-socket ingest, disconnect detection, shim latency

Date 2026-11-26. Machine: Apple M2 Max, macOS 27.0.1, Swift 6.4.2, Hummingbird 2.29.0 (pinned, same `Package.resolved` as the root package), swift-nio 2.105.2, swift-service-lifecycle 2.13.0. Release builds, language mode 5.
Code: `spikes/S5/` (own SwiftPM package; the plan's Owns line says `spikes/s5`, this spike used `S5` as instructed). Raw evidence: `spikes/S5/out/` (gitignored by the root `.gitignore`; evidence files were added with `git add -f`).
Caveat: the machine was busy while measuring (load average 4.6 to 6.9, other spikes running), so absolute numbers are pessimistic. `out/env.txt`.

## Question

1. Does Hummingbird 2 over a Unix domain socket notice that the client died while a `PermissionRequest` response is being held (does the handler task get cancelled, or must the server heartbeat)?
2. Is the raw-POSIX hook shim fast enough (p95 < 30 ms with the app up, < 50 ms when it is down) and does it fail open on every failure mode (socket missing, stale socket file, listener that never replies)?
3. Do two `Application`s (UDS + 127.0.0.1 TCP) run in one `ServiceGroup`? What is the startup cost of a trivial Swift CLI?

## Procedure

- `s5-server` (`spikes/S5/Sources/s5-server`): `Application` #1 on `.unixDomainSocket(path:)` serving `POST /ingest/hook` (204 for non-decision events, held until released or a timeout for `PermissionRequest`), `Application` #2 on `127.0.0.1:47899` (`/ping`, `/state`, `/release`), both in one `ServiceGroup`. The hold has three implementations, chosen by `S5_HOLD_MODE`:
  - `plain`: collect the body, then loop sleeping 20 ms and checking `Task.isCancelled` (what a naive handler does).
  - `consume-wrap`: `request.body.consumeWithCancellationOnInboundClose { body in collect; hold }`.
  - `collect-then-wrap`: `request.body.collect`, then `request.body.withCancellationOnInboundClose { hold }`.
- `s5-shim` (`Sources/ShimCore` + `Sources/s5-shim`): Darwin only, hand-written HTTP/1.1 and hand-assembled JSON, `SO_NOSIGPIPE`, non-blocking connect bounded by `poll`, `SO_RCVTIMEO`/`SO_SNDTIMEO` re-armed against one overall deadline, never half-closes, always exits 0. Optional `--ancestry` (`proc_pidpath` parent walk), `--ps-tty` (`posix_spawn` of `ps -o tty=`), `--poll`, `--no-wait`, `--half-close`. `s5-shim-foundation` is the same shim building the envelope with `JSONSerialization`. `s5-trivial` and `s5-trivial-foundation` are startup baselines.
- Fakes (`fakes.py`): `stale` (bind, exit, leave the socket inode), `silent` (accept, read, never reply), `noaccept` (listen(0), never accept).
- Harness (`bench_*.py`, `common.py`): wall-clock spawn-to-exit with `perf_counter` around `subprocess.run`, about 2 KB JSON on stdin, 10 warm-up runs discarded, first exec reported separately, 200 runs per scenario (60 for scenarios that cost a full timeout per run). `/usr/bin/true` is the harness-overhead baseline. Disconnect trials: spawn the shim with a `PermissionRequest`, wait until `/state` shows the handler active, `kill -9` the shim (or let its own timeout fire), poll `/state` every ~3 ms until the handler is no longer active, record cancelled vs ran-to-completion.

## Evidence

### Disconnect detection (`out/disconnect_*.log|json`)

| Hold implementation | Trigger | Trials | Handler cancelled | Kill to cancel p50 / p95 / max | Never detected |
|---|---|---|---|---|---|
| `consume-wrap` | `kill -9` shim | 20 | 20 | 2.5 / 5.2 / 7.3 ms | 0 |
| `consume-wrap` | shim's own timeout exit | 10 | 10 | 2.3 / 3.6 / 3.7 ms | 0 |
| `collect-then-wrap` | `kill -9` shim | 5 | 5 | 4.9 / 7.2 / 7.4 ms | 0 |
| `collect-then-wrap` | shim's own timeout exit | 5 | 5 | 3.5 / 3.9 / 3.9 ms | 0 |
| `plain` (no wrapper) | `kill -9` shim | 10 | **0** | handler ran to the end of the hold (about 2.35 s remaining) | 10 of 10 |
| `plain` (no wrapper) | shim's own timeout exit | 5 | **0** | ran to end of hold | 5 of 5 |
| `consume-wrap` / `collect-then-wrap` | shim `shutdown(SHUT_WR)` after sending | 5 + 5 | 10 (cancelled at once) | n/a | 0 |
| `plain` | shim `shutdown(SHUT_WR)` | 5 | 0 | ran to end | 5 of 5 |

No server crash in any mode (the "edited body" `preconditionFailure` did not fire for `collect-then-wrap`). The server never needed a heartbeat write.

### Shim latency, wall ms spawn-to-exit, 200 runs (`out/latency_summary.txt`, `latency_raw.json`)

| Scenario | p50 | p95 | p99 | max |
|---|---|---|---|---|
| `/usr/bin/true` (harness baseline) | 2.1 | 2.6 | 4.5 | 5.6 |
| trivial Swift CLI, no Foundation | 4.4 | 8.7 | 13.2 | 80.7 |
| trivial Swift CLI, Foundation + `JSONSerialization` | 4.2 | 5.6 | 9.8 | 13.4 |
| **App up**, POSIX shim (204) | 5.3 | 10.4 | 14.5 | 14.9 |
| App up, POSIX shim + ancestry walk | 5.3 | 10.5 | 16.0 | 31.4 |
| App up, POSIX shim + `ps -o tty=` spawn | 7.4 | 13.7 | 16.5 | 23.6 |
| App up, POSIX shim + ancestry + `ps` (C1-like) | 6.8 | 13.2 | 20.8 | 28.1 |
| App up, Foundation shim (`JSONSerialization`) | 4.9 | 9.7 | 13.6 | 27.7 |
| App up, Foundation shim + ancestry + `ps` | 6.6 | 13.2 | 19.4 | 49.4 |
| **Down**: socket file missing | 4.6 | 8.5 | 11.1 | 12.5 |
| Down: socket file missing + ancestry + `ps` | 6.1 | 10.6 | 14.2 | 16.3 |
| Down: stale socket file, no listener (ECONNREFUSED) | 4.6 | 9.7 | 12.5 | 14.1 |

Across all 200-run rows: 0 non-zero exits, 0 runs that wrote to stdout (fail-open holds).

Listener that accepts and never replies (`out/latency_summary.txt`, `timeout_run.log`, `timeout2_run.log`), 60 to 100 runs each:

| Shim reply timeout | runs | wall p50 | p95 | p99 | max |
|---|---|---|---|---|---|
| 10 ms | 100 | 21.8 | 27.3 | 31.2 | 34.7 |
| 15 ms | 200 | 28.7 | 35.6 | 51.8 | 99.9 |
| 20 ms | 200 | 33.9 | 41.4 | 48.2 | 51.6 |
| 25 ms | 100 | 42.6 | 52.0 | 55.5 | 60.1 |
| 30 ms | 100 | 48.3 | 57.3 | 60.4 | 63.1 |
| 150 ms | 200 | 168.6 | 178.2 | 179.1 | 181.2 |

(`out/timeout2_run.log` is the 200-run pass for 15/20/150 ms; the 100-run rows are in `out/timeout2_run_100runs_earlier.log`. An earlier 100-run pass gave 20 ms p95 43.4 ms.)

The exit is always about timeout + 10 to 17 ms (timer coalescing; `poll()` instead of `SO_RCVTIMEO` gives the same overshoot, `timeout_run.log`). A listener that never calls `accept()` has two behaviours: connects queue in the backlog and the shim's read times out like the silent case (40 of 40 sequential runs took the full timeout, `out/timeout_run.log`); once the backlog saturates, connect fails fast with ECONNREFUSED (the last 30 runs of the earlier matrix, p50 5 ms in `out/latency_summary.txt`). Either way the shim exits 0 with empty stdout. The wait is always bounded and the shim always exited 0 with empty stdout; under load there were outliers up to about timeout + 75 ms (one 105 ms run at a 30 ms timeout, `timeout_run.log`).

First exec of a freshly copied (never executed) shim binary (`out/timeout_run.log`): 72, 50, 82, 26, 39, 28, 27, 29 ms; second exec 4.5 to 27 ms; third 4.5 to 10 ms. Every fresh binary pays a one-time 25 to 80 ms.

### Fire-and-forget does not work (`out/nowait_run.log`, `nowait_modes_run.log`)

A shim that sends the request and exits without reading the reply: the server handler ran for only 1 of 210 events (`consume-wrap`), 0 of 100 (`consume-wrap`, second run), 1 of 100 (`plain`). Wall time was the same as waiting for the 204 (p50 4.3 vs 4.5 ms), so it buys nothing and loses events.

### Two Applications in one ServiceGroup, shutdown, socket handling (`out/misc.json`, `misc_run.log`)

- UDS app answers `POST /ingest/hook` with 204; TCP app answers `GET /ping` from the same process; each 404s the other's routes. TCP binds `127.0.0.1:47899` only. UDS bind uses NIOPosix `ServerBootstrap` (`Server.swift` marks the NIO Transport Services UDS bind `preconditionFailure`).
- Socket file mode as created under umask 022: `srwxr-xr-x` (not 0600).
- SIGTERM with no request in flight: server exits within 500 ms and removes the socket file (`out/t.log`).
- **SIGTERM while a `PermissionRequest` is held: the `ServiceGroup` graceful shutdown waits for the handler.** `consume-wrap` with a 30 s hold was still running after 25 s (killed by the harness); `plain` with a 20 s hold exited at 20.03 s and the shim then received the `allow` that the handler produced. The wrapper does not cancel handlers on shutdown, only on inbound close.
- `kill -9` of the server leaves the socket file; a shim against it exits 0 empty (ECONNREFUSED, 31 us inner). Restarting the server over the stale file works (`cleanupExistingSocketFile: true`).
- A second server instance started on the same path binds without error and takes the path: the next shim request went to instance B (A handled 0), A keeps running, orphaned.
- A 131-byte socket path (limit 104 bytes in `sun_path`): the server process exits with return code 0 and only logs `Waiting on child channel: CancellationError()`. The real ingest path `~/Library/Application Support/Ledge/run/ingest.sock` is 84 bytes here (fits; a longer username or `LEDGE_HOME` in a deep temp dir may not).

## Answer table

| Question | Answer |
|---|---|
| Does the handler task get cancelled when the shim is `kill -9`ed mid-hold? | Yes, if the handler runs inside `request.body.consumeWithCancellationOnInboundClose { }` or `withCancellationOnInboundClose { }` (cancelled 40 of 40 trials; `kill -9` p50 2.5 to 4.9 ms, p95 about 5 to 7 ms). No if it is a plain `await`/sleep (0 of 15, runs to the end of the hold). |
| Does the server need heartbeat/write-probe bytes? | No. Inbound EOF is delivered by itself. |
| What must the shim never do? | Half-close (`shutdown(SHUT_WR)`) after sending (cancels the held approval at once) and send-then-exit without reading (the server drops the request: 1 of 210 handled). It must hold the connection open until it reads the 204/200. |
| Shim p95, app up | 10.4 ms POSIX; 13.2 ms with ancestry walk and `ps` spawn; 9.7 ms and 13.2 ms with Foundation. All under 30 ms. Foundation vs no Foundation is within noise; the `ps` spawn adds about 2 ms p50 and 3 ms p95. |
| Shim p95, socket missing / stale file | 8.5 ms / 9.7 ms (10.6 ms with ancestry + `ps`). Under 50 ms; exits 0, empty stdout, 200 of 200. |
| Shim, listener accepts and never replies | Bounded by the shim timeout, exit 0 and empty stdout. Wall = timeout + about 12 to 17 ms. p95 is 43 ms at a 20 ms timeout, 57 ms at 30 ms, 178 ms at 150 ms. The 50 ms bound of Review Focus #1 needs a reply timeout of about 20 ms or less for non-decision events. |
| Two `Application`s (UDS + TCP) in one `ServiceGroup`? | Yes. |
| Trivial Swift CLI startup | p50 4.4 ms (no Foundation) / 4.2 ms (Foundation + `JSONSerialization`), 2.1 ms for `/usr/bin/true`; first exec of a fresh binary 25 to 80 ms. |

## Decision

Applying the plan's decision rule:

1. **Disconnect detected: the T0.3 `IngestServerTests` mid-hold-cancellation test stands.** No `Network.framework`/GCD fallback and no 2 s write-probe is needed. The `IngestHandling` interface is unchanged. Condition: the Hummingbird route for `PermissionRequest` must run its wait inside `request.body.consumeWithCancellationOnInboundClose` (or `collect()` then `withCancellationOnInboundClose`; both verified). A plain `await` is never cancelled, so the T0.3 test double must be driven through the real route to catch that mistake. (Verified in source: the NIO Transport Services UDS bind is a `preconditionFailure`, so the UDS app must use the default NIOPosix bootstrap.)
2. **Shim p95 < 30 ms (10 to 14 ms): no change** to the shim's code path. The plan's fallback (no `JSONSerialization`, hand-assembled JSON) is not required; the `ps -o tty=` spawn fits the budget.

### CHANGE notes (the index and tracks should absorb these; none blocks starting C1/T0.3)

- **CHANGE (index Global Constraints / Review Focus #1, task C1):** "unreachable within 150 ms" and "silent listener at most 50 ms" cannot both hold with one timeout: exit time is timeout + about 15 ms. Use two bounds: connect/send bounded by 150 ms is fine (missing/stale sockets return in under 10 ms), but the wait for the 204 on non-decision events should be 20 ms (p95 43 ms measured), or relax Review Focus #1 to "at most 200 ms". The statusline wrapper and `PermissionRequest` are separate cases. Trade-off for C1: because the server drops a request whose client leaves before the handler is dispatched, a short wait makes async events lossy whenever the app stalls for more than the wait; with the app answering in about 1 ms this is acceptable.
- **CHANGE (C1 shim rules, add to `LedgeShimCore` tests):** no `shutdown(SHUT_WR)`; always read the reply before exiting (fire-and-forget loses events); `SO_NOSIGPIPE` plus an overall deadline loop (`SO_RCVTIMEO` is per call).
- **CHANGE (T0.3 / C2 shutdown):** quitting the app must resolve every pending approval (`decision: none`) before stopping the server, otherwise `ServiceGroup` shutdown waits for the full `approvalTimeoutSec`. Add a test. Add `ServiceGroupConfiguration.maximumGracefulShutdownDuration` (exists in swift-service-lifecycle 2.13.0) as a backstop so a stuck handler cannot hang app quit. Inferred, not separately probed: the socket file is already gone while shutdown waits (`sock_file_left: false` in `out/misc.json` even for the run that ended in SIGKILL), so new hooks fail open with ENOENT during that window.
- **CHANGE (T0.3):** validate the socket path is under 104 bytes at start and fail loudly (Hummingbird exits 0 with a misleading log); keep test temp dirs short (the session scratchpad is too long); `chmod 0600` the socket after bind (created 0755; the 0700 parent directory is what protects it during the window); take a single-instance lock (a second instance silently steals the path).
- **CHANGE (C4 installer, advisory):** after copying `~/.ledge/bin/ledge-hook`, exec it once (e.g. `--selftest`). The first exec of a new binary costs 25 to 80 ms, which would break the 50 ms budget on the first hook after each app update.
- **Not tested, flagged for the orchestrator:** with `PermissionRequest` a hung (accepting but silent) Ledge is indistinguishable from a legitimate hold, so Claude blocks until the hook `timeout` (`approvalTimeoutSec + 20`). A possible fix is for the server to flush response headers immediately (streamed body) so the shim can use a short timeout for first byte and a long one for the decision. That needs its own check against `withCancellationOnInboundClose` before it is adopted.

## Reproduce

```
cd spikes/S5 && swift build -c release
python3 bench_latency.py          # latency matrix, writes out/latency_*.{json,txt}
python3 bench_timeout.py; python3 bench_timeout2.py; python3 bench_nowait.py; python3 bench_nowait_modes.py
python3 bench_disconnect.py consume-wrap 20   # also: collect-then-wrap 5, plain 10
python3 bench_misc.py
```
