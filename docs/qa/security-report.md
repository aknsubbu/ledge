# Q2 defensive security review

**Release gate open.** The per-client SSE queue finding is resolved.
Socket-backed policy checks ran on temporary loopback and Unix listeners.

| ID | Result | Owner | Evidence |
|---|---|---|---|
| S-01 | PASS runtime fixtures | T0.3 | `AuthTests` and `LoopbackAuthTests` cover host, origin, POST marker and session-only bearer policy. The mock negative control exposed all 25 slices without authentication. The signed app returned 401 without a cookie and the complete snapshot with the fixture cookie. |
| S-02 | PASS runtime fixtures | T0.3 | `IngestServerTests` and `AuthTests` cover peer UID and private socket, token and runtime file modes. |
| S-03 | Partial | C2, C3, N4 | The signed app passed a Claude fixture marker scan of the temporary persisted state and app log. Clipboard and system-wide log review remain open. |
| S-04 | Fixture coverage | C5, B4 | Terminal input validation and exact tty selection, plus the settings-owned restart command. |
| S-05 | Fixture coverage | B2, B3 | Stop and terminate re-read the process identity and start time before dispatch. |
| S-06 | Fixture coverage | C4 | `InstallerServiceTests` uses synthetic settings for apply, backup, edit conflicts and uninstall. The I3 socket-backed fixture preview passed during merge review. |
| S-07 | PASS runtime fixtures | T0.3 | `AuthTests` and `UIServerTests` cover path validation, the configured static root and asset lookup. |
| S-08 | PASS | N5 | Adapter license present and pin matches P2. |
| S-09 | PASS dependency audit | T0.1 | All resolved Swift revisions are pinned. December 6 npm audit reported zero advisories, and OSV returned none for the 24 pinned Swift Git revisions. |
| S-10 | PASS local release signing | T0.1 | Fresh arm64 release signed with Ledge Dev Local. Deep strict verification passed. Hardened runtime and the exact entitlement allowlist were verified. |
| S-11 | PASS runtime fixtures | T0.3 | The loopback session route tests verify HttpOnly and SameSite=Strict. |
| S-12 | Default listener audit passed | L1, T0.3 | `lsof` found only the configured localhost port on the signed isolated app. The default app had only loopback endpoints. A five-minute `nettop` audit with a temporary weather city observed one non-loopback endpoint on TCP 443, matching the DNS result for `api.open-meteo.com`. The weather slice reported `ok`. Private-interface fixtures passed. The physical LAN audit remains open. |
| S-13 | Source reviewed, GUI verification pending | I5 | WebKit navigation stays on the exact app origin. User-activated external HTTP(S) links open in the browser. |
| S-14 | Partial | C1 | Shim fallback and statusline handling inspected. Socket-backed fixture timeout, disconnect, shutdown and statusline checks passed during merge review. Live Claude verification remains open. |
| LAN policies | Partial | L1, L2 | Auth gates scope, pairing consumes codes and rate-limits failures, revoke closes streams, and LAN redaction and TLS warning have fixtures. Socket-backed LAN tests passed on local fixtures. Physical device verification remains open. |
| LAN pairing QR | PASS on review rerun | L1 | `LANServiceTests/testPairingStartAndCancelUpdateSliceAndReturnOffer` passed with local socket access. The earlier scheduled run returned no PNG asset. |
| LAN SSE | **Fixed and verified** | L1, T0.3 | [SSE.swift](../../Sources/LedgeServer/SSE.swift) caps each outgoing queue at 32 frames. Queue overflow or a blocked write reaching 30 seconds closes that client's transport. |

The SSE regression uses real loopback sockets. Queue overflow dropped a
stalled paired fixture while another paired fixture and a loopback client
kept receiving updates. A separate loopback test verified transport closure
at the injected 30-second write deadline. Paired-device revoke and
listener removal also passed. The paired-client RSS measurement remains Q3
work.

All 121 server tests passed in the serial Swift suite, including the
local HTTP and Unix socket policy fixtures. The signed release bundle also
passed seven socket-backed Claude fixture scenarios and the installer preview,
which left the fixture settings byte-identical. The altered-entitlement
negative control uses a synthetic plist. The interactive clipboard and
system-wide log review and physical LAN listener audit remain open.

## December 26: what a paired device can reach

A read-through of every route, action, data slice and stored file that a
device on the network can get to.

| Finding | Severity | State |
|---|---|---|
| A View-only device could fetch saved screen grabs, whose names can be guessed. | Medium | Fixed: only a Control device can fetch them. `LANAuthTests.testScreenGrabsNeedControl`. |
| LAN traffic is unencrypted unless HTTPS is turned on. | High | **Open, High**. The Mac can now turn it on with a certificate Ledge makes; it is off by default and not yet tried on a real iPad. |

Current behaviour, not yet decided on, and worth knowing before pairing a device:

- **View only still receives a lot**: window titles, the note, calendar and
  reminders, full repository paths, and the commands and file contents in
  approval requests. Clipboard history is sent to Control devices only
  (decided December 26, `LANRedactionTests.testClipboardHistoryNeedsControl`).
- **Control is close to sitting at the Mac**: it can approve commands, type into
  Claude sessions, start new ones, end processes and push repositories. It
  cannot change settings, install hooks, grant permissions or manage devices.
  The list of blocked actions is a deny list, so a new action is open to Control
  devices unless it is added there.

Ledge's own certificate is signed by an authority made for this Mac alone. The
authority's key is never written to disk, so trusting it on the iPad does not
let anyone sign further certificates.

Unpaired devices reach only the pairing page, its static files and the pairing
request itself. A pairing code lasts five minutes, and is thrown away after five
wrong guesses from one address or ten in all.

`scripts/security-check.sh` passed and `npm audit` reported no vulnerabilities.
The Swift dependency advisory check, the log review and the physical network
audit were not repeated.
