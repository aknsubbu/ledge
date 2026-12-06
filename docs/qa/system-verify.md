# System and Dev verification

The December 5 run used a headless debug build with I1 and its seeded temporary settings. The verification scripts compare the API slices with native macOS tools and exercise actions on disposable local processes and a temporary Git repository. The reference parser tests use synthetic fixtures shaped like macOS command output.

## System measurements

| Metric | Ledge | Reference | Tolerance | Result |
| --- | ---: | ---: | --- | --- |
| Idle CPU | 24.2% | 19.2% | ±8 points | PASS |
| Idle receive | 191,848 B/s | 129,213 B/s | ±50,000 B/s | FAIL |
| Idle transmit | 22,604 B/s | 16,494 B/s | ±50,000 B/s | PASS |
| Memory used | 23,192,829,952 B | 23,043,899,392 B | ±1,717,986,918 B | PASS |
| Memory total | 34,359,738,368 B | 34,359,738,368 B | Exact | PASS |
| Memory pressure | normal | normal | Exact | PASS |
| Disk total | 994,662,584,320 B | 994,662,584,320 B | ±1 GB | PASS |
| Disk free | 560,754,475,461 B | 530,630,098,944 B | −1/+50 GB | PASS |
| Load CPU | 68.0% | 67.5% | ±8 points | PASS |
| Load receive | 5,459 B/s | 19,724 B/s | ±50,000 B/s | PASS |
| Load transmit | 4,873 B/s | 6,204 B/s | ±50,000 B/s | PASS |

The free-space delta was +30,124,376,517 B. Reported swap was 3,072 MB total, 1,984.50 MB used and 1,087.50 MB free.

`BLOCKED B1` on idle receive in the first measured run. The check sampled Ledge before its first one-second sampling interval had elapsed, so the reference and Ledge windows could differ by a second during bursty traffic.

## Dev checks

| Check | First run |
| --- | --- |
| Disposable `yes` CPU sample | FAIL. Ledge 99.9%, `top` 60.9% against ±10 points. |
| Disposable HTTP listening, discovery and stop | PASS |
| Wrong start time, normal termination and forced termination | PASS |
| Protected PID guards | FAIL. The first run did not isolate the guard that failed. |
| Temporary Git repository dirty and clean transitions | PASS |

Startup audit separately observed a pre-existing `ProcessCommandRunner` crash when stopping a running Git or `lsof` subprocess. That affected B3 and B4 teardown. The standalone I2 harness uses temporary settings and repositories throughout.

The repeat reproduced the CPU difference (`99.9%` versus `61.6%`). The disposable Ledge PID and PID 1 guards returned HTTP 403 with `denied`. The root-owned PID remained live, but Ledge returned HTTP 200 with `notFound`. B2 currently requires a readable task-info record before checking UID. The repeat also passed disposable server stop, stale/normal/forced process handling and disposable Git transitions.

- `BLOCKED B2` on CPU parity and the foreign-owner error contract. A regular user ran all guard checks. The script refuses root execution.
- The shared subprocess cancellation fix landed separately as `8005304`.

## System repeat on the integrated build

The repeat used the debug binary from `a63dea0` and took the first Ledge sample after the first full sampling interval.

| Metric | Ledge | Reference | Tolerance | Result |
| --- | ---: | ---: | --- | --- |
| Idle CPU | 30.1% | 29.6% | ±8 points | PASS |
| Idle receive | 12,750 B/s | 11,325 B/s | ±50,000 B/s | PASS |
| Idle transmit | 7,839 B/s | 7,632 B/s | ±50,000 B/s | PASS |
| Memory used | 22,922,936,320 B | 22,813,540,352 B | ±1,717,986,918 B | PASS |
| Memory total | 34,359,738,368 B | 34,359,738,368 B | Exact | PASS |
| Memory pressure | normal | normal | Exact | PASS |
| Disk total | 994,662,584,320 B | 994,662,584,320 B | ±1 GB | PASS |
| Disk free | 560,503,648,709 B | 530,380,242,944 B | −1/+50 GB | PASS |
| Load CPU | 60.2% | 61.1% | ±8 points | PASS |
| Load receive | 7,159 B/s | 8,511 B/s | ±50,000 B/s | PASS |
| Load transmit | 5,627 B/s | 6,237 B/s | ±50,000 B/s | PASS |

The aligned System repeat passed every tolerance. The Dev runs used the earlier I1 worktree binary, before the shared cancellation fix. An additional run against a deliberately concurrent separate build has not been recorded.

## December 6 B2 follow-up

All Dev checks passed against a fresh isolated debug app. Ledge reported
99.9% for the disposable `yes` process and `top` reported 100.1% after
four samples at two-second intervals. The earlier discrepancy came from
the startup samples in `top`; the production CPU calculation is unchanged.

The foreign-owner check now returns HTTP 403 with `denied` when full
task metrics are restricted and the short BSD identity identifies another
owner. No signal is delivered on that path. Unknown PIDs still return
`notFound`. The stale PID, quit and force cases, disposable HTTP server,
and temporary Git transitions all passed.
