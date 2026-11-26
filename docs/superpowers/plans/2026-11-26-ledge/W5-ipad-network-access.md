# W5 — iPad / Network Access (P4, L1, L2, L3, I6)

Index: `../2026-11-26-ledge-mac-app.md` (read first, especially §1.5, §3.2 `lan`/`timer`, §3.3 `lan.*`, §3.8 and Review Focus #6). Block format as in `W0-foundation-contract-spikes.md`. Swift Testing for Swift, Vitest for UI.

**Frozen files stay frozen.** No W5 task edits `Composition.swift`, `Routes.swift`, `ui/src/widgets/registry.ts` or `ui/src/screens/index.ts`. T0.3 already builds `ListenerRegistry`, `AuthPolicy`, `LoopbackAuth` and a stub `LANService` (`Sources/LedgeServer/LAN/LANService.swift`, already listed in `Composition`) that **L1 fills in** (keep T0.3's init signature; every new dependency is a defaulted init parameter). U1 creates stub files `ui/src/screens/settings/ipad/IPadAccess.tsx` and `ui/src/screens/pair/Pair.tsx` that **L2 overwrites**. LAN routes (`GET /pair`, `POST /lan/pair`) are mounted through `ListenerSpec.extraRoutes`, never in `Routes.swift`.

**Contract recap (authoritative text: index §3.8)**
1. **Pairing:** started on the Mac only (`lan.pairing.start{scope}`); 6-digit single-use code, 5-minute TTL; 5 wrong attempts from one IP lock that IP for 10 min and invalidate the code; `POST /lan/pair` sets `ledge_device` (`HttpOnly; SameSite=Lax; Path=/; Max-Age=31536000`); only `SHA-256(token)` is stored in `devices.json` (0600).
2. **Scopes:** `control` may POST actions; `view` reads only (`GET /api/snapshot|events|assets`), every action is `403 denied`; per-device limit 20 actions/s.
3. **Loopback-only set:** `settings.set`, `claude.install.*`, `permissions.*`, `lan.*` are denied to every LAN device, including `control`.
4. **Redaction (`PairedDeviceAuth.filter`):** `lan` → `{enabled}`; `settings` drops `pinnedServers[].startCommand/logPath`, `scanRoots`, `repoOpener`, `lan`, focus shortcut names; approval `cwd` is basename-only.
5. **TLS:** plain HTTP by default with a standing warning; optional HTTPS from `settings.lan.tls` (HummingbirdTLS) gives the PWA a secure context (Wake Lock).
6. **Mode switching:** `settings.ui.mode` window/network/both via loopback `settings.set`; `LANService` adds/removes one listener per private-range interface address live (`window` removes all and closes streams); `UIModeController` (I5) shows/hides the window.

**Order:** P4 (human, parallel with everything) · L1 after T0.3 · L3 after U1 · L2 after U1+U10+L1 interfaces (+ L3 interfaces, mocked) · I6 last. Merge order L1, L3, L2, I6. **Network test rule:** unit and HTTP tests use in-process `HummingbirdTesting` (`.router`) or bind `127.0.0.1:0` through the real `ListenerRegistry`, and an `InterfaceEnumerating` fake for everything address-related; anything that binds a real LAN address needs `LEDGE_LIVE_TESTS=1`.

---

## P4 — iPad Safari over the LAN
**Wave** 5 · **Depends** T0.1 (dev cert script), the user's iPad on the same Wi-Fi · **Model** sonnet (+ **human with the iPad, ≈ 15 min**) · **Owns** `spikes/p4/**`, `docs/spikes/P4-*`

**Question:** which assumptions in index §3.8/§3.7 hold on a real iPad: `.local` resolution, SSE survival across lock/background, cookie persistence in Safari vs Home-Screen standalone, Wake Lock on HTTP vs HTTPS, Pencil pressure, macOS firewall prompt, latency?

**Files — Create:** `spikes/p4/server.mjs` (Node ≥ 22, built-ins only; `--bind <ip> --port 47890 [--cert --key]`; refuses to start on `0.0.0.0`, `::` or a non-private address), `spikes/p4/public/{probe.html,manifest.webmanifest}`, `spikes/p4/fwprobe/main.swift` (binds the LAN address, accepts, closes; built twice, ad-hoc and `Ledge Dev Local` signed), `spikes/p4/RUNBOOK.md`, `spikes/p4/analyze.mjs` (prints the answer table from `spikes/p4/out/`), `docs/spikes/P4-ipad-safari-lan.md`.

**Server endpoints:** `GET /` probe page; `POST /log` (appends `{ts,…}` to `out/client.jsonl`); `GET /sse` (`text/event-stream`, `data: {n,ts}` every 1 s, `: ping` every 5 s; logs `sse-open <id> <ts>` and `sse-close <id> <ts> <reason>` to `out/server.log`); `GET /ping` → 204; `GET /set-cookie` (`p4=<rand>; Path=/; SameSite=Lax; HttpOnly; Max-Age=31536000`); `GET /whoami` → `{cookie:boolean}`. The page reads SSE with `fetch` + `ReadableStream` (what U1 does), not `EventSource`.

**Procedure (agent prepares everything; the human only taps):**
1. Agent: `which mkcert tailscale` (record both; if neither exists, HTTPS rows are `untested`), `ipconfig getifaddr en0`, `scutil --get LocalHostName`, `/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate` (read-only; never change firewall state; if off, firewall rows are `untested — firewall disabled`). Start the server on the private address. RUNBOOK step 0: iPad Safari opens `http://<ip>:47890` and the page shows `server hello`; stop if not.
2. Page logs once on load and on interaction: `pointerType/pressure/tiltX` per `pointermove` (Pencil scribble box), `touchstart/touchend` counts, `visualViewport.{width,height,scale}`, `devicePixelRatio`, safe-area insets (probe div with `padding: env(safe-area-inset-*)`, read via `getComputedStyle`), `isSecureContext`, `'wakeLock' in navigator` and the result of `navigator.wakeLock.request('screen')`, plus a **video keep-awake fallback** (`canvas.captureStream()` → muted looping `<video playsinline>`) whose `play()` result is logged.
3. SSE: open stream; hold 30 s; **lock the iPad 60 s**; unlock; **switch to another app 60 s**; return. Log for each: `visibilitychange`, whether bytes resumed without reload, gap length. Server log gives close/reopen times.
4. Cookie matrix (exact order): in Safari tab `/set-cookie` then `/whoami`; force-quit Safari, reopen `/whoami`; **Add to Home Screen**; launch standalone → `/whoami` (cookie set *before* install); in standalone call `/set-cookie`, force-quit the standalone app, relaunch → `/whoami` (cookie set *inside* standalone). Also store `localStorage.p4` in both contexts and read back.
5. Names: iPad Safari to `http://<LocalHostName>.local:47890` vs raw IP; record which works, and whether iPadOS shows a "Local Network" prompt.
6. Latency: 50 sequential `fetch('/ping')`, log p50/p95/max (`performance.now()`), Wi-Fi band noted.
7. Firewall: run `fwprobe` ad-hoc-signed, then `Ledge Dev Local`-signed (`codesign -s`), binding the LAN address; record whether macOS shows "accept incoming connections" for each (the human clicks Allow/Deny; agent prints the `socketfilterfw --listapps` entry afterwards). Skip with `untested` if the firewall is off.
8. HTTPS (only if mkcert or tailscale exists): `mkcert -install` and the iPad CA trust profile (Settings → General → About → Certificate Trust Settings), or `tailscale cert <host>`; rerun step 2 over `https://` and record `isSecureContext`, Wake Lock result, video fallback. Also leave the video fallback running with Auto-Lock set to 30 s for 2 min: did the screen stay on?

**Answer table (fill in `docs/spikes/P4-*.md`: Probe · Observation · Evidence path · Rule hit):** rows P4-1 `.local` vs IP; P4-2 SSE after lock; P4-3 SSE after backgrounding; P4-4 cookie set in Safari then present in standalone; P4-5 cookie set in standalone persists across force-quit; P4-6 `localStorage` persistence in standalone; P4-7 Wake Lock on HTTP; P4-8 Wake Lock on HTTPS; P4-9 video fallback keeps screen awake; P4-10 Pencil `pressure` > 0 and varies, `tiltX`; P4-11 safe-area insets and `visualViewport` in landscape standalone; P4-12 firewall prompt unsigned vs signed; P4-13 latency p50/p95; P4-14 Local Network prompt.

**Decision rules (write the chosen branch into the doc and, if a contract line moves, a `CHANGE-P4.md`):**
- **(a)** `.local` fails (P4-1) → pairing URL and QR use the raw IP (`LANPolicy.pairingHost = .ip`), and the Settings card (L2) shows both URLs with the IP first. Works → `.local` first, IP second.
- **(b)** SSE does not survive lock or backgrounding (P4-2/3) → L3's `onResume` reconnect is **mandatory**, and the order is fixed: snapshot refetch first, SSE reopen second. Survives → keep the same code path (cheap) but drop the banner delay to 3 s unchanged.
- **(c)** Cookie lost in standalone (P4-4 and/or P4-5 fail) → fallback credential. **L1 changes:** `LANPolicy.acceptBearerDeviceToken = true`; `PairedDeviceAuth.authorize` accepts `Authorization: Bearer <deviceToken>` as an alternative to the cookie **only together with `X-Ledge: 1`**; `POST /lan/pair` returns `data.token` when the request carries `X-Ledge-Bearer: 1`. **L3 changes:** `PWA_BEARER_FALLBACK = true` in `lib/pwa/credential.ts`; the token is kept in `localStorage['ledge.device.v1']` and `installBearerFetch()` adds the header to same-origin `/api/*` and `/lan/*` requests. Only P4-4 failing (pre-install cookie not copied) → keep cookie, and L2's Settings copy plus `docs/qa/ipad-checklist.md` say "Add to Home Screen first, then pair inside the installed app" (Pair page has a manual code field).
- **(d)** Wake Lock absent over HTTP (P4-7) → L3 ships the video fallback (technique chosen by P4-9: `captureStream` if it keeps the screen on, else bundled `ui/public/keepawake.mp4`), and L2's "This device" panel recommends TLS. Present over HTTP → no recommendation.
- **(e)** Pencil `pressure` absent or constant (P4-10) → L2 shows nothing extra, but a one-line note goes to U7's owner: `pressureToWidth` already falls back to 2.5 px; record "Pencil width fixed" in `ipad-checklist.md`.
- **(f)** p95 latency > 100 ms (P4-13) → informational note for I6 (stroke drawing is local, so no change).

**Acceptance:** `docs/spikes/P4-ipad-safari-lan.md` has all 14 rows filled (or `untested` with reason) and one decision line per rule (a)–(f); `git status` shows no changes outside Owns; the server was bound only to the private address.

---

## L1 — LAN listener, pairing, device store, scopes, redaction
**Wave** 5 · **Depends** T0.3 (needs `ListenerRegistry`; S4 only for firewall/signing notes) · **P4 decisions** (a) `LANPolicy.pairingHost`, (c) `LANPolicy.acceptBearerDeviceToken`, both defaulted (`.hostnameThenIP`, `false`) and covered by tests either way, so L1 may start before P4 · **Model** sonnet · **Owns** `Sources/LedgeServer/LAN/**`, `Tests/LedgeServerTests/LAN*`, `Tests/LedgeServerTests/Fixtures/tls/**`

**Files — Create** (all under `Sources/LedgeServer/LAN/`): `LANService.swift` (fills T0.3's stub), `LANInterfaces.swift`, `PathMonitoring.swift`, `ListenerManaging.swift`, `PairingManager.swift`, `DeviceStore.swift`, `PairedDeviceAuth.swift`, `HostAllowList.swift`, `Redaction.swift`, `LANRoutes.swift`, `QRAssetProvider.swift`, `LANPolicy.swift`. Tests: `LANInterfaceSelectorTests, LANPairingTests, LANDeviceStoreTests, LANAuthTests, LANRedactionTests, LANServiceTests, LANRevokeStreamTests, LANTLSTests`.

**Interfaces — Consumes:** `ListenerRegistry`/`ListenerSpec{id,bind,auth,extraRoutes,tls}`, `AuthPolicy`, `RequestInfo`, `AuthDecision` (T0.3); `Hub.settings()/settingsChanges()/publish/registerAsset/perform`, `LedgeClock`/`ManualClock`, `Paths` (§3.4); `SettingsSlice.ui.mode`, `.lan.{port,hostnames,tls}`; `SliceEnvelope` here means the type-erased envelope (`data: JSONValue?`) that `Hub.snapshot()` returns. **Produces:**
```swift
public struct LANInterface: Equatable, Sendable { public enum Family: String, Sendable { case ipv4, ipv6 }; let name: String; let address: String; let family: Family }
public protocol InterfaceEnumerating: Sendable { func current() -> [LANInterface] }   // SystemInterfaces: getifaddrs, IFF_UP, not loopback
public struct InterfaceSelector { public static func eligible(_ all: [LANInterface]) -> [LANInterface]; public static func isPrivate(_ address: String) -> Bool }
public protocol PathMonitoring: Sendable { func changes() -> AsyncStream<Void> }       // NWPathMonitor adapter; fake in tests
public protocol ListenerManaging: Sendable { func add(_ s: ListenerSpec) async throws; func remove(_ id: String) async }  // ListenerRegistry conforms via extension in this dir
public enum DeviceScope: String, Codable, Sendable { case control, view }
public struct Device: Codable, Equatable, Sendable { let id, name: String; let scope: DeviceScope; let pairedAt: Int; var lastSeenAt: Int?; var lastIp: String? }
public final class DeviceStore: @unchecked Sendable {   // lock-guarded: AuthPolicy.authorize is synchronous
  init(file: URL, clock: LedgeClock, onRevoke: @escaping @Sendable (String) -> Void)
  func add(name: String, scope: DeviceScope) throws -> (device: Device, token: String)
  func lookup(token: String) -> Device?; func revoke(id: String) throws; func rename(id: String, name: String) throws
  func touch(id: String, ip: String); var all: [Device] { get }
}
public struct PairingOffer: Equatable, Sendable { let code: String; let expiresAt: Date; let scope: DeviceScope }
public enum PairingError: Error, Equatable { case invalid; case lockedOut(retryAfter: Int) }
public actor PairingManager {
  init(clock: LedgeClock, devices: DeviceStore, rng: any RandomNumberGenerator & Sendable = SystemRandomNumberGenerator(), failureFloor: Duration = .milliseconds(150))
  func start(scope: DeviceScope) -> PairingOffer; func cancel(); var active: PairingOffer? { get }
  func redeem(code: String, ip: String, deviceName: String) async throws -> (device: Device, token: String)
}
public struct PairedDeviceAuth: AuthPolicy { init(devices: DeviceStore, hosts: HostAllowList, clock: LedgeClock, tls: Bool, policy: LANPolicy = .current) }
public struct HostAllowList { init(port: Int, addresses: @escaping () -> [String], hostnames: @escaping () -> [String]) ; func allows(_ hostHeader: String) -> Bool }
public final class LANService: LedgeService {  // name "lan"
  init(registry: ListenerManaging, interfaces: InterfaceEnumerating = SystemInterfaces(), path: PathMonitoring = NWPathMonitorAdapter(), clock: LedgeClock = SystemClock(), hostname: @escaping @Sendable () -> String = { localHostName() })
}
```
**Rules fixed here:**
- `isPrivate` accepts `10/8`, `172.16/12`, `192.168/16`, `169.254/16`, `100.64/10`, IPv6 `fc00::/7`; everything else is rejected, including `0.0.0.0`, `::`, `127/8`, `::1`, `fe80::/10` (needs a zone id; §3.8 lists only ULA), global IPv6.
- `eligible` also drops interface names `lo*`, `awdl*`, `llw*` (Tailscale `utun*` stays).
- Wrong, expired, already-used and "no offer active" are one error, `PairingError.invalid`, and every failure resolves only after `failureFloor` on the injected clock, so status and timing are identical.
- `LANPolicy.current` is the only place P4 flags live.
- The `Host`/`Origin`/`X-Ledge`/scope/loopback-only/rate-limit checks run in `authorize` (it sees method and path; `allows(action:)` and `filter` have no principal).
- `PairedDeviceAuth.authorize` lets these through **without** a cookie: `GET /pair`, `POST /lan/pair`, `GET /assets/**`, `GET /manifest.webmanifest`, icon files (iOS fetches the manifest without credentials); `GET /` and all `/api/*` without a valid device → 401.
- `GET /api/assets/qr/**` is denied (403) to every LAN device (the QR encodes a live code).
- Cookie gets `Secure` when `tls == true`.

- [ ] **Step 0: Read T0.3's `ListenerRegistry`, `ListenerSpec`, `AuthPolicy`, `RequestInfo`, `AuthDecision`, stub `LANService`.** If `AuthDecision` lacks `.allow(principal:)`, `.unauthorized`, `.forbidden(code:)`, `.tooManyRequests(retryAfter:)`, or `RequestInfo` lacks a way to register a stream-close callback, stop with `BLOCKED L1` and a `CHANGE-L1.md` (see gap 4).
- [ ] **Step 1: Failing tests** (each name carries its assertions):
  - `LANInterfaceSelectorTests`:
    - `testAcceptedTable`: `10.0.0.1`, `10.255.255.254`, `172.16.0.1`, `172.31.255.254`, `192.168.1.20`, `169.254.1.1`, `100.64.0.1`, `100.127.255.254`, `fd12:3456::1`, `fc00::1` all accepted.
    - `testRejectedTable`: `0.0.0.0`, `8.8.8.8`, `169.253.1.1`, `100.128.0.1`, `100.63.255.255`, `172.32.0.1`, `172.15.255.255`, `127.0.0.1`, `::`, `::1`, `fe80::1`, `2001:4860:4860::8888` all rejected.
    - `testInterfaceNamesFiltered`: `lo0`, `awdl0`, `llw0` dropped; `utun3` with `100.100.1.2` kept.
    - `testPropertyMatchesOracle`: 10 000 seeded random IPv4 and 2 000 IPv6 strings; `eligible` membership equals an independent numeric-range oracle written in the test.
  - `LANPairingTests`:
    - `testCodeIsSixDigitsZeroPadded` (injected RNG yields 42 → `"000042"`)
    - `testExpiresAfterFiveMinutes` (ManualClock +299 s ok on a fresh offer, +301 s → `.invalid`)
    - `testSingleUse` (second redeem `.invalid`, first returned a device)
    - `testFiveWrongAttemptsLockIPTenMinutesAndInvalidateCode` (5 wrong → 6th with the **correct** code → `.lockedOut(retryAfter: 600)`, still locked at +599 s, a new offer is needed and works at +601 s; other IP unaffected)
    - `testStartReplacesPreviousOffer`
    - `testCancelInvalidatesCode`
    - `testWrongCodeIndistinguishable` (wrong code, expired code, used code, no active offer all throw `.invalid` and none completes before `failureFloor` elapses on the ManualClock, all complete exactly after it)
    - `testRedeemStoresOnlyHash` (token never appears in `devices.json`).
  - `LANDeviceStoreTests`:
    - `testFileMode0600AndHashOnly` (file perms `0o600`, JSON contains 64-hex `tokenHash`, not the token)
    - `testLookupConstantTimeScansAll` (injected comparator counts calls == store size for hit and miss)
    - `testRevokeInvokesCallbackAndLookupFails`
    - `testTouchThrottledToOncePerMinute` (3 touches in 59 s → one write, `lastSeenAt` from the first; +61 s → second write)
    - `testCorruptFileBackedUpAndEmpty`
    - `testRenameTrimsAndRejectsEmpty` (`badRequest`).
  - `LANAuthTests` (in-process router with a `FakeHub`; paired `control` and `view` devices; allow-list `192.168.1.20:47822`):
    - `testUnpairedApiIs401`
    - `testGetPairAndPostLanPairAllowedUnpaired`
    - `testWrongHostEvilExample403` and `testRebindingHost127_0_0_1_403` (valid cookie, `Host: evil.example` / `127.0.0.1:47822`)
    - `testForeignOrigin403` (`Origin: http://evil.example`)
    - `testSameOriginAccepted`
    - `testPostWithoutXLedge403`
    - `testViewScopePostClaudeDecide403Denied` (body `{ok:false,error:{code:"denied"}}`, fake hub received 0 calls)
    - `testViewScopeCanGetSnapshotEventsAssets`
    - `testControlScopeLoopbackOnlySet403` (`settings.set`, `claude.install.apply`, `claude.install.uninstall`, `permissions.request`, `permissions.openSettings`, `lan.pairing.start`, `lan.device.revoke` each 403 `denied`, hub calls 0)
    - `testControlClaudeDecideForwarded` (hub receives `claude.decide` with the exact params)
    - `testControlTimerStartAllowed`
    - `testRateLimit21stActionIn1sIs429` (20 ok, 21st 429 with `Retry-After`, +1 s ok, GETs never counted)
    - `testQRAssetDenied403`
    - `testBearerIgnoredWhenPolicyOff` / `testBearerAcceptedWithXLedgeWhenPolicyOn` / `testBearerWithoutXLedge403`
    - `testSecureCookieOnlyWhenTLS`
    - `testHostAllowListFollowsInterfaceChanges` (provider returns a new address → accepted without rebuilding the policy)
    - `testHostnameDotLocalAndConfiguredHostnamesAccepted` (with port, IPv6 in brackets)
  - `LANRedactionTests`:
    - `testLanSliceForLANClientEqualsEnabledTrue` (`data == {"enabled":true}` from a full slice)
    - `testSettingsLosesPinnedServerSecrets` (`pinnedServers[].startCommand/logPath` removed, `key/label/port` kept)
    - `testSettingsLosesScanRootsRepoOpenerLanAndFocusShortcuts`
    - `testSettingsKeepsUiMode`
    - `testApprovalCwdBasenameOnly` (`/Users/me/Dev/ledge` → `ledge`; `detail` untouched)
    - `testSessionCwdBasenameOnly` (gap 7)
    - `testOtherSlicesUntouched`
    - `testFilterAppliedToSnapshotAndSSE` (router test: `GET /api/snapshot` and first SSE event both redacted).
  - `LANServiceTests` (fake registry recording `add/remove`, `ManualClock`, fake `InterfaceEnumerating`, fake `PathMonitoring`):
    - `testWindowModeAddsNoListener`
    - `testNetworkModeAddsOneListenerPerEligibleAddress` (3 interfaces, one is `8.8.8.8` → 2 specs, ids `lan-<address>`, port from settings)
    - `testModeSwitchWindowNetworkBothWindow` (adds, no-op on `both`, then removes all and closes streams)
    - `testPathChangeAddsNewAndRemovesGoneAddress`
    - `testPortChangeRebindsAll`
    - `testNeverListensOnIneligibleAddress` (property style: 500 generated interface sets across 20 reconciles; every `add` argument passes `isPrivate`)
    - `testPublishesLanSlice` (`enabled`, `port`, `urls` with hostname-then-IP order or IP-first per policy, `tls`, `devices`)
    - `testPairingStartAndCancelUpdateSliceAndReturnOffer` (`qrAssetId` resolves via `registerAsset("qr")` to PNG bytes starting `89 50 4E 47`; QR payload is `http://<host>:<port>/pair?c=<code>`)
    - `testDeviceRevokeRenameActions`
    - `testUnknownActionReturnsNil`
    - `testPairingStartWhileModeWindowIsInvalidState`.
  - `LANRevokeStreamTests` (real registry on `127.0.0.1:0`):
    - `testRevokeClosesThatDevicesSSEWithin1s` (two devices streaming; revoke A: A's stream ends ≤ 1 s, B's keeps receiving; A's next request 401)
    - `testWindowModeClosesAllStreams`
  - `LANTLSTests`:
    - `testUnreadableTLSPathsRefuseToStart` (slice `unavailable`, message exactly `TLS certificate unreadable`, `add` never called, no HTTP fallback)
    - `testValidTLSBuildsHTTPSSpecAndUrls` (fixture cert/key, `lan.tls == true`, urls start `https://`)
    - `testHTTPSHandshakeOnLoopback` (self-signed accepted via URLSession delegate, `GET /pair` → 200).
- [ ] **Step 2: Run** `swift test --filter LAN` → FAIL.
- [ ] **Step 3: Implement in this order:** `LANInterfaces`, `DeviceStore`, `PairingManager`, `HostAllowList`+`PairedDeviceAuth`, `Redaction`, `LANRoutes` (`GET /pair` serves `index.html` through T0.3's static helper; `POST /lan/pair {code,deviceName}` → `{ok:true,data:{deviceId,scope,token?}}` + `Set-Cookie`; failures `403 {ok:false,error:{code:"denied"}}`, lockout `429` + `Retry-After`), `QRAssetProvider` (`CIQRCodeGenerator`, level M, scaled to ≥ 512 px PNG), `LANService`. Replace the stub body only. **Run** → PASS.
- [ ] **Step 4: Live check (gated):** `LEDGE_LIVE_TESTS=1 swift test --filter LANLiveTests.testBindsOnlyPrivateInterfaceAddresses` starts `LANService` with `SystemInterfaces`, then asserts `lsof -nP -iTCP -sTCP:LISTEN` shows the LAN port only on `SystemInterfaces` addresses that pass `isPrivate`, never `*:<port>`.
- [ ] **Step 5: Commit** `feat(lan): listener lifecycle, pairing, device auth, scopes, redaction`.

**Acceptance:** `swift test --filter LAN` green; `swift build` green; no file outside Owns changed.
**Review Focus pins:** #6 (all named auth/pairing/revoke/bind tests above).

---

## L2 — iPad access UI: Settings card and `/pair` page
**Wave** 5 · **Depends** U1, U10, L1 interfaces (slice and action shapes), L3 interfaces (`lib/pwa/{wakeLock,credential}` signatures below, `vi.mock`ed in tests) · **Model** sonnet · **Owns** `ui/src/screens/settings/ipad/**`, `ui/src/screens/pair/**` (a carve-out of U10's `settings/**`; U10 must not touch `ipad/`)

**Files — Create/overwrite:** `ipad/{IPadAccess.tsx (default export, overwrites stub), ModeControl.tsx, PairingPanel.tsx, DevicesList.tsx, TlsPanel.tsx, ThisDevice.tsx, ipad.css, ipad.test.tsx}`, `pair/{Pair.tsx (default export, overwrites stub), deviceName.ts, pair.css, pair.test.tsx}`.

**Interfaces — Consumes:** slices `lan`, `settings`, `appinfo`; actions `settings.set`, `lan.pairing.start|cancel`, `lan.device.revoke|rename`; `useConfirm`, `toast`, `fmtClock`, `StatusGate` (U1); `lib/pwa/wakeLock` (`isVideoFallbackEnabled`, `setVideoFallbackEnabled`, `acquireWakeLock`) and `lib/pwa/credential` (`PWA_BEARER_FALLBACK`, `saveDeviceToken`). **Produces:** `defaultDeviceName(nav: {platform:string; maxTouchPoints:number}): string` (`MacIntel` + `maxTouchPoints > 1` → `"iPad"`, `iPhone` → `"iPhone"`, else `platform || "Device"`); `isLanClient(lan: SliceState<'lan'>): boolean` = data present and `port === undefined` (gap 13); `formatCode(c:string): string` (`"123456"` → `"123 456"`).

Behaviour:
- **Card "Display & iPad access"** on the Mac: radiogroup (roles `radio`, names "Window", "iPad", "Both") bound to `settings.ui.mode`; selecting calls `act('settings.set', {...settings.data, ui:{...settings.data.ui, mode}})` (full merged value, as U10); switching to Window while `lan.devices.length > 0` asks `useConfirm` first ("iPad clients will be disconnected"). Listener URLs from `lan.urls` each with a "Copy" button (`navigator.clipboard.writeText`, toast "Copied").
- **Pair a device:** scope radios "Control" (default) / "View only", button "Pair a device" → `lan.pairing.start`; panel renders from `lan.pairing` (survives reload): code large (`formatCode`), `mm:ss` countdown from `expiresAt` (1 s tick), QR `<img alt="Pairing QR code" src="/api/assets/qr/<qrAssetId>">`, "Cancel"; at 0 the panel shows "Code expired" and no QR; when `devices` grows, toast `Paired <name>`.
- **Devices:** row per device with name, scope badge ("Control"/"View"), "Last seen HH:MM" or "—", "Rename" (inline input → `lan.device.rename`), "Revoke" (`useConfirm` title `Revoke <name>?`, confirm label "Revoke" → `lan.device.revoke`).
- **TLS:** while `lan.enabled && !lan.tls` an amber banner `data-testid="lan-tls-warning"` with the exact text "Traffic on this network is not encrypted — use a trusted network or enable HTTPS"; cert and key path inputs plus "Additional hostnames" (comma list → `settings.lan.hostnames`); Save sends the full merged settings and is disabled unless both paths are filled or both empty; helper text names `tailscale cert` and `mkcert`. A non-ok `lan` slice (e.g. `TLS certificate unreadable`) renders through `StatusGate` with its message. **LAN client** (`isLanClient`): no mode control, pairing or devices; shows "Display mode, pairing and devices are managed on the Mac." and the **This device** panel (local "Keep screen on" switch via `setVideoFallbackEnabled`, wake-lock mode result, "Use HTTPS for a secure keep-awake" hint when the mode is `video` or `unavailable`).
- **`/pair` page:** reads `?c=`; with a code it auto-submits once (ref-guarded against StrictMode double effects) using `defaultDeviceName`; without one it shows a 6-digit numeric field (`inputMode="numeric"`) and an editable device-name field. Request: same-origin `POST /lan/pair`, headers `Content-Type: application/json` and `X-Ledge: 1` (plus `X-Ledge-Bearer: 1` only when `PWA_BEARER_FALLBACK`), body `{code,deviceName}`. Success → (`saveDeviceToken(data.token)` when present) → `location.replace('/')`. Errors: any `403` → "That code is wrong or has expired. Generate a new one on the Mac." (server cannot distinguish them, gap 14); `429` → "Too many attempts. Try again in mm:ss" counting down from `Retry-After`, submit disabled; network failure → "Can't reach Ledge". No other `fetch`.

- [ ] **Step 1: Failing tests** (fixtures via `fx('lan')`, `fx('settings')`; `respond` stub in the harness; `vi.useFakeTimers`):
  - `ipad.test.tsx`:
    - `rendersThreeModesWithCurrentChecked`
    - `choosingBothCallsSettingsSetWithFullMergedValue` (params equal `{...settings.ok.data, ui:{mode:"both"}}`)
    - `switchingToWindowWithDevicesConfirmsFirst` (declining → no `settings.set`)
    - `listenerUrlsHaveCopyButtons` (clipboard called with the url)
    - `pairStartsWithSelectedScope` (`lan.pairing.start` params `{scope:"view"}`)
    - `pairingShowsGroupedCodeQrAndCountdown` (`123 456`, img src `/api/assets/qr/qr-1`, `05:00` → after 61 s `03:59`)
    - `expiredCodeHidesQr`
    - `cancelCallsPairingCancel`
    - `devicePairedToast`
    - `deviceRowShowsNameScopeLastSeen` (`—` when `lastSeenAt` absent)
    - `renameCallsAction`
    - `revokeAsksConfirmThenCalls` (decline → no call)
    - `tlsWarningOnlyWhenEnabledAndTlsFalse` (absent when `tls:true` and when `enabled:false`; exact text asserted)
    - `tlsSaveDisabledUnlessBothPathsOrNone`
    - `unreadableTlsMessageShownViaGate`
    - `lanClientHidesModeControlAndShowsExplanation` (lan data `{enabled:true}` only)
    - `thisDeviceToggleCallsSetVideoFallback`.
  - `pair.test.tsx`:
    - `defaultDeviceNameTable` (`MacIntel`/5 touch → iPad
    - `MacIntel`/0 → `MacIntel`
    - `iPhone` → iPhone; empty → Device)
    - `autoSubmitsOnceWithCodeFromQuery` (one fetch, body `{code:"123456",deviceName:"iPad"}`, headers `X-Ledge: 1`, no `X-Ledge-Bearer` by default)
    - `successRedirectsToRoot` (`location.replace('/')`)
    - `wrongCodeShowsGenericMessage` (403)
    - `lockoutShowsCountdownAndDisablesSubmit` (429 `Retry-After: 600` → "Try again in 10:00", 61 s later `08:59`)
    - `networkFailureMessage`
    - `manualEntryWhenNoQuery`
    - `bearerFallbackSendsHeaderAndStoresToken` (flag mocked true, `saveDeviceToken` called with the returned token).
- [ ] **Step 2: Run** `npm --prefix ui test -- --run src/screens/settings/ipad src/screens/pair` → FAIL. **Step 3: Implement**, rerun → PASS, plus `npm --prefix ui run build`. **Step 4: Commit** `feat(ui): ipad access card and pair page`.

**Acceptance:** tests green; on the mock (`npm run dev:mock`) the card renders three modes and the pairing panel from a `lan` fixture with `pairing`.
**Review Focus pins:** #6 (LAN-client view has no pairing or mode controls; lockout and generic-error UX; the QR is only ever requested through the loopback-only asset kind).

---

## L3 — iPad client: PWA assets, safe areas, reconnect, Wake Lock, gesture guards
**Wave** 5 · **Depends** U1, P4 decisions (b) reconnect order, (c) `PWA_BEARER_FALLBACK`, (d) Wake Lock fallback technique · **Model** sonnet · **Owns** `ui/public/**`, `ui/src/lib/pwa/**`, `scripts/make-icons.mjs`

**Files — Create:** `ui/public/{manifest.webmanifest, apple-touch-icon.png (180), icon-source.svg, icons/{icon-192.png,icon-512.png,icon-maskable-512.png}}`, `scripts/make-icons.mjs`, `ui/src/lib/pwa/{wakeLock.ts, resume.ts, viewport.ts, gestures.ts, credential.ts, connection.ts, DisconnectBanner.tsx, PwaRuntime.tsx, index.ts}` with a `*.test.ts(x)` beside each, `ui/src/lib/pwa/indexHtml.test.ts`, `ui/src/lib/pwa/manifest.test.ts`.

**Interfaces — Consumes:** U1's `fitScale(w,h,designW=1152,designH=792)` (`app/fit.ts`), store, `ui/index.html` (U1 owns it and already contains `viewport-fit=cover`, `apple-mobile-web-app-capable`, `apple-mobile-web-app-status-bar-style` = `black`, `<link rel="manifest" href="/manifest.webmanifest">`, `<link rel="apple-touch-icon" href="/apple-touch-icon.png">`; **L3 edits no `<meta>`**). **Produces:**
```ts
export type WakeMode = 'wakelock' | 'video' | 'unavailable'
export function acquireWakeLock(env?: {nav?: Navigator; doc?: Document; storage?: Storage}): Promise<WakeMode>
export function isVideoFallbackEnabled(storage?: Storage): boolean    // key 'ledge.keepawake.video', default true
export function setVideoFallbackEnabled(on: boolean, storage?: Storage): void
export function onResume(cb: () => void, o?: {debounceMs?: number; doc?: Document; win?: Window}): () => void   // default 300
export type Insets = {top: number; right: number; bottom: number; left: number}
export function computeStageViewport(vv: {width: number; height: number}, ins: Insets): {width: number; height: number}
export function readSafeAreaInsets(doc?: Document): Insets
export function useStageViewport(): {width: number; height: number; scale: number}   // scale = fitScale(width, height)
export function installGestureGuards(el: HTMLElement): () => void
export function createConnectionMonitor(o: {probe: () => Promise<void>; setTimer?: typeof setTimeout; now?: () => number}): {subscribe(fn:(s:ConnState)=>void):()=>void; start():void; retryNow():void; stop():void}
export type ConnState = {online: boolean; showBanner: boolean; retryInMs?: number}
export const PWA_BEARER_FALLBACK: boolean   // false unless P4 rule (c) fired
export function saveDeviceToken(t: string): void; export function installBearerFetch(win?: Window): void
```
**The exact call U1's store makes (store itself is U1's; see gap 11):** `onResume(() => { void useStore.getState().resync() })` where `resync()` (a) aborts the open SSE reader, (b) awaits `GET /api/snapshot` and applies it, (c) reopens SSE, (d) resets backoff to 500 ms. `PwaRuntime` performs that wiring and also mounts the banner, the guards on `[data-stage]`, and calls `installBearerFetch()` when `PWA_BEARER_FALLBACK`.

- [ ] **Step 1: Failing tests.**
  - `wakeLock.test.ts` (fake `navigator`/`document`):
    - `usesNativeWakeLockWhenSecure` (`request('screen')` resolves → `'wakelock'`)
    - `reacquiresOnVisibleAfterRelease` (sentinel `release` event then `visibilitychange→visible` → second `request`)
    - `nativeRejectsFallsBackToVideo` (`NotAllowedError` → `'video'`, hidden `<video muted playsinline loop>` appended, `play()` called)
    - `noWakeLockApiUsesVideo` (insecure context, API absent → `'video'`)
    - `videoToggleOffReturnsUnavailable` (`setVideoFallbackEnabled(false)` → `'unavailable'`, no `<video>` created)
    - `videoPlayRejectionIsUnavailable`.
  - `resume.test.ts` (fake timers):
    - `visibilitychangeToVisibleFires`
    - `hiddenDoesNotFire`
    - `pageshowAndOnlineFire`
    - `burstOfThreeEventsWithin300msFiresOnce` (fires at +300 ms, not before)
    - `unsubscribeStopsCallbacks`.
  - `viewport.test.ts`:
    - `computeStageViewport({width:1180,height:820},{top:0,right:0,bottom:20,left:0})` → `{1180,800}`; insets larger than viewport clamp to 0; scale for that case equals `fitScale(1180,800)` (≈ 1.0101, i.e. `800/792`)
    - `useStageViewport` updates on `visualViewport` `resize` and `scroll`, falling back to `window.inner*` when `visualViewport` is absent.
  - `gestures.test.ts` (events created with `new Event(type,{bubbles:true,cancelable:true})`, `touches` defined by `Object.defineProperty`):
    - `gesturestartAndChangePrevented`
    - `twoFingerTouchmovePrevented`
    - `singleFingerTouchmovePreventedOutsideAllowScroll` and `…NotPreventedInsideDataAllowScroll`
    - `contextmenuPreventedOnStageButNotInContentEditableOrInput`
    - `selectstartSameRule`
    - `stylesAppliedAndRemovedOnTeardown` (`-webkit-touch-callout:none`, `user-select:none`, `overscroll-behavior:none`, `touch-action:manipulation` on the element and `document.body`)
  - `connection.test.tsx` (fake timers, `probe` stub):
    - `noBannerBefore3sOfFailure` (fails at t=0, banner false at 2999 ms, true at 3000 ms, text "Disconnected from Mac — retrying")
    - `countdownTextDecrements` ("Retrying in 2s" → "1s", backoff 500/1000/2000/4000/8000/8000 ms as U1)
    - `clearsWhenProbeSucceeds`
    - `retryNowProbesImmediately`
    - `offlineEventShowsBannerAfter3s`
    - `bannerButtonMeets44pxTarget`.
  - `credential.test.ts`:
    - `installBearerFetchAddsAuthorizationForSameOriginApiOnly` (cross-origin untouched; header absent when no token)
    - `noOpWhenFlagFalse`.
  - `manifest.test.ts`:
    - `manifestFields`: parses `ui/public/manifest.webmanifest`; `name == "Ledge"`, `display == "standalone"`, `orientation == "landscape"`, `theme_color == background_color == "#000000"`, `start_url == "/"`.
    - `iconsExistWithDeclaredSizes`: 192 and 512 `purpose:"any"` plus a 512 `purpose:"maskable"`; every `src` exists under `ui/public`; PNG IHDR width/height equal the declared `sizes`; `apple-touch-icon.png` is 180×180.
  - `indexHtml.test.ts`: `indexHtmlHasIosMetas` — `ui/index.html` contains `viewport-fit=cover`, `apple-mobile-web-app-capable`, `apple-mobile-web-app-status-bar-style` with `black`, the manifest link and the touch-icon link (failure → `BLOCKED U1`).
- [ ] **Step 2: Run** `npm --prefix ui test -- --run src/lib/pwa` → FAIL. **Step 3: Implement.** `make-icons.mjs` rasterises `icon-source.svg` with `@resvg/resvg-js` (devDependency, gap 12); maskable keeps the glyph inside the central 80 %; `node scripts/make-icons.mjs --check` verifies committed PNG sizes without the dependency. PNGs are committed. **Run** `node scripts/make-icons.mjs && npm --prefix ui test -- --run src/lib/pwa && npm --prefix ui run build` → PASS (`dist/manifest.webmanifest` and icons present).
- [ ] **Step 4: Commit** `feat(ui): pwa assets, wake lock, resume, viewport, gesture guards, offline banner`.

**Acceptance:** tests green; `build` copies `ui/public/**` into `ui/dist`; P4 decisions (b)–(d) are reflected in the constants and recorded in the commit body.
**Review Focus pins:** #6 only indirectly (bearer fetch is same-origin and flag-gated); iPad behaviours of §3.8 each have a named test above.

---

## I6 — LAN end-to-end, mode switching, iPad emulation run, human checklist
**Wave** 5 · **Depends** L1, L2, L3, I1 (`scripts/lib/e2e-common.sh`, `e2e-launch.sh`), I5 (`UIModeController`), U7, C2 (`claude.decide` needs the real broker; gap 15) · **Model** sonnet · **Owns** `scripts/e2e-lan.sh`, `spikes/sandbox/e2e/lan/**`, `docs/qa/ipad-checklist.md`. No product file is edited; failures go back as `BLOCKED <task>`.

**Files — Create:** `scripts/e2e-lan.sh`, `spikes/sandbox/e2e/lan/{lib.sh, winvisible.swift, browser-scenario.md, report/.gitkeep}`, `docs/qa/ipad-checklist.md`.

**Gating.** `scripts/e2e-lan.sh --offline` (default, no `LEDGE_LIVE_TESTS` needed) starts the app via `ledge_start --virgin-tcc` with a temp `LEDGE_HOME` and a random `LEDGE_PORT`, stays in `window` mode, and proves: no LAN listener (`lsof -nP -iTCP -sTCP:LISTEN -p $LEDGE_PID` shows only `127.0.0.1:$LEDGE_PORT`); `lan` slice `enabled:false`; `lan.pairing.start` is refused while mode is `window` (`invalidState`). `--live` requires `LEDGE_LIVE_TESTS=1` (it binds the Mac's real private interface for the duration, and macOS may show the firewall prompt once: `HUMAN GATE:` line printed first). `--live` exits `SKIP: no private interface` (status 0) when `ipconfig getifaddr en0 en1` finds nothing private. Every section traps `EXIT` and kills what it spawned. Bash 3.2 compatible, `jq` and `curl` only.

**`--live` assertions, in this order** (L = `<private ip>:<lan port>`, the LAN port is set through `settings.set` with `.lan.port=<random free>`; all `settings.set` calls send the full value from `ledge_slice settings`):
1. **Unpaired:** `curl -s -o /dev/null -w %{http_code} http://L/api/snapshot` → `401`; `GET /pair` → `200`; `GET /manifest.webmanifest` → `200`.
2. **Pairing (control):** loopback `lan.pairing.start {scope:"control"}`; `POST /lan/pair` with the code → `200`, cookie jar has `ledge_device`; the same code again → `403`; `lan` slice `pairing` absent and `devices` length 1. Pair a second device with scope `view` (jar B).
3. **Paired reads + redaction:** jar A `GET /api/snapshot` → `200`; `jq`: `.slices.lan.data == {"enabled":true}`; `.slices.settings.data | has("scanRoots") or has("repoOpener") or has("lan")` is `false`; no `pinnedServers[].startCommand`; no `claude.approvals[].cwd` containing `/`.
4. **Host/Origin/CSRF:** valid cookie with `-H 'Host: evil.example'` → `403`; `-H 'Host: 127.0.0.1:<lan port>'` → `403`; `-H 'Origin: http://evil.example'` → `403`; POST without `X-Ledge: 1` → `403`.
5. **View scope:** jar B `POST /api/actions/timer.start` → `403 denied`; `GET /api/snapshot` → `200`.
6. **Control scope + approval:** post `contracts/fixtures/hooks/PermissionRequest.json` to `$LEDGE_HOME/run/ingest.sock` in the background (held open); wait for a `pending` approval in the loopback `claude` slice; jar B `claude.decide` → `403` and approval still `pending`; jar A `lan.pairing.start` → `403`, `settings.set` → `403`, `claude.install.apply` → `403`, `permissions.request` → `403`; jar A `claude.decide {approvalId, decision:"allow"}` → `{ok:true}` and the held ingest curl returns `{"decision":"allow"}`.
7. **Two clients, one state:** open loopback and jar-A SSE (`curl -N`, backgrounded, to files); loopback `timer.start {durationSec:60}` → both streams show `timer.state=="running"` ≤ 2 s; jar A `timer.pause` → loopback snapshot shows `paused`. Jar A fires 25 `note.set` calls in < 1 s → at least one `429`.
8. **Revoke cuts SSE:** with jar B streaming, record `t0`, loopback `lan.device.revoke {id}`; B's `curl -N` exits ≤ 1 s later (`t1-t0 ≤ 1.0`), B's next `GET /api/snapshot` → `401`.
9. **No public bind:** `lsof` listening addresses for `$LEDGE_PID` ⊆ {`127.0.0.1`, addresses from `ifconfig` that pass the private-range rule}; none is `*` or `0.0.0.0`.
10. **Live mode switch:** loopback `settings.set ui.mode=network` → `lsof` shows L within 2 s and `GET /pair` on L is `200`; `both` → still listening; `window` → L absent within 2 s, jar A SSE exits ≤ 1 s, `connect` to L refused. Window visibility (needs a real window, section `--with-window`, launched directly because `e2e-launch.sh` hard-wires `LEDGE_NO_WINDOW=1`, gap 10): `winvisible.swift <pid>` (uses `CGWindowListCopyWindowInfo(.optionOnScreenOnly)` owner pid and bounds; no TCC needed) prints `visible`/`hidden`; expect `visible` in `window`, `hidden` in `network`, `visible` in `both`; `appinfo.connectedClients` is logged, not asserted. **Last:** lockout test (5 wrong codes from this IP → 6th with the correct code → `429`), because it locks the Mac's own LAN address for 10 min.

**iPad-emulation run (`gem-browser-tester`, `LEDGE_LIVE_TESTS=1`):** `browser-scenario.md` tells the agent to pair with a fresh code via `http://L/pair?c=<code>`, then at viewport **1180×820, touch emulation, DPR 2, safe-area bottom 20 px**:
  - (1) stage `[data-stage]` scale equals `min(1180/1152, 800/792)` ±0.01 and no scrollbars;
  - (2) Home matches the Mac window screenshot of the same slices within Q1's threshold (reuse `scripts/visual-diff.mjs` read-only);
  - (3) long-press (800 ms pointerdown) on a widget enters edit mode (✎ state) and no text-selection or callout appears;
  - (4) pinch (`gesturechange`) does not change `visualViewport.scale`;
  - (5) Settings shows no mode control or pairing (LAN client) and the "This device" panel;
  - (6) kill the SSE by stopping the LAN listener (`window` mode) → banner "Disconnected from Mac — retrying" appears ≤ 4 s, and after returning to `both` the banner clears and the snapshot refetches ≤ 5 s. Output `spikes/sandbox/e2e/lan/report/ipad-emulation.md` plus screenshots.

**`docs/qa/ipad-checklist.md` (human, real iPad, ≈ 20 min; each row has Expected / Result / Notes):**
  - 1 Mac: Settings → iPad, `lan` URLs listed, TLS warning visible.
  - 2 iPad Safari: scan the QR, page pairs, redirects to the UI.
  - 3 Add to Home Screen, launch standalone (if P4 rule (c) says "pair inside the installed app", repeat pairing there).
  - 4 Landscape fit: no bars, no pinch zoom, no pull-to-refresh, no text-callout on long-press.
  - 5 Pencil draw on Canvas, visible pressure variation (or "fixed width" per P4-10).
  - 6 Long-press enters Home edit mode; drag a widget; layout shows on the Mac.
  - 7 Approve a **real** Claude permission from the iPad (sandbox project, `spikes/sandbox/`); terminal proceeds; a `view`-scope device cannot.
  - 8 Lock the iPad 60 s, unlock: banner clears and data is live < 5 s; same after 5 min in another app.
  - 9 Screen stays on for 3 min idle with Auto-Lock 30 s (wake lock or video fallback).
  - 10 Mac: switch Window → iPad → Both → Window from Settings and from the menubar; iPad disconnects on Window and reconnects on Both.
  - 11 On the iPad, Settings shows no mode/pairing controls and a settings change attempt is impossible.
  - 12 Revoke the iPad on the Mac: iPad is cut off ≤ 1 s and a reload shows the pairing-required page.
  - 13 Turn Wi-Fi off/on on the iPad: banner then recovery.
  - 14 Optional with TLS (mkcert/Tailscale): padlock, Wake Lock native.
  - The doc ends with a **Needs `LEDGE_LIVE_TESTS=1`** table: `L1` live bind test, `e2e-lan.sh --live` (all sections), `--with-window`, the iPad-emulation run, every checklist row; **runs without it:** all Swift LAN tests, all UI tests, `e2e-lan.sh --offline`.

- [ ] **Step 1: Write `lib.sh`/`e2e-lan.sh` so `--offline` fails first** (`bash scripts/e2e-lan.sh --offline` → `FAIL no such section` before assertions exist); implement `--offline`, run → `PASS offline: no LAN listener in window mode` exit 0.
- [ ] **Step 2: Implement `--live` sections 1–10**; run `LEDGE_LIVE_TESTS=1 bash scripts/e2e-lan.sh --live` → final line `PASS 10 sections` and exit 0; every section prints its `curl` status table on failure.
- [ ] **Step 3: Write `winvisible.swift`, `browser-scenario.md`, dispatch `gem-browser-tester`, write `report/ipad-emulation.md`; write `docs/qa/ipad-checklist.md`.**
- [ ] **Step 4: Commit** `test(lan): e2e script, iPad emulation scenario, human checklist`.

**Acceptance:** `--offline` passes without the env var; `--live` passes with it (or prints `SKIP` with reason); emulation report has six PASS rows; checklist rows are present and the human's results are committed before release (Q4).
**Review Focus pins:** #6 in full (sections 1, 2, 4, 5, 6, 8, 9 plus lockout).

---

## Contract gaps found

1. **W4's old I6 contradicts §3.8 and collides by name.** `W4-integration-polish-release.md` I6 ("LAN pairing, optional P2") owns `Sources/LedgeServer/{Pairing,DeviceStore,LANBinding}.swift`, edits frozen `Routes.swift`/`UIServer.swift`, and specifies `lanMode`, a 120 s code, `SameSite=Strict`, `POST /pair`, `DELETE /api/devices`. It must be deleted or marked superseded by L1/I6-W5, along with W4 gap 10 and Resolution 10 (settings now carry `ui`/`lan`, §3.7).
2. **W0 T0.3's block does not list** `ListenerRegistry`, `ListenerSpec`, `AuthPolicy`, `RequestInfo`, `AuthDecision`, `LoopbackAuth`, or the stub `Sources/LedgeServer/LAN/LANService.swift`; their signatures (incl. a bound-port report for `127.0.0.1:0`, which L1's tests need) are only in index §3.8 prose.
3. **`AuthPolicy.allows(action:)` and `filter(sliceName:_:)` take no principal**, so scope, rate-limit and per-device checks cannot live there. L1 enforces them in `authorize` on `POST /api/actions/<name>`; T0.3's shared routes must call `authorize` for every request, `filter` for both snapshot and SSE, and `allows` as the static loopback-only set.
4. **Stream tracking for revoke is unspecified:** needs `AuthDecision.allow(principal:)` plus a way for the SSE route to register a close callback via `RequestInfo`; `.tooManyRequests(retryAfter:)` is also needed. L1 Step 0 stops with `BLOCKED L1` if T0.3 lacks them.
5. **`Hub.snapshot() -> [String: SliceEnvelope]` is non-generic while T0.2's `SliceEnvelope<T>` is generic;** L1 assumes a type-erased envelope with `data: JSONValue?`.
6. **Pair endpoint details not in §3.8:** response body `{ok,data:{deviceId,scope,token?}}`, `X-Ledge-Bearer: 1` opt-in for the bearer fallback, `Secure` cookie flag under TLS, `429 Retry-After`. Pinned in L1; the orchestrator should add them to §3.8.
7. **Redaction gaps:** §3.8 names only `approvals[].cwd`; `Session.cwd` leaks the same path, so L1 also basenames it (U3 must not rely on full `cwd` on a LAN client). `qr` assets are not declared loopback-only; L1 denies them to LAN devices.
8. **Unpaired static serving is ambiguous** ("static pairing page assets"). Decision: `/pair`, `/assets/**`, `/manifest.webmanifest` and icons are public (iOS fetches the manifest without credentials), `/` and `/api/*` need a device.
9. **No `lan.requireTls` setting:** L1 always refuses to start when `settings.lan.tls` is set but unreadable (no HTTP fallback), contrary to the "falls back unless required" wording in the brief.
10. **No `windowVisible` in `appinfo`, and `e2e-launch.sh` hard-wires `LEDGE_NO_WINDOW=1`.** I6 uses a pid-based `CGWindowList` script and launches the binary itself for the window section; proposal: optional `appinfo.windowVisible` and `: "${LEDGE_NO_WINDOW:=1}"` in I1.
11. **U1 amendments L2/L3 need (orchestrator applies as a small patch in the L3/L2 merge commits, since U1 owns the files):** store `resync()` (abort reader → snapshot → SSE → reset backoff); `App.tsx` mounts `<PwaRuntime/>`; `Fit.tsx` uses `useStageViewport()` instead of `window.inner*`; `main.tsx` renders lazy `Pair` when `location.pathname === '/pair'` before any snapshot or session call; U10's `settings/index.tsx` renders `<IPadAccess/>`; U1's `index.html` already carries the iOS metas (L3 tests it).
12. **`@resvg/resvg-js` must be added to `ui/package.json` devDependencies** (U1-owned) for `scripts/make-icons.mjs`; PNGs are committed so builds do not need it.
13. **No explicit client-kind in any slice;** L2 infers a LAN client from `lan.data.port === undefined`.
14. **Expired and wrong codes are indistinguishable by design** (index brief wanted separate UI states); only lockout is distinct.
15. **I6's Depends list omits C2** (`claude.decide` needs the real broker). Added here; also the `view`/`control` devices can reach `proc.terminate`, `repo.push`, `claude.inject*`, `power.*` per §3.8's allow-list, which Review Focus #6 only forbids to unpaired/`view` clients; the orchestrator should confirm that is intended.
16. **`fe80::/10` is rejected** (needs a zone id), and `utun*` is allowed (Tailscale); §3.8 is silent on both.


## Resolutions (orchestrator, applied to index §3.2/§3.8, T0.3, U1)
1. Old W4 I6 is deleted (W4 now points here); T0.3 lists `ListenerRegistry`, `AuthPolicy`, `LoopbackAuth`, `LANService` stub and (amendment) `Principal`, `AuthDecision`, `RequestInfo`, `AnySliceEnvelope`, `closeStreams(where:)`. L1's Step 0 BLOCKED-check should now pass; if any is still missing, report BLOCKED.
2. `AuthPolicy` is principal-aware (`filter(..., principal:)`, `allows(action:principal:)`), `AuthDecision` has `rateLimited(retryAfter:)`. L1 may still enforce scope/rate inside `authorize` as planned, but must implement the index signatures.
3. U1 amendments applied: `resync()`, `<PwaRuntime/>` mount, `Fit.tsx` → `useStageViewport`, `/pair` branch, `<IPadAccess/>` slot, `@resvg/resvg-js` devDependency.
4. W5's pinned details are adopted into index §3.8 ("Pins decided in W5").
5. I6 also **Depends on C2** (needs `claude.decide`). The pid-based `CGWindowList` window-visibility check stays (no `windowVisible` field added to `appinfo`).
6. **Control-scope reach is intended** (the iPad is a control surface: Quit, Push, inject, sleep), constrained by pairing, private-range binding, `view` scope, per-device rate limit, revocation, and the new Mac-side `settings.lan.blockedActions` (default `[]`; `PairedDeviceAuth.allows` consults it via `hub.settings()`; test: a blocked action from a control device → 403 `denied`). The user can tighten this in Settings.
