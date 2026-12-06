# Q2 defensive security review

**Release gate open.** The source review found an unbounded per-client SSE
queue. Socket-backed policy validation was blocked by the sandbox. The
checks below concern source and isolated fixtures.

| ID | Result | Owner | Evidence |
|---|---|---|---|
| S-01 | Source reviewed, HTTP check blocked | T0.3 | Host, exact Origin, POST marker and session-only bearer checks in `LoopbackAuth`. |
| S-02 | Source reviewed, runtime permissions and peer test blocked | T0.3 | `IngestServer` and `Auth` check UID or manage private file modes. |
| S-03 | Partial | C2, C3, N4 | Approval handling logs metadata and usage stores numbers. Isolated sentinel persistence/log check remains open. |
| S-04 | Fixture coverage | C5, B4 | Terminal input validation and exact tty selection, plus the settings-owned restart command. |
| S-05 | Fixture coverage | B2, B3 | Stop and terminate re-read the process identity and start time before dispatch. |
| S-06 | Fixture coverage | C4 | `InstallerServiceTests` uses synthetic settings for apply, backup, edit conflicts and uninstall. The I3 route preview is blocked. |
| S-07 | Source reviewed, HTTP check blocked | T0.3 | Static path components are decoded and validated. Resolved paths must stay inside the UI root. Asset lookup uses its provider registry. |
| S-08 | PASS | N5 | Adapter license present and pin matches P2. |
| S-09 | PASS source, dependency audit pending | T0.1 | All resolved Swift revisions are pinned and the UI lockfile is present. |
| S-10 | PASS source, release signing pending | T0.1 | Exact allowlist and altered-fixture rejection. |
| S-11 | Source reviewed, HTTP check blocked | T0.3 | Session cookie sets HttpOnly and SameSite=Strict. |
| S-12 | Partial, live listener and outbound checks blocked | L1, T0.3 | Loopback policy and LAN interface filter reviewed. |
| S-13 | Source reviewed, GUI verification pending | I5 | WebKit navigation stays on the exact app origin. User-activated external HTTP(S) links open in the browser. |
| S-14 | Partial | C1 | Shim fallback and statusline handling inspected. Full socket and shutdown cases remain open. |
| LAN policies | Partial | L1, L2 | Auth gates scope, pairing consumes codes and rate-limits failures, revoke closes streams, and LAN redaction and TLS warning have fixtures. Live checks were blocked. |
| LAN pairing QR | PASS on review rerun | L1 | `LANServiceTests/testPairingStartAndCancelUpdateSliceAndReturnOffer` passed with local socket access. The earlier scheduled run returned no PNG asset. |
| LAN SSE | **Open, High** | L1, T0.3 | [SSE.swift](../../Sources/LedgeServer/SSE.swift) creates an unbounded stream per client. The producer can continue queuing frames when the response writer is blocked. No queue or write deadline was found in this response path. |

For the SSE finding, recheck with the W4 Q3 stalled-client case against a
temporary paired fixture after bounding the per-client buffer. Confirm that
the stalled connection closes, active clients continue receiving updates,
and RSS stays below budget.

The altered-entitlement negative control uses a standalone synthetic plist.
The W4 mock-server authentication control, live peer-UID check, outbound
inventory, dependency audit and release-signature inspection are pending.

The sequential defensive Swift selection ran 122 tests. It recorded 119
passes, two skipped opt-in live tests, and the initial QR fixture failure.
The selected checks covered simulated process guards, installer lifecycle,
Terminal drivers, approval reaping, auth policy helpers and LAN redaction,
pairing and address filtering.
