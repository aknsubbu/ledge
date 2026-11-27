# W2 — Backend: System Collectors + Claude Integration

Index: `../2026-11-26-ledge-mac-app.md` (read first); foundation: `W0-foundation-contract-spikes.md`. Index constraints and contract apply to every task. All W2 tasks depend on **T0.3** (stub `LedgeService` files already exist; a task REPLACES the stub's internals in its own file and never touches `Composition.swift`). Order: **B1–B7 are mutually independent**; **C1 → C2 → {C3, C4, C5, C6}**; **C7 after C5**. Spike outputs S1/S2/S3/S5 are unknown at authoring time: each dependent task states the index default and the single point that changes.

## Test seam conventions (apply to every task below)
1. Every OS access (libproc, mach, sysctl, IOKit, getifaddrs, Process/lsof/git, osascript, network, pasteboard, FileManager scans) sits behind a small `Sendable` protocol; the real default lives in `<Collector>Readers.swift`/`<Collector>Adapters.swift`, the fake lives in `Tests/<Module>Tests/<Collector>Fakes.swift`; fixtures are Swift string literals in `<Collector>Fixtures.swift` (no test resources).
2. Each service has `public init()` (real adapters, `SystemClock`, real `Logger`) and `init(<adapters…>, clock: any LedgeClock = SystemClock())` for tests; settings are read through a closure `settings: @Sendable () async -> SettingsSlice?` that defaults to `hub.snapshot()["settings"]` decoded in `start(hub:)`.
3. Time is only `clock.now()` / `clock.sleep(for:)`. Tests drive loops with `ManualClock.advance(by:)` and call the internal `func sample() async` (or `scan()`/`refresh()`) directly via `@testable import`; loops are `Task`s cancelled in `stop()`.
4. Tests use Swift Testing (`import Testing`, `@Test`, `#expect`, `@Test(arguments:)` for tables); Hub in tests is a real `Hub` on a temp `LEDGE_HOME`, read back with `await hub.snapshot()["<slice>"]`; no test sleeps on wall time except where the task says "assert elapsed".
5. Real-OS tests are named `testLive…` and gated `@Test(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"))`; default `swift test` never touches the real `~/.claude`, real processes' signals, the network, or Terminal.
6. Actions: `handle` returns `nil` only for "not mine"; success with no result returns `Data("{}".utf8)`; failures throw `LedgeError(code: .invalidState, message: …)`; secrets (tool input, prompts, commands, pasteboard text) are never logged (log tool name + length only). Commit per task on branch `task/<id>`; "run" = `swift test --filter <SuiteName>`.

---

## B1 — SystemStatsService (CPU, memory, pressure, network, disk)
**Wave** 2 · **Depends** T0.3 · **Model** sonnet · **Owns** `Sources/LedgeSystem/SystemStats*.swift`, `Tests/LedgeSystemTests/SystemStats*`

**Files:** Replace `Sources/LedgeSystem/SystemStatsService.swift`. Create `SystemStatsReaders.swift` (protocols + real), `SystemStatsMath.swift` (pure functions), `Tests/LedgeSystemTests/{SystemStatsTests,SystemStatsFakes}.swift`.

**Interfaces — Consumes:** `Hub.publish("system", …)`, `SystemSlice`, `LedgeClock`.
  - **Produces:** slice `system` (name `"system"`); protocols: `CPUTicksReading { func read() throws -> [CoreTicks] }` with `CoreTicks{user,system,idle,nice: UInt32}` (real: `host_processor_info(PROCESSOR_CPU_LOAD_INFO)`, deallocate with `vm_deallocate`); `VMStatsReading { func read() throws -> VMStats; func totalBytes() throws -> UInt64 }` with `VMStats{active,wired,compressed: UInt64 /*pages*/, pageSize: UInt64}` (real: `host_statistics64(HOST_VM_INFO64)` using `wire_count`, `active_count`, `compressor_page_count`; `sysctl hw.memsize`); `PressureReading { func level() throws -> Int32 }` (real: `sysctlbyname("kern.memorystatus_vm_pressure_level")`); `NetCountersReading { func read() throws -> [String: NetCounters] }` with `NetCounters{rx,tx: UInt32}` (real: `getifaddrs`, `if_data.ifi_ibytes/ifi_obytes` are 32-bit and wrap at 4 GiB); `DiskReading { func read() throws -> (freeBytes: UInt64, totalBytes: UInt64) }` (real: `volumeAvailableCapacityForImportantUsage` + `volumeTotalCapacity` on `/`). Pure: `NetInterfaceFilter.accepts(name:flags:) -> Bool` (rejects `lo0`, prefixes `awdl`, `llw`, `utun`, `bridge`; requires `IFF_UP`; the real reader applies it).

- [ ] **Step 1: Failing tests** (`SystemStatsTests`, all with fakes):
  - `testCpuPercentTable` (`@Test(arguments:)`): prev→cur per core as `(user,system,idle,nice)`: `(100,100,800,0)→(200,150,850,0)` = 75.0; `(0,0,0,0)→(0,0,100,0)` = 0.0; `(0,0,0,0)→(100,0,0,0)` = 100.0; `(0,0,0,0)→(0,0,50,50)` = 50.0 (nice counts as busy); UInt32 wrap `(UInt32.max-9,0,0,0)→(40,0,50,0)` = 50.0 (Δuser=50 via `&-`, Δidle=50). Total = busy ticks over all cores ÷ all ticks (weighted), not mean of percentages: cores `[(Δbusy 100,Δtotal 100), (Δbusy 0,Δtotal 300)]` → total 25.0, perCore `[100.0, 0.0]`. Δtotal == 0 for a core → that sample is skipped (no republish).
  - `testFirstSampleYieldsLoadingNotZero`: after one `sample()` the `system` slice is `status == .loading` with `data == nil`; after the second sample (one CPU delta + one net delta + mem + disk present) `status == .ok`.
  - `testMemUsedFormula`: pages active 1000, wired 500, compressed 250, pageSize 16384 → `usedBytes == 28_672_000`; `totalBytes` = fake memsize 17_179_869_184.
  - `testPressureMapping` table: 1→normal, 2→warn, 4→critical; 0, 3, 8 → normal AND a Logger spy received exactly one line containing the raw value.
  - `testNetBpsWithUInt32Wrap`: prev `en0 rx=0xFFFF_FF00`, cur `rx=0x100`, elapsed 1 s (ManualClock) → `downBps == 512`. `testNetInterfaceRemovalIgnored`: prev `{en0:1000, en1:5000}`, cur `{en0:3000}`, 1 s → `downBps == 2000` (never negative); an interface new in cur contributes 0 on first sight. `testInterfaceFilter` table covers `lo0, awdl0, llw0, utun3, bridge100` rejected, `en0` up accepted, `en1` without `IFF_UP` rejected.
  - `testPublishOnlyWhenRoundedValueChanges`: cpu 40.2→40.4 (same 1% bucket) no rev increment; 40.4→41.0 increments; mem +5 MiB (10 MiB bucket) no, +10 MiB yes; net +500 B/s (1 KiB bucket) no, +1024 yes; pressure change always publishes; disk rounds to 100 MiB.
  - `testCadence`: start, advance 30 s on `ManualClock`; fake read counts: cpu 31, net 31, mem 16, disk 2 (initial sample at t=0 reads everything).
  - `testReaderNeverSucceedsBecomesUnavailable`: CPU reader always throws → after 3 samples slice `status == .unavailable`, message "CPU statistics unavailable", `data == nil`; a reader that fails after succeeding keeps the last good value.
  - `testLiveReadersPlausible` (gated): CPU core count == `ProcessInfo.activeProcessorCount`; memsize > 1 GiB; pressure ∈ {1,2,4}; two real samples 1 s apart give `status == .ok`.
- [ ] **Step 2: Run** `swift test --filter SystemStatsTests` → FAIL.
- [ ] **Step 3: Implement.** One loop, base tick 1 s: CPU+net every tick, memory+pressure every 2nd, disk every 30th. Publish rounding: pct to 1 %, mem to 10 MiB, net to 1 KiB/s, disk 100 MiB; `cores = perCore.count`. Elapsed ≤ 0 → skip net sample. Never publish a zero for an unread metric (slice stays `loading` until all four groups have a value).
- [ ] **Step 4: Run** → PASS; with `LEDGE_LIVE_TESTS=1` → live test PASS. **Step 5: Commit** `feat(system): cpu/mem/net/disk collector`.

**Acceptance:** suite green; live test green; idle CPU of the loop < 1 % of a core (measured in Q3).
**Review Focus pins:** none (Global "missing data is never zero" covered by `testFirstSampleYieldsLoadingNotZero`).

---

## B2 — ProcessService (`procs` + `proc.terminate`)

> **AMENDED — Resolution #10: any other-uid process is non-killable (not only root-owned).**
**Wave** 2 · **Depends** T0.3 · **Model** sonnet · **Owns** `Sources/LedgeSystem/Process*.swift` (not `ProcessInfo` extensions elsewhere), `Tests/LedgeSystemTests/Process*`

**Files:** Replace `ProcessService.swift`; create `ProcessServiceReaders.swift`, `ProcessServiceRules.swift` (pure: grouping, naming, killability), `Tests/LedgeSystemTests/{ProcessServiceTests,ProcessServiceFakes}.swift`.

**Interfaces — Consumes:** `ProcTerminateParams{pid:Int32,startedAt:Int,force:Bool}` (unix seconds).
  - **Produces:** slice `procs`, action `proc.terminate`.
  - `RawProc{pid,ppid:Int32; uid:UInt32; startedAt:Int; comm:String; path:String?; cpuTimeNs:UInt64; rssBytes:UInt64}`; `ProcessTableReading { func list() throws -> [RawProc]; func info(pid:) -> RawProc?; func cwd(pid:) -> String? }` (real: `proc_listpids`, `proc_pidinfo` `PROC_PIDTASKINFO`+`PROC_PIDTBSDINFO`, `proc_pidpath`, `PROC_PIDVNODEPATHINFO` for cwd only for the final 8 rows; `pti_total_user+system` are mach ticks, convert to ns with `mach_timebase_info` — Apple Silicon is 125/3, not 1/1); `ProcessControlling { func signal(_ sig: Int32, pid: Int32) throws; var currentUID: UInt32 {get}; var ownPID: Int32 {get} }`. Pids whose TASKINFO fails (root-owned) are omitted from CPU ranking.
  - Pure rules: `group(path:comm:)` = the OUTERMOST `.app` path component without suffix (`/Applications/Google Chrome.app/Contents/Frameworks/…/Google Chrome Helper.app/Contents/MacOS/x` → "Google Chrome") else executable basename; `displayName(path:comm:cwd:)` = executable basename, plus ` · <basename(cwd)>` when basename ∈ {node, python, python3, ruby, go, bun, deno, java} or matches `^python[0-9.]+$`; `isKillable(_ p: RawProc, ownUID:, ownPID:)` false for `uid != ownUID` (stricter than root-only, by design), `pid <= 1`, `pid == ownPID`, names kernel_task, WindowServer, loginwindow, launchd.

- [ ] **Step 1: Failing tests:** `testTop8ByCpuFromTwoSnapshots` (10 procs, Δcpu_ns / Δwall_ns × 100; cpuPct may exceed 100 = Activity Monitor style, i.e. percent of one core; rows sorted desc, count 8)
    - `testFirstSampleIsLoading`
    - `testNewPidHasNoRowUntilSecondSample`
    - `testBaselineKeyedByPidAndStartedAt` (same pid, new startedAt → no bogus delta)
    - `testGroupTable` (Chrome helper → "Google Chrome", `/usr/bin/ssh` → "ssh", Safari nested `com.apple.WebKit.WebContent` → "Safari")
    - `testNameAppendsCwdBasenameForInterpreters` (node with cwd `/Users/me/Dev/shop` → "node · shop"; zsh unchanged; python3.12 → suffix)
    - `testKillableTable` (root-owned, uid 0, pid 1, ownPID, kernel_task false; normal own-uid true)
    - `testTerminateRevalidatesStartedAt` (fake table returns startedAt 200 but params say 100 → `invalidState`, no signal sent: pid reuse)
    - `testTerminateRefusesSelf` (pid == ownPID → `denied`)
    - `testTerminateRefusesOtherUidAndProtectedNames` (`denied`)
    - `testTerminateUnknownPidNotFound`
    - `testTerminateSendsSIGTERMThenForceSIGKILL` (force:false → signal 15; force:true → 9; the 3 s escalation delay is UI-side, not here)
    - `testESRCHBetweenCheckAndKillIsNotFound`
    - `testLiveListIncludesSelfWithPlausibleStartTime` (gated: own pid present, `startedAt` within 24 h, `info(pid:)` equals list entry).
- [ ] **Step 2: Run** `swift test --filter ProcessServiceTests` → FAIL. **Step 3: Implement**; sample every 2 s. **Step 4: Run** → PASS. **Step 5: Commit** `feat(system): process table + guarded terminate`.

**Acceptance:** green; terminate never sends a signal in any refusal test (fake records zero calls).
**Review Focus pins:** Global "destructive actions revalidate pid and start time" → `testTerminateRevalidatesStartedAt`, `testTerminateRefusesSelf`.

---

## B3 — ServerService (`servers` + `server.open|stop|restart|logs`)
**Wave** 2 · **Depends** T0.3 · **Model** sonnet · **Owns** `Sources/LedgeSystem/Server*.swift`, `Tests/LedgeSystemTests/Server*`

**Files:** Replace `ServerService.swift`; create `ServerServiceAdapters.swift`, `ServerServiceParsing.swift`, `Tests/LedgeSystemTests/{ServerServiceTests,ServerServiceFakes,ServerServiceFixtures}.swift`.

**Interfaces — Consumes:** `settings.pinnedServers:[{key,label,port,cwd?,startCommand?,logPath?}]` (verify names against `contracts/schema/settings.json` first).
  - **Produces:** slice `servers`; actions `server.open|stop|restart|logs` (`{key}`; logs → `{lines:[String]}`).
  - Protocols: `PortTableReading { func listeners() async throws -> [Listener] }` with `Listener{pid:Int32, command:String, port:Int}` (real: `/usr/sbin/lsof -nP -iTCP -sTCP:LISTEN -Fpcn`, 4 s timeout, parsed by `LsofParser.parse(_:) -> [Listener]`); `ListenerOwnerResolving { func owner(pid:) -> ListenerOwner? }` with `ListenerOwner{uid:UInt32, exePath:String, startedAt:Int}` (libproc); `ProcessSignalling { func terminate(pid: Int32) throws }`; `ProcessSpawning { func spawnDetached(argv:[String], cwd:String?, logPath:String?) throws -> Int32 }` (real: `posix_spawn` with `POSIX_SPAWN_SETSID`, stdin `/dev/null`, stdout+stderr appended to `logPath` `O_APPEND|O_CREAT` mode 0600); `URLOpening { func open(_ url: URL) async throws }` (real `NSWorkspace`); `LogTailReading { func tail(path:String, maxBytes:Int) throws -> Data }`. Pure: `ServerFilter.isSystemListener(exePath:command:) -> Bool` = path under `/System/`, `/usr/libexec/`, `/usr/sbin/`, regex `^/Applications/[^/]+\.app/Contents/Frameworks/`, OR basename in deny list `ControlCenter, rapportd, identityservicesd, sharingd, WiFiAgent, AirPlayXPCHelper, ScreenSharingAgent, screensharingd, remoted, netbiosd, mDNSResponder, SystemUIServer, universalaccessd, apsd`, OR pid == Ledge's own pid (Ledge's UI port 47821 must never list itself).

- [ ] **Step 1: Failing tests:** `testLsofParseCollapsesDualStack` (fixture `p501\ncnode\nn*:3000\nn[::1]:3000\np777\ncControlCenter\nn*:5000\nn*:7000\n` → node:3000 once, ControlCenter 5000+7000; duplicates collapse by (pid,port))
    - `testParseIgnoresMalformedLines`
    - `testSystemListenerFilter` (ControlCenter path `/System/Library/CoreServices/ControlCenter.app/…` filtered by path AND by deny list when path unresolvable; `/Applications/Slack.app/Contents/Frameworks/Slack Helper.app/…` filtered; `/opt/homebrew/bin/node` kept; other-uid listener kept out)
    - `testDiscoveredRowsOwnedByCurrentUidOnly`
    - `testPinnedShownDownWhenNothingListens` (`state:"down"`, `pid == nil`, `canOpen == false`, `canRestart == (startCommand != nil)`)
    - `testPinnedUpMergesDiscoveredOnSamePort` (no duplicate row; `source:"pinned"`; `upSec` from owner `startedAt`)
    - `testKeyUniqueness` (discovered key `d:<port>`, suffixed `-<pid>` on collision; duplicate pinned keys → later one dropped + one log line)
    - `testRowOrder` (pinned in settings order, then discovered by port)
    - `testOpenBuildsLocalhostURL` (`http://localhost:3000`, down → `invalidState`)
    - `testStopRevalidatesPidAndStartedAt` (listener table now shows a different pid or startedAt for that port → `invalidState`, zero signals; stopping own pid → `denied`)
    - `testRestartSequencing` (shared `EventLog` fake: `["terminate 4242","listeners-empty","spawn /bin/zsh -lc npm start cwd=/p log=/l"]`, spawn only after the port is observed free, polling 250 ms up to 5 s on `ManualClock`)
    - `testRestartWhenDownJustSpawns`
    - `testRestartRefusedUnlessPinnedWithStartCommand` (`unsupported`)
    - `testRestartPortNeverFreesNoSpawn` (`internal`, no spawn)
    - `testRestartCommandOnlyFromSettings` (params carrying extra `startCommand` key are ignored)
    - `testLogsTailTruncation` (1000 × 100-byte lines → ≤ 200 lines, last line is line 1000, first partial line dropped when the 64 KB window cut it; a single 100 KB line returns its tail rather than `[]`)
    - `testLogsRefusedWithoutLogPath` (`unsupported`)
    - `testLsofFailureKeepsLastRowsStatusError`.
- [ ] **Step 2: Run** `swift test --filter ServerServiceTests` → FAIL. **Step 3: Implement**, cadence 5 s, `canOpen = up`, `canStop = up && owner uid == getuid && pid > 1 && pid != own`, `canRestart = pinned && startCommand != nil`, `canLogs = pinned && logPath != nil`; `~` in cwd/logPath expanded; a cwd that is not a directory → `badRequest`. Results of stop/restart trigger an immediate `sample()`. **Step 4: Run** → PASS; `testLiveLsofParsesRealOutput` (gated) asserts at least Ledge's own test listener (bind an ephemeral port in the test) is returned with `pid == getpid()`. **Step 5: Commit** `feat(system): servers collector + actions`.

**Acceptance:** green; on this Mac `ControlCenter :5000/:7000` never appears in discovered rows (live test asserts no row with port 5000/7000 whose exe is under `/System`).
**Review Focus pins:** Global destructive-action revalidation → `testStopRevalidatesPidAndStartedAt`.

---

## B4 — RepoService (`repos` + `repo.open|push`)
**Wave** 2 · **Depends** T0.3 · **Model** sonnet · **Owns** `Sources/LedgeSystem/Repo*.swift`, `Tests/LedgeSystemTests/Repo*`

**Files:** Replace `RepoService.swift`; create `RepoServiceAdapters.swift`, `RepoServiceParsing.swift`, `Tests/LedgeSystemTests/{RepoServiceTests,RepoServiceFakes,RepoServiceFixtures}.swift`.

**Interfaces — Consumes:** `settings.scanRoots` (default `["~/Dev"]`), `settings.repoOpener` (default `["code","<path>"]`).
  - **Produces:** slice `repos`; actions `repo.open|push` (`{path}`; push → `{output}`).
  - `GitRunning { func run(_ args:[String], env:[String:String], timeout: Duration) async throws -> GitResult }` with `GitResult{status:Int32, stdout:String, stderr:String}`, throws `GitError.notInstalled|.timeout`; real resolves the binary in order `/opt/homebrew/bin/git`, `/usr/local/bin/git`, then `/usr/bin/git` ONLY if `xcode-select -p` exits 0 (otherwise the `/usr/bin/git` shim pops the Xcode install dialog), env always `GIT_OPTIONAL_LOCKS=0` (status must not take `index.lock` against the user's own git) and `GIT_TERMINAL_PROMPT=0`.
  - `RepoEnumerating { func findRepos(roots:[String], maxDepth:Int) -> [String] }` (real: FileManager; a dir is a repo if it contains `.git` dir or file; never descends into a repo; skips `node_modules`, `.build`, `.git`, `Pods`; no symlink following; depth 2 = `root/a` and `root/a/b`).
  - `RepoOpening { func run(argv:[String]) async throws -> Int32 }` (real resolves a bare executable against PATH + `/opt/homebrew/bin:/usr/local/bin:/Applications/Visual Studio Code.app/Contents/Resources/app/bin`, since a GUI app's PATH lacks them).
  - Pure `PorcelainV2.parse(_:) -> RepoStatus` (`branch?`, `uncommitted`, `ahead`, `behind`, `hasUpstream`, `hasCommits`).

- [ ] **Step 1: Failing tests:** `testParsePorcelainV2Fixtures` table: clean tracked (`# branch.oid <sha>`, `# branch.head main`, `# branch.upstream origin/main`, `# branch.ab +0 -0`) → uncommitted 0, atRisk false; `1 .M …` + `2 R. … \told` + `u UU …` + `? new.txt` → uncommitted 4 (all four line kinds count once); `+3 -1` → ahead 3 behind 1; `# branch.head (detached)` → `branch == nil`, hasUpstream false, hasCommits true → `atRisk == true`; no upstream with commits → atRisk true; `# branch.oid (initial)` with no changes → atRisk false (no commits); upstream present but no `branch.ab` line (gone upstream) → hasUpstream true, ahead 0. `testAtRiskFormula` exact: `uncommitted>0 || ahead>0 || (!hasUpstream && hasCommits)`. `testArgvIsExactAndSafeForSpaces` (fake asserts args `["-C","/tmp/My Repo","status","--porcelain=v2","--branch","--untracked-files=normal"]` and env has `GIT_OPTIONAL_LOCKS=0`)
    - `testEnumerationSkipsAndDepth` (tree with `node_modules/x/.git`, `.build`, `Pods`, repo at depth 3 excluded, depth 1 and 2 included, nested repo inside a repo not reported)
    - `testSortAtRiskThenNameCaseInsensitive`
    - `testConcurrencyCappedAtFour` (10 repos, fake gates and records max in-flight: exactly 4 reached, never 5)
    - `testPerRepoTimeoutOmitsRowAndNotesInMessage` (5 s timeout via `ManualClock`: row absent, slice `ok` with message "1 repo timed out", never a zero row)
    - `testGitMissingSlicesUnavailable` (`.notInstalled` → `status == .unavailable`, message "Git not found")
    - `testScanEvery30sAndOnDemandCoalesces` (a rescan requested during a running scan runs once after it)
    - `testPushValidatesPathInScannedRepos` table: `/Users/me/Dev/a` ok, `/Users/me/Dev/a/` ok (normalized), `/Users/me/Dev/a/../../../etc` → `badRequest` (any `..` component or non-absolute), `/etc` → `denied` (canonical path, via `resolvingSymlinksInPath`, must equal a scanned row exactly — no prefix matching), symlink into a scanned repo accepted
    - `testPushArgvNeverForces` (argv exactly `["-C",path,"push"]`; assert no element is `--force`, `-f`, `--force-with-lease` or starts with `+`; timeout 30 s)
    - `testPushOutputTruncatedTo4KB` (10 KB output → ≤ 4096 bytes, keeps the tail, UTF-8 safe)
    - `testPushNonZeroExitThrowsInternalWithOutput`
    - `testPushTriggersRescanOfThatRepo`
    - `testOpenUsesSettingsOpenerWithPlaceholder` and `testOpenFallsBackToTerminal` (opener exits 127 or argv empty → `["open","-a","Terminal","<path>"]`)
    - `testOpenValidatesPathLikePush`
    - `testLiveGitOnTempRepo` (gated: `git init` temp repo with one commit and no upstream → atRisk true).
- [ ] **Step 2: Run** `swift test --filter RepoServiceTests` → FAIL. **Step 3: Implement**; scanned set = canonical paths of the last scan; commands only ever come from settings argv, never request params. **Step 4: Run** → PASS. **Step 5: Commit** `feat(system): repo scanner, push, open`.

**Acceptance:** green; slice rows match `contracts/fixtures/slices/repos/ok.json` shape.
**Review Focus pins:** Global "repo path under scan roots" → push/open validation tests.

---

## B5 — WeatherService (`weather`)
**Wave** 2 · **Depends** T0.3 · **Model** haiku · **Owns** `Sources/LedgeSystem/Weather*.swift`, `Tests/LedgeSystemTests/Weather*`

**Files:** Replace `WeatherService.swift`; create `WeatherCodes.swift`, `WeatherServiceAdapters.swift`, `Tests/LedgeSystemTests/{WeatherServiceTests,WeatherServiceFakes}.swift`.

**Interfaces — Consumes:** `settings.city:{name,latitude,longitude}?` (verify against `contracts/schema/settings.json`).
  - **Produces:** slice `weather` `{tempC,tempF,condition,code,city,fetchedAt}`.
  - `HTTPFetching { func get(_ url: URL, timeout: Duration) async throws -> (Data, Int) }` (real `URLSession`, 10 s). Pure: `WeatherURL.build(lat:lon:) -> URL`, `WeatherParser.parse(_ data: Data) throws -> (tempC: Double, code: Int)`, `WeatherCodes.condition(for:) -> String`.
**WMO table (all mapped codes):** 0 "Clear sky", 1 "Mainly clear", 2 "Partly cloudy", 3 "Overcast", 45 "Fog", 48 "Rime fog", 51 "Light drizzle", 53 "Drizzle", 55 "Dense drizzle", 56 "Light freezing drizzle", 57 "Freezing drizzle", 61 "Light rain", 63 "Rain", 65 "Heavy rain", 66 "Light freezing rain", 67 "Freezing rain", 71 "Light snow", 73 "Snow", 75 "Heavy snow", 77 "Snow grains", 80 "Light showers", 81 "Showers", 82 "Violent showers", 85 "Light snow showers", 86 "Snow showers", 95 "Thunderstorm", 96 "Thunderstorm, hail", 99 "Severe thunderstorm, hail"; any other code → "Unknown".

- [ ] **Step 1: Failing tests:** `testURLBuilder` — `build(lat: 37.7749, lon: -122.4194).absoluteString == "https://api.open-meteo.com/v1/forecast?latitude=37.7749&longitude=-122.4194&current=temperature_2m,weather_code"`, locale-independent (format with `en_US_POSIX`, 4 decimals; test under a `de_DE` locale), host is exactly `api.open-meteo.com`
    - `testParseFixture` (`{"latitude":37.78,"longitude":-122.42,"current":{"time":"2026-11-26T14:00","interval":900,"temperature_2m":14.3,"weather_code":3}}` → tempC 14.3, tempF 57.7 (rounded 0.1), code 3, condition "Overcast", city from settings, `fetchedAt` from clock)
    - `testEveryMappedCode` (table above)
    - `testMissingOrNullTemperatureIsErrorNotZero`
    - `testNoCityIsUnavailable` (`status == .unavailable`, message exactly "Set a city in Settings", no fetch call)
    - `testOfflineKeepsLastDataWithErrorStatus` (second fetch throws → `status == .error`, message "Weather unavailable — showing last update", `data` still the first value; with no prior data `data == nil`)
    - `testRefreshEvery15MinOnSuccessAndRetryAfter2MinOnFailure` (ManualClock)
    - `testCityChangeRefetchesImmediately`
    - `testNon200IsError`.
- [ ] **Step 2: Run** `swift test --filter WeatherServiceTests` → FAIL. **Step 3: Implement. Step 4: Run** → PASS. **Step 5: Commit** `feat(system): weather via open-meteo`.

**Acceptance:** green; the only host the service ever requests is `api.open-meteo.com` (asserted in `testURLBuilder`).
**Review Focus pins:** none.

---

## B6 — PowerService (`power`)
**Wave** 2 · **Depends** T0.3 · **Model** haiku · **Owns** `Sources/LedgeSystem/Power*.swift` (not `PowerActions*`, which is N2 in LedgeMac), `Tests/LedgeSystemTests/Power*`

**Files:** Replace `PowerService.swift`; create `PowerServiceAdapters.swift`, `Tests/LedgeSystemTests/{PowerServiceTests,PowerServiceFakes,PowerServiceFixtures}.swift`.

**Interfaces — Produces:** slice `power` `{percent?,source,charging,minutesRemaining?}`.
  - `PowerSourceReading { func sources() -> [PowerSourceInfo]; func observe(_ onChange: @escaping @Sendable () -> Void) -> AnyObject? }` with `PowerSourceInfo{type,powerSourceState:String; currentCapacity,maxCapacity:Int; isCharging,isCharged:Bool; timeToEmpty,timeToFull:Int}` (real: `IOPSCopyPowerSourcesInfo`/`IOPSCopyPowerSourcesList`/`IOPSGetPowerSourceDescription`, keys `kIOPS…Key`; observer = `IOPSNotificationCreateRunLoopSource` added to `CFRunLoopGetMain()` in `.commonModes`).
  - Pure `PowerMapper.map(_:[PowerSourceInfo]) -> PowerSlice?`: uses the `InternalBattery` entry; `percent = round(current/max*100)` (nil if max == 0); `source = state == "AC Power" ? "ac" : "battery"`; `minutesRemaining` = timeToFull when charging, timeToEmpty when discharging, `-1` or `isCharged` → nil.

- [ ] **Step 1: Failing tests (fixtures as literal `PowerSourceInfo`s):** `testAcCharging` (AC, 62 %, charging, timeToFull 85 → `source "ac"`, `charging true`, minutes 85)
    - `testBatteryDischarging` (41 %, timeToEmpty 200 → `battery`, 200)
    - `testTimeMinusOneIsNil` (timeToEmpty -1 → `minutesRemaining == nil`, never 0)
    - `testFullyCharged` (AC, 100 %, isCharged → `charging false`, minutes nil)
    - `testDesktopNoBatteryIsUnavailable` (`status == .unavailable`, message "No battery")
    - `testChangeCallbackRepublishesImmediately`
    - `testSixtySecondFallbackTick` (ManualClock, unchanged values not republished)
    - `testObserverTokenReleasedOnStop`
    - `testLiveReadsRealPowerSources` (gated: no crash, mapper returns slice or `nil`).
- [ ] **Step 2: Run** `swift test --filter PowerServiceTests` → FAIL. **Step 3: Implement. Step 4: Run** → PASS. **Step 5: Commit** `feat(system): power source collector`.

**Acceptance:** green. **Review Focus pins:** none.

---

## B7 — SettingsService (`settings`, `layout`, `modes`, `note`)

> **AMENDED — settings schema also includes `lan.blockedActions:[String]` (default `[]`); validate each entry against the known action names of index §3.3.**

> **AMENDED — also owns the `timer` slice and actions `timer.start{durationSec?}`, `timer.pause`, `timer.reset` (default 1500 s; state machine idle→running→paused→running→done; `endsAt` from `LedgeClock`; `done` is published once when `now ≥ endsAt` and stays until reset/start; persisted to `$LEDGE_HOME/timer.json` and restored — a timer whose `endsAt` passed while Ledge was closed restores as `done`), and the settings keys `ui.mode` (default `window`) and `lan.{port,hostnames,tls?}` (schema-validated, `lan.port` 1024–65535). Tests: start→endsAt = now+duration; pause stores remaining; resume; reset; restore-after-expiry; invalid `ui.mode` → badRequest.**

> **AMENDED — Resolution #4: B7 is the sole publisher of `modes` and also handles internal action `modes.setActive{id?}`; settings key names in index §3.7 override anything below.**
**Wave** 2 · **Depends** T0.3 · **Model** haiku · **Owns** `Sources/LedgeCore/Stores/**`, `Tests/LedgeCoreTests/Stores/**`

**Files:** Replace `Sources/LedgeCore/Stores/SettingsService.swift`; create `SettingsDefaults.swift`, `SettingsValidation.swift`, `SettingsMigration.swift`, `AtomicTextFile.swift`, `Tests/LedgeCoreTests/Stores/SettingsServiceTests.swift`.

**Interfaces — Consumes:** `ConfigStore.read/write`, `Paths.appSupport`, `SettingsSlice`, `LayoutSlice`, `ModesSlice`, `NoteSlice`.
  - **Produces:** slices `settings`, `layout`, `modes`, `note`; actions `settings.set`, `layout.set`, `note.set` (full values; invalid → `badRequest` with the first failing path in the message). Files in `paths.appSupport`: `settings.json`, `layout.json`, `modes.json`, `notes.md`. `SettingsMigration.migrate(_ v: JSONValue, from: Int) throws -> JSONValue` driven by `static let steps: [Int: (JSONValue) throws -> JSONValue]` (empty now; `currentVersion = 1`); `SettingsService.init(migrations:)` lets tests inject a table. `public func setActiveMode(_ id: String?) async` (for I4; see gaps).
**Defaults (documented in `SettingsDefaults.swift`):**
  - Settings: `approvalTimeoutSec 50`, `onApprovalTimeout "fallthrough"`, `units "F"`, `scanRoots ["~/Dev"]`, `pinnedServers []`.
  - Dock (8): `com.apple.Terminal, com.apple.Safari, com.apple.Notes, com.apple.Music, com.apple.mail, com.apple.MobileSMS, com.apple.finder, com.microsoft.VSCode`.
  - promptTemplates (single-line prompts): `Run tests` "Run the test suite and report any failures."; `Summarize` "Summarize what you have done so far in three bullets."; `Review diff` "Review the current git diff and list risks."; `Commit` "Commit the current changes with a clear conventional commit message."
  - Layout: the wireframe DEF on the 6×4 grid (copy the placements verbatim from `docs/design/command-centre-v5.html` `DEF`).
  - Modes presets (ids `deep-work`, `study`, `meeting`, `break`; each `actions` is a typed list `[{action:String, params:JSONValue}]`; `active` nil): Deep work = `focus.set{on:true}`, `power.keepAwake{on:true}`, `audio.setInputMuted{muted:false}`; Study = `focus.set{on:true}`, `power.keepAwake{on:true}`; Meeting = `power.keepAwake{on:true}`, `audio.setInputMuted{muted:false}`; Break = `focus.set{on:false}`, `power.keepAwake{on:false}`.

- [ ] **Step 1: Failing tests:** `testDefaultsOnFreshHome` (all four slices `ok` with the defaults above)
    - `testSettingsRoundTripSurvivesRestart` (`settings.set` then new service on same home)
    - `testInvalidSettingsRejected` table (`approvalTimeoutSec` 4 and 301, `onApprovalTimeout "maybe"`, `units "K"`, pinned server port 0 / 70000 / duplicate keys / empty label → `badRequest`, file and slice unchanged)
    - `testLayoutValidation` (item with `x+w > 6` or `y+h > 4`, w or h < 1, overlapping items, empty widget key, `version != 1` → `badRequest`; valid default round-trips)
    - `testCorruptFileFallsBackToDefaultAndBacksUp` (garbage `settings.json` → defaults published and a sibling `settings.json.corrupt-*` exists, via ConfigStore)
    - `testMigrationHookRunsAndRewrites` (inject `steps = [1: addField]`, `currentVersion = 2`, file at v1 → migrated value published and file rewritten at v2)
    - `testNewerVersionFileIsNotOverwritten` (version 99 → slice `error`, message "settings.json is from a newer Ledge", file bytes untouched, defaults not persisted)
    - `testNoteSetWritesImmediatelyAndAtomically` (file readable right after the call; temp file + rename in the same directory, no `.tmp` leftover; debounce is client-side)
    - `testNoteCapOneMiB` (1_048_576 UTF-8 bytes accepted, +1 → `badRequest`, previous note intact)
    - `testWriteFailureLeavesSliceUnchanged` (read-only dir → `internal`)
    - `testNotMyActionReturnsNil`.
- [ ] **Step 2: Run** `swift test --filter SettingsServiceTests` → FAIL. **Step 3: Implement** (an actor serializes writes; persist first, then publish). **Step 4: Run** → PASS. **Step 5: Commit** `feat(core): settings, layout, modes, note stores`.

**Acceptance:** green; the four slices decode against `contracts/fixtures/slices/{settings,layout,modes,note}/ok.json` shapes. **Review Focus pins:** none.

---

## C1 — Shims: `ledge-hook` and `ledge-statusline`

> **AMENDED (S5 finding) — shim IO rules: never call `shutdown(SHUT_WR)` (it cancels a held approval instantly); always read the server reply before exiting (fire-and-forget lost 209/210 events); set `SO_NOSIGPIPE`; use ONE overall deadline across connect+write+read; non-decision events wait at most 20 ms for the reply, `PermissionRequest` waits for the decision up to the hook `timeout`. Tests: `ShimIOTests.testDoesNotHalfCloseWriteSide`, `testReadsReplyBeforeExit`, `testNonDecisionEventTimesOutAt20ms`, `testSingleDeadlineAcrossPhases`.**

> **AMENDED (S4 finding) — shims run under Claude Code in the terminal, not under Ledge.app, so they inherit NO Ledge TCC grants: `ledge-hook`/`ledge-statusline` and `LedgeShimCore` must make no call that needs a macOS permission (EventKit, microphone, Apple Events, AX, screen capture, location). They only read stdin, walk the process tree, and talk over the Unix socket. Add a test that greps `Sources/LedgeShimCore` and the two executables for imports of EventKit/AVFoundation/ApplicationServices/ScreenCaptureKit/CoreLocation and fails if found.**

> **AMENDED (S1 finding) — the real `claude` executable path is `.../claude/versions/<semver>`, so its `proc_pidpath` basename is a version number, not `claude`. `claudePid` discovery in `LedgeShimCore` must match on argv[0] / `ps comm` == `claude` (and, as fallback, a `proc_pidpath` containing `/claude/versions/`), never on the exe basename. Add test `ClaudePidWalkTests.testMatchesVersionedBinaryByArgv0`.**

> **AMENDED — Resolution #5: ALL shim logic (UDS client, ancestor walk, original-command runner, reply parser) lives once in `Sources/LedgeShimCore/**` (target created by T0.1); each executable is a thin `main.swift`. Ignore the plan below that duplicates `ProcessTree.swift`/`ShimIO.swift` per executable and the `Tests/ledge-hookTests` targets. Widen the claude-process match per S1 Q6; send `tmux: Bool?` in the ingest.**
**Wave** 2 · **Depends** T0.2, S5 (also reads S1 Q6, see gaps) · **Model** sonnet · **Owns** `Sources/LedgeShimCore/**`, `Sources/ledge-hook/**`, `Sources/ledge-statusline/**`, `Tests/LedgeShimCoreTests/**`

**Files:** `Sources/ledge-hook/{main.swift (one line: HookMain.run()), HookMain.swift, ProcessTree.swift, ShimIO.swift, HookReplyParser.swift}`; `Sources/ledge-statusline/{main.swift, StatuslineMain.swift, ProcessTree.swift, ShimIO.swift}` (the two ProcessTree/ShimIO files are deliberately duplicated: shims depend on LedgeProto only); tests in each test target plus `FakeIngestServer.swift` (UDS listener inside the test process with modes `.reply204`, `.reply(body, delay)`, `.silent`, `.closeAfterRequest`, `.stale` (bound then closed, file left behind), `.missing`).

**Interfaces — Consumes:** index §3.5.
  - **Produces:** two executables. Hot path is Darwin only (`read/write/poll/socket/connect`, hand-assembled JSON; no `JSONSerialization`, no `Codable`): the request is `{"v":1,"event":"<E>","payload":<raw stdin bytes spliced verbatim>,"claudePid":N|null,"tty":"/dev/ttysNNN"|null,"termProgram":"…"|null,"ts":<unix ns at start>}`.
  - **S5 default/change point:** index default = hand-assembled JSON (already the plan); if S5's p95 ≥ 30 ms with Foundation present, also drop `import Foundation` from every shim file (only `ShimIO.swift` + `HookReplyParser.swift` touch `Data`; switch them to `[UInt8]`). `protocol ProcessTree { func parent(of:) -> Int32?; func executablePath(of:) -> String?; func controllingTTY(of:) -> String? }` (real: `proc_pidinfo(PROC_PIDTBSDINFO)` ppid + `e_tdev` → `devname_r`, `proc_pidpath`). `ClaudeProcessMatcher.matches(path:) -> Bool` = basename == `claude` OR path contains `/claude/versions/` (**S1 Q6 change point:** the native installer may exec a versioned file, so `proc_pidpath` can return `…/versions/2.1.x`; replace the predicate with whatever S1 Q6 observed, nothing else changes). Walk starts at `getppid()`, max 16 hops, stops at pid ≤ 1 or a cycle.

- [ ] **Step 1: Failing tests (write all, run `swift build --product ledge-hook --product ledge-statusline && swift test --filter 'ledge_hookTests|ledge_statuslineTests'` → FAIL).** Shim binaries for black-box tests are located from `#filePath` → `<root>/.build/debug/<name>` (override `LEDGE_SHIM_BIN_DIR`); every black-box test sets `LEDGE_HOME` to a temp dir.
  - **hook, pure:** `testPpidWalkFindsClaudeAncestor` (fake tree `900(zsh)→800(claude)→700(login)` → 800), `testNoClaudeAncestorIsNil`, `testCycleAndDepthCap`, `testVersionedPathMatches`
    - `testEnvelopeDecodesAsHookIngest` (envelope bytes decode with `LedgeProto.HookIngest`, `payload` extra keys preserved, `ts` > 0, `claudePid` nil when absent)
    - `testReplyParserTable` (`{"decision":"allow"}`, spaced/reordered/extra keys, `deny` with message, `none`, garbage, empty → none).
  - **hook, bounds (assert elapsed):** `testNoSocketExitsZeroEmptyUnder250ms`, `testStaleSocketFileExitsZeroEmptyUnder250ms`, `testAcceptingButSilentNonDecisionEventReturnsUnder250ms` (non-PermissionRequest never waits for a reply: it exits right after the write is flushed, 150 ms cap on connect/flush), `testPermissionRequestSilentServerBoundedByMaxWait` (`LEDGE_HOOK_MAX_WAIT=0.3` → exit 0, empty stdout, elapsed in 0.3…1.0 s), `testEOFMidWaitExitsZeroEmpty` (server reads the request then closes), `testInvalidMaxWaitFallsBackTo90` (parser unit test, no waiting), `testInvalidJSONStdinSendsNothing` (payload not starting with `{`/ending `}` after trimming → server saw 0 requests, exit 0), `testStdinOver4MiBSendsNothingExitsZero`, `testStdinTTYDoesNotBlock`, `testNeverWritesStderr` (stderr empty in every scenario above).
  - **hook, outputs (byte-exact):** allow → `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}` (stdout bytes equal that string exactly, no trailing newline); deny with server body `{"decision":"deny","message":"He said \"no\" \\ ü 😀"}` → `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"He said \"no\" \\ ü 😀"}}}` (the message string literal is spliced from the response verbatim, so escaping is never re-done; the test also `JSONSerialization`-parses the output and compares the decoded message); deny with no message → `"message":"Denied from Ledge"`; `none` → empty stdout. Non-PermissionRequest events never print anything even if the server replies with a body.
  - **statusline:** `testGoldenBytePassthrough` table (original = `/bin/sh -c` printing: ASCII `ok\n`; ANSI `\033[32mok\033[0m\n`; multibyte `héllo 日本 😀\n`; no trailing newline `abc`) → shim stdout `==` bytes from running the same command directly
    - `testStdinReachesOriginalByteIdentical` (original `cat`, 8 MiB random stdin → identical 8 MiB out, no deadlock: child stdin is fed and stdout drained in one `poll` loop; ingest copy skipped above 4 MiB)
    - `testEnvIdentical` (`LEDGE_TEST_VAR` visible to the original)
    - `testOriginalFailureKeepsExitCodeAndStdout` (`printf x; exit 7` → stdout `x`, exit 7)
    - `testNoOriginalPrintsNothingExitsZero` (missing/invalid `original-statusline.json`, `type != "command"`, empty command)
    - `testInvalidJSONStdinStillRunsOriginal`
    - `testIngestPostedConcurrentlyWithCap` (server `.silent` → total elapsed ≤ original runtime + 250 ms; ingest runs on a `pthread`, joined after the original exits, hard cap 150 ms from start)
    - `testSIGTERMForwardedToOriginal` (shim killed with SIGTERM → child `sleep 30` dies, shim exits ≤ 1 s)
    - `testIngestPayloadIsStatuslineShape` (`POST /ingest/statusline`, fixture from `contracts/fixtures/statusline/full.json` decodes as `StatuslineIngest`).
- [ ] **Step 2: Implement** `ShimIO` (nonblocking UDS `connect` + `poll` 150 ms; `SIGPIPE` ignored; stdin read bounded by a 5 s poll deadline; cap 4 MiB; request framing `POST /ingest/hook HTTP/1.1`, `Host: ledge`, `Content-Length`, `Connection: close`; PermissionRequest reads headers + body or EOF until `LEDGE_HOOK_MAX_WAIT` seconds, default 90). `ledge-hook` always `exit(0)`, never `try!`/force unwrap, never prints except the decision JSON. `ledge-statusline` spawns `/bin/sh -c <command>` with `posix_spawn` inheriting `environ` and stderr, exits with the child's status (signal → 128+sig). `tty` is reported as `/dev/ttysNNN` from the Claude process's controlling terminal (fallback: the shim's own); `termProgram` from `TERM_PROGRAM`.
- [ ] **Step 3: Run** the filter → PASS. `testLivePerfBudget` (gated, release build, 200 runs against a real Hummingbird-free fake server): hook p95 < 30 ms up and < 50 ms with no socket; statusline adds < 40 ms over the bare original. **Step 4: Commit** `feat(claude): hook and statusline shims`.

**Acceptance:** tests green; `echo '{"session_id":"x","hook_event_name":"Stop"}' | LEDGE_HOME=/nonexistent .build/debug/ledge-hook Stop; echo $?` → empty output, `0`.
**Review Focus pins:** RF1 — the three elapsed-asserting tests (`NoSocket`, `StaleSocket`, `AcceptingButSilent`) plus `testPermissionRequestSilentServerBoundedByMaxWait`.

---

## C2 — ClaudeService, SessionRegistry, ApprovalBroker, ToolSummarizer

> **AMENDED (C1 finding) — the shim reports `tty` as `/dev/ttysNNN` while contract fixtures show `ttys002`: C2 normalises on ingest (`tty` without a `/dev/` prefix gets it added; anything not matching `^/dev/ttys[0-9]+$` after normalisation is stored as nil) so C5's exact-tty match always sees one form. Test `SessionRegistryTests.testTtyNormalisedToDevPrefix`. The shims are `LedgeShimCore` (no LedgeCore import): `ShimPaths` mirrors `Paths` by hand — `ShimPathsParityTests` in C2's test target must assert both resolve the same socket/ingest paths for a given LEDGE_HOME.**

> **AMENDED (S1/S3 findings) — `resolvedElsewhere` is inferred, not signalled (index §3.5/§3.6): the held connection does not close when the user answers in the terminal. Implement the sweep on later same-session events, expiry at `approvalTimeoutSec` (default stays 50), and `deny`+`interrupt:true` ⇒ session `idle` with no `Stop`. Match a PermissionRequest to its tool call on `session_id + tool_name + tool_input` (identical parallel calls are an accepted edge case). `Notification permission_prompt` arrives ~6 s after the hook starts; it must not create a second Approval. Tests: `ApprovalBrokerTests.testLaterPreToolUseSweepsPendingToResolvedElsewhere`, `testDenyInterruptSetsSessionIdleWithoutStop`, `testPermissionPromptNotificationDoesNotDuplicateApproval`, `testLateDecisionAfterSweepIsHarmless`.**

> **AMENDED (S5 finding) — the held `PermissionRequest` route MUST wait inside `request.body.consumeWithCancellationOnInboundClose` (or `collect()` then `withCancellationOnInboundClose`); a plain `await` is never cancelled when the shim dies (S5: 0/15 vs 25/25). On cancel, the Approval is removed within 100 ms. On shutdown, resolve all pending approvals with no-decision BEFORE stopping the server. Tests: `ApprovalBrokerTests.testShimKillCancelsPendingApproval`, `testShutdownResolvesPendingBeforeServerStop`.**

> **AMENDED (security review) — fail closed: a broker timeout, socket error, malformed reply or Ledge shutdown must NEVER produce an `allow` reply; the shim prints nothing so Claude falls through to its own terminal prompt. Add tests `ApprovalBrokerTests.testTimeoutNeverAllows`, `testMalformedDecisionNeverAllows`, `testShutdownReleasesWithNoDecision`.**

> **AMENDED — Resolutions #3/#6/#9: also create `Sources/LedgeClaude/ClaudeShared.swift` (shared registry/broker/metrics sink, `install(_:)` for tests); a subagent `PermissionRequest` creates an Approval on the parent; `Session.managed?` exists; `terminal` uses the ingest `tmux` flag.**
**Wave** 2 · **Depends** C1, T0.3, S1 (S5 via T0.3) · **Model** sonnet · **Owns** `Sources/LedgeClaude/{ClaudeService,ClaudeShared,ClaudeEvent,StatusMachine,SessionRegistry,ApprovalBroker,ToolSummarizer,GitRootResolver}.swift`, `Tests/LedgeClaudeTests/Claude*`, `…/StatusMachine*`, `…/Approval*`, `…/ToolSummarizer*`, `…/SessionRegistry*`

**Interfaces — Consumes:** `IngestHandling` (T0.3), `HookIngest`/`HookReply`/`StatuslineIngest`, `claude` slice shapes, settings `approvalTimeoutSec`/`onApprovalTimeout`.
  - **Produces:** slice `claude`, action `claude.decide` (`{approvalId,decision}`; unknown id or non-pending → `invalidState`).
  - **Cross-service wiring without touching Composition** (`ClaudeShared.swift`): `public final class ClaudeShared: Sendable { public static let shared = ClaudeShared(); … }` holding weak-style slots, each service's `init()` uses `.shared`, tests pass their own instance: `StatuslineSink { func statusline(_:) async }` (slot set by C3; `ClaudeService.statusline` forwards to it); `SessionMetricsUpdating { func update(_ u: MetricsUpdate) async }` with `MetricsUpdate{sessionId, cwd?, claudePid?, tty?, contextPct?, tokensIn?, tokensOut?, costUsd?, linesAdded?, linesRemoved?, model?, permissionMode?, ts}` (nil = leave the previous value; unknown session → created `idle`); `SessionReading { func session(id:) async -> Session?; func isExternal(id:) async -> Bool }` (C5); `SessionManaging { func records() async -> [SessionRecord]; func reap(sessionId:reason:) async; func demote(sessionId:) async }` with `SessionRecord{id,pid?,lastEventAt,status,hasPendingApproval}` (C6; excludes external sessions); `ExternalSessionSink { func setExternalSessions(_ s: [Session]) async }` (C7; merged into the slice, replaced wholesale per call, never reaped); `TerminalCapabilities { func canInject(terminal: TerminalKind, tty: String?) -> Bool }` (slot set by C5, triggers a republish).
  - Pure `StatusMachine.reduce(session: SessionState?, event: ClaudeEvent, ts: Int, hasPending: Bool) -> Transition`. `ApprovalBroker` (actor): `init(clock:, policy: @Sendable () async -> ApprovalPolicy{timeoutSec:Int,onTimeout:String}, lingerSec: Int = 5)`; `create(sessionId:tool:summary:detail:cwd:) async -> (Approval, AsyncStream<ApprovalDecision>)`; `decide(id:_:) throws`; `resolveHeld(id:as:)`; `ApprovalDecision = .allow | .deny(message:String?) | .none` (stream yields exactly once then finishes). `ToolSummarizer.summarize(tool:input:cwd:) -> (summary: String, detail: String?)`.
  - `GitRootResolving { func resolve(cwd:) -> (root:String, branch:String?)? }` real = walk up to `.git`, read `HEAD` (`ref: refs/heads/x` → "x", detached sha → nil, `.git` file `gitdir:` → follow), no `git` exec, cached per cwd.

**Decisions made here (not in §3.6):**
  - `UserPromptSubmit` activity is the fixed string "Thinking…" (prompt text is never stored)
  - `lastEventAt` = server receive time, `ts` is only for ordering
  - a `PermissionRequest` ALWAYS creates an Approval and a reply path even when its `ts` is stale (only the session status change is suppressed)
  - a new `PermissionRequest` or a `UserPromptSubmit` resolves older pending approvals of that session as `resolvedElsewhere` (reply `none`)
  - `SessionStart` on an existing session keeps its status
  - events for an unknown session (Ledge started mid-session) create it
  - `PostToolUse` is handled though not installed
  - `terminal` from `termProgram`: `Apple_Terminal`→`terminalApp`, `iTerm.app`→`iterm`, `vscode`→`vscode`, `tmux`→`tmux`, else `unknown`
  - `canInject` = `terminalCapabilities?.canInject(terminal,tty) ?? false`
  - `project` = basename(git root) else basename(cwd)
  - sessions sorted `needsYou`, `working`, `done`, `idle`, then `lastEventAt` desc. Subagent `PermissionRequest` (has `agent_id`) still creates an Approval on the parent (the hook blocks otherwise) — deviation from §3.6's last row, see gaps. **S1 default / change points:** default per index = long-poll design (dialog behaviour assumed shown while pending, `none` falls through, connection close = `resolvedElsewhere`)
  - if S1 says `none` does NOT fall through, only `ApprovalBroker`'s expiry reply changes (`.none` → whatever S1 found, e.g. exit-1 path, or `.deny` with the default timeout 25 s)
  - if no fall-through exists, `onTimeout` default flips to `"deny"`. If S5 says disconnect is not detected by Hummingbird, nothing here changes (cancellation still arrives through the `IngestHandling` contract).

- [ ] **Step 1: Failing tests.**
  - `StatusMachineTests.testTable` (`@Test(arguments:)`, one row per §3.6 line, each `(state, event) → (status, activity?, approvalEffect)`): SessionStart→idle; UserPromptSubmit from done→working; PreToolUse no pending→working + activity "$ ls"; PreToolUse with pending→stays needsYou, activity updated; PermissionRequest→needsYou + create; Notification `permission_prompt`, `elicitation_dialog`, `agent_needs_input`→needsYou without Approval; Notification `idle_prompt` from working→idle, from done→stays done; decision→working; PostToolUse same tool→resolve + working; Stop→done, activity = first 80 chars of `last_assistant_message` (81-char input → 80), resolves pending as `resolvedElsewhere`; SessionEnd→remove; any `agent_id` event (PreToolUse→parent activity only; Stop→ignored, parent NOT done; parent unknown→dropped, no card).
  - Ordering: `testOutOfOrderTsIgnored` (PermissionRequest ts 10 then PreToolUse ts 9 → still needsYou)
    - `testLatePreToolUseAfterNeedsYou`
    - `testSessionEndAppliesDespiteOlderTs`
    - `testStalePermissionRequestStillCreatesApproval` (ts < lastTs: approval + reply path exist, status unchanged).
  - `ApprovalBrokerTests`: `testDecideOnlyWhenPending` (second `decide` → `invalidState`)
    - `testStaleClickCannotApproveNewerRequest` (A resolved by Stop; B created for same session; `decide(A.id,.allow)` → `invalidState`, B still `pending`, B's stream has not yielded) [RF2]
    - `testDeadlineIsCreatedAtPlusTimeout` (50 s: pending at 49 s, `expired` at 50 s, stream yields `.none`; with `onTimeout "deny"` yields `.deny` and state still `expired`)
    - `testHeldRequestCancellationBecomesResolvedElsewhere`
    - `testResolvedLingersFiveSecondsThenDrops` (slice `approvals` contains it at 4 s, not at 5 s)
    - `testNewApprovalSupersedesOlderPendingOfSameSession`
    - `testPolicyReadAtCreateTime`.
  - `ToolSummarizerTests` table: Bash `{"command":"ls -la"}` → "$ ls -la"; 400-char command → exactly 160 chars ending "…"; newlines collapse to single spaces; `detail` = full command capped 2000; Edit/Write/MultiEdit `file_path:"/p/src/a.swift"` with cwd `/p` → "Edit src/a.swift" (outside cwd → absolute path); Read → "Read src/a.swift"; Grep `{"pattern":"TODO"}` → "Grep TODO"; Glob `**/*.ts` → "Glob **/*.ts"; unknown `mcp__x__y` → "mcp__x__y"; missing input keys → tool name only.
  - `ClaudeServiceTests`: allow round trip via `hook(_:)` (held until `decide`, returns `HookReply(.allow)`); cancel of the calling task → approval `resolvedElsewhere` and session `working`; terminal mapping table incl. `tmux`
    - `testCanInjectFalseUntilCapabilityThenTrue`
    - `testProjectAndBranchFromGitRoot` (temp dirs: `.git/HEAD` `ref: refs/heads/feat/x`; worktree `.git` file; detached → nil)
    - `testStatuslineForwardedToSink`
    - `testExternalSessionsMergedAndNotInRecords`
    - `testReapResolvesPendingApprovalsAsResolvedElsewhere`; `claude.decide` unknown id → `invalidState`
    - `testNoSecretsInLogs` (Logger spy; sentinel Bash command `SENTINEL_rm_-rf_7f3a9c` through PermissionRequest, PreToolUse and decide: for every 8-character window of the sentinel no log line contains it; at least one line contains `tool=Bash` and `bytes=`; `hub.snapshot()` is not logged).
- [ ] **Step 2: Run** `swift test --filter 'StatusMachineTests|ApprovalBrokerTests|ToolSummarizerTests|ClaudeServiceTests'` → FAIL. **Step 3: Implement** (registry is an actor; publishes `claude` after every mutation, coalesced per run-loop turn; `deadlineAt = createdAt + timeoutSec`). **Step 4: Run** → PASS. **Step 5: Commit** `feat(claude): ingest handlers, session registry, approval broker`.

**Acceptance:** green; `swift test` for the whole `LedgeClaudeTests` target green; no `print`/`NSLog` call sites in the module that could carry tool input (grep check in the test `testNoPrintStatementsInClaudeModule` scanning `Sources/LedgeClaude` for `print(`/`NSLog(`).
**Review Focus pins:** RF2 (`testStaleClickCannotApproveNewerRequest`), RF3 (`testOutOfOrderTsIgnored`, `testSessionEndAppliesDespiteOlderTs`), RF1 server side (`testDeadlineIsCreatedAtPlusTimeout`: hook timeout is approvalTimeoutSec+20, so the broker always answers first).

---

## C3 — UsageService + StatuslineStore

> **AMENDED (S1/S3 findings) — real statusline shape (docs/spikes/S3-*.md): `rate_limits` appears ~5 s into a session, before any API response; `five_hour` and `seven_day` can be independently absent (a 5-hour window can vanish after its reset: show last-known with an 'as of' time, never 0%); `used_percentage` is an Int; `resets_at` is int epoch seconds; `spend_limit` optional; `context_window.used_percentage` is null for the first captures (decode null, show '—'); unknown extra keys (`remaining_percentage`, `current_usage`, `prompt_cache`, `session_name`, `effort.level`, `exceeds_200k_tokens`) are ignored. `refreshInterval` is honoured while idle (5 s), so the wrapper/installer sets `statusLine.refreshInterval: 5` only if the user's original statusLine has none.**
**Wave** 2 · **Depends** C2, T0.3, S3 · **Model** sonnet · **Owns** `Sources/LedgeClaude/{UsageService,StatuslineStore}.swift`, `Tests/LedgeClaudeTests/{Usage,Statusline}*`

**Interfaces — Consumes:** `StatuslineSink`, `SessionMetricsUpdating` (C2, via `ClaudeShared`), fixtures `contracts/fixtures/statusline/{full,no-rate-limits,null-context,spend-limit}.json` (read by `#filePath`-relative path, read-only).
  - **Produces:** slice `usage` `{fiveHour?,sevenDay?,asOf?,source}`; `StatuslineParser.parse(_ i: StatuslineIngest) -> StatuslineSnapshot` (all optional); `UsageStore` persistence `$LEDGE_HOME/usage.json` `{v:1, fiveHour?:{usedPct,resetsAt,asOf}, sevenDay?:…}` (numbers only, atomic via ConfigStore). `UsageService.start` registers itself as `shared.statuslineSink`.
  - **S3 default / change points:** default (index) = `rate_limits` present with `resets_at` as integer epoch seconds and windows independently absent; if S3 says `rate_limits` absent on this account → the service still runs but acceptance becomes the explicit state asserted by `testNoneStateWhenNeverReported` (slice `ok`, `source:"none"`, no windows; U3 shows the "Not reported by Claude Code on this plan/version" hint); if S3 shows `resets_at` is not an integer (ISO string, float) → only `ResetsAtDecoder.decode(_ v: JSONValue) -> Int?` changes (it accepts Int and Double now; strings currently return nil and log "resets_at unsupported shape"); `permission_mode` and `workspace` field names in the statusline JSON are taken from the S3 raw capture (default key `permission_mode`, absent → leave unchanged).

- [ ] **Step 1: Failing tests:** `testParseFull` (contextPct, tokensIn/out, costUsd, lines ±, model `display_name`, both windows)
    - `testParseNullContext` (`contextPct == nil`, others parsed)
    - `testParseNoRateLimits` (no windows; nothing zeroed)
    - `testSpendLimitParsedButNotMappedToWindows`
    - `testUsedPctClampedAndInvalidWindowIgnored` (-5, NaN, 101 → clamp 0…100 only for finite values in range 0…100.0001, otherwise the window is ignored)
    - `testSessionMetricsForwardedToUpdater` (fake `SessionMetricsUpdating` receives the `MetricsUpdate` once per statusline)
    - `testUnknownSessionCreatedFromStatusline` (uses the real registry: session appears `idle` with cwd/pid/tty from the ingest, terminal `unknown` until a hook arrives)
    - `testFreshestAsOfWinsPerWindow` (session A asOf 100 says 40 %, session B asOf 90 says 38 % arrives later → stays 40; B asOf 110 → 38; the two windows are independent)
    - `testMissingWindowKeepsPreviousNotZero`
    - `testExpiredWindowDroppedOnThirtySecondTick` (ManualClock past `resetsAt` → window nil, both nil → `source:"none"`, `asOf` nil)
    - `testIncomingWindowAlreadyExpiredIgnored`
    - `testPersistsAndRestoresWithSourceStatusline` (write → new service on same home → slice shows windows, `source:"statusline"`, `asOf` = the stored value, so the UI can print "as of HH:MM")
    - `testRestoredExpiredWindowDropped`
    - `testPersistCoalescedToOnePerFiveSeconds`
    - `testNoneStateWhenNeverReported`
    - `testUsageFileContainsNoSessionDataOrPaths` (file keys ⊆ {v, fiveHour, sevenDay, usedPct, resetsAt, asOf}).
- [ ] **Step 2: Run** `swift test --filter 'UsageServiceTests|StatuslineStoreTests'` → FAIL. **Step 3: Implement. Step 4: Run** → PASS. **Step 5: Commit** `feat(claude): statusline store + usage service`.

**Acceptance:** green. **Review Focus pins:** none (Global "missing data is never zero" → `testMissingWindowKeepsPreviousNotZero`).

---

## C4 — InstallerService + InstallPlanner

> **AMENDED (S1/S3 findings) — install plan adds async `PostToolUse` and `PostToolUseFailure` hooks per index §3.5; the live gate verifies they fire and reports if not.**

> **AMENDED (S5 finding) — after copying the shim into `~/.ledge/bin`, exec it once with `--selftest` (a fresh binary's first run costs 25–80 ms and would otherwise hit the user's first hook).**
**Wave** 2 · **Depends** C1, T0.3, S3 · **Model** sonnet · **Owns** `Sources/LedgeClaude/{InstallerService,InstallPlanner,ShimDeployer}.swift`, `Tests/LedgeClaudeTests/{Install,ShimDeployer}*`

**Interfaces — Consumes:** index §3.5 hook shapes, `InstallPlan` from `contracts/schema/installplan.json` (assumed `Change{kind,path,summary}`; verify), `ConfigStore`.
  - **Produces:** actions `claude.install.preview` (→ `InstallPlan`), `.apply` (→ `{backupPath}`; `""` when the plan is empty and nothing was written), `.uninstall` (→ `{}`). `InstallPlanner.plan(settings: JSONValue, shim: ShimPaths, cfg: InstallConfig) throws -> InstallPlan` (pure) with `ShimPaths{hook,statusline: String}` (strings exactly as written to settings, e.g. `~/.ledge/bin/ledge-hook`), `InstallConfig{approvalTimeoutSec: Int}`; throws `PlanError.notAnObject`. `InstallerService.init(settingsPath: URL, savedStatuslinePath: URL, shim: ShimPaths, deployer: ShimDeployer, clock:)` plus `init()` that calls the pure `InstallerService.defaultSettingsPath(env:home:) throws -> URL` (`CLAUDE_CONFIG_DIR ?? ~/.claude` + `/settings.json`; throws `unavailable` "Refusing to touch ~/.claude while LEDGE_HOME is set" when `LEDGE_HOME` is set and `CLAUDE_CONFIG_DIR` is not). `ShimDeployer.deploy() throws` copies `Contents/Helpers/{ledge-hook,ledge-statusline}` to `binDir` (dir `0755`; copy to a temp file in the same dir, `chmod 0755`, `rename` — never overwrite in place, which would invalidate the code signature and get the shim SIGKILLed; skip when the destination's SHA-256 equals the source) and is called from `start(hub:)`; no bundle (dev `swift run`) → logged and skipped.
**Planner rules:**
  - Our entries are recognised by a hook `command` containing `/.ledge/bin/ledge-`. Events, in order: `PermissionRequest` (`timeout = approvalTimeoutSec + 20`, sync), then `SessionStart, SessionEnd, UserPromptSubmit, PreToolUse, Notification, Stop` (`"async": true`).
  - Per event: ensure `hooks[event]` is an array and APPEND our matcher group `{"hooks":[{"type":"command","command":"<shim.hook> <Event>", …}]}` (no `matcher` key = all) unless one of ours exists (equal → no change; stale timeout/command → update in place).
  - `statusLine`: absent → `{type:"command", command: shim.statusline}`; present and ours → ensure command equals, keep other keys; present, `type == "command"`, not ours → replace ONLY `command`, keep `padding`/`refreshInterval`/other keys; present with another `type` → leave untouched and warn "statusLine type X is not supported; usage metrics unavailable".
  - Warnings: `disableAllHooks == true` → "disableAllHooks is true; Ledge hooks will not run"; another `PermissionRequest` hook exists → "Another PermissionRequest hook is configured; decision order is undefined".
  - `diffText` = unified line diff of both sides rendered canonically (sorted keys, 2 spaces) so reformatting never shows as noise; `newSettings` is written canonically too (the user's key order is not preserved; the byte-identical backup is the safety net; semantic equality is the contract). Every unrelated key survives untouched.
**Apply pipeline (InstallerService):**
  - `preview` reads the file (missing/empty → `{}`; BOM, comments, trailing commas, invalid JSON or non-object → `badRequest` "not strict JSON", no write; a symlinked settings file is resolved and the target is written) and stores `(sha256, mtimeNs, plan)` in memory.
  - `apply` requires a prior preview else `invalidState`; re-reads and compares sha256 AND mtime (mismatch → `invalidState` "settings changed since preview"); copies the bytes to `<settings>.ledge-backup-<unix ms>` (0600); saves the user's non-ours `statusLine` object to `savedStatuslinePath` (`$LEDGE_HOME/original-statusline.json`, see gaps); writes `newSettings` to a temp file in the same directory preserving the original mode, re-stats the original, then `rename`.
  - `uninstall`: backup first; remove only entries whose command contains the marker (drop groups left with no hooks, event keys left empty, and the `hooks` key if it ends up empty; known limitation: an originally present but empty `"hooks": {}` comes back absent); restore `statusLine` from the saved file (then delete it), or remove `statusLine` when it is ours and nothing was saved; a non-ours `statusLine` is left alone.

- [ ] **Step 1: Failing tests (all on temp dirs and fixture JSON; the real `~/.claude` is never read or written, asserted by `testNoRealHomeAccess` using an injected path and a unique temp root):** `InstallPlannerTests`: `testFreshFile` (`{}` → 7 events + statusLine, PermissionRequest `timeout == 70` at default 50, others `async == true`)
    - `testExistingPluginHooksPreserved` (fixture with a plugin `PreToolUse` group → both groups present, plugin group first and byte-equal as JSON values)
    - `testExistingStatusLineKeepsPaddingAndRefresh` (`{type,command:"~/.claude/sl.sh",padding:2,refreshInterval:5}` → command replaced, padding/refresh intact)
    - `testIdempotent` (plan on `newSettings` → `changes.isEmpty`, `diffText.isEmpty`)
    - `testStaleTimeoutUpdatedInPlace` (approvalTimeoutSec 50→90 → one `update` change, no duplicate group)
    - `testUnrelatedKeysUntouched` (`env`, `permissions`, `model`, unknown future keys)
    - `testDisableAllHooksWarning`
    - `testUnsupportedStatusLineTypeWarnsAndUnchanged`
    - `testOtherPermissionRequestHookWarning`
    - `testNonObjectThrows`. `InstallerServiceTests`: `testApplyWritesBackupByteIdentical` (SHA-256 of backup == original bytes)
    - `testApplyAtomicNoTempLeftover`
    - `testConcurrentModificationAborts` (preview, mutate file, apply → `invalidState`, file equals the mutated bytes, no backup created; also a touch-only mtime change aborts)
    - `testApplyWithoutPreviewInvalidState`
    - `testRefusesDirtyInputs` table (UTF-8 BOM, `//` comment, `/* */`, trailing comma, truncated JSON, top-level array → `badRequest`, file bytes unchanged, no backup)
    - `testMissingFileCreatesIt`
    - `testSymlinkedSettingsKeepsLink`
    - `testUninstallRoundTripEqualsOriginal` over four originals (`{}`, plugin hooks, existing statusLine with padding/refreshInterval, both) comparing `JSONValue ==`, and the saved file is gone afterwards
    - `testUninstallLeavesForeignEditsAlone` (user added a hook after install → kept)
    - `testUninstallWhenStatusLineChangedByUserLeavesIt`
    - `testDefaultSettingsPathResolver` table (`CLAUDE_CONFIG_DIR=/x` → `/x/settings.json`; unset → `<home>/.claude/settings.json`; `LEDGE_HOME` set and no `CLAUDE_CONFIG_DIR` → `unavailable`); `ShimDeployerTests`: copies with mode `0755`, skips when hash equal, replaces atomically (inode changes) when different, no bundle → no throw.
- [ ] **Step 2: Run** `swift test --filter 'InstallPlannerTests|InstallerServiceTests|ShimDeployerTests'` → FAIL. **Step 3: Implement. Step 4: Run** → PASS. **Step 5: Commit** `feat(claude): settings installer, planner, shim deployer`.

**Acceptance:** green; `scripts`-free manual check left to Q4 (real install on a COPY of the real settings: backup byte-identical, uninstall semantically identical).
**Review Focus pins:** Global dev-safety (no test touches `~/.claude`; the build agents' own sessions can never be hooked by this task).

---

## C5 — TerminalService (Terminal.app / iTerm / tmux)

> **AMENDED (S2 findings, docs/spikes/S2-terminal-injection.md; these OVERRIDE conflicting text below, incl. every mention of `sendEscape`/Escape) — (1) `TerminalDriving.sendInterrupt(tty:)` replaces `sendEscape`: it does `do script (ASCII character 3)` (Ctrl-C) once, only while the session status is `working`; Escape (ESC+CR) does NOT interrupt. No hook fires after an interrupt, so Ledge sets the session `idle` itself. A second Ctrl-C at idle may exit Claude, so never send it unless `working` (test `InterruptGateTests`). (2) Submit: send the text, wait 0.5 s, then send a bare Enter — the injected CR alone submits only up to ~60 bytes. (3) Cap prompts at 600 bytes (`InjectValidator` → `invalidParams` with message 'Prompt too long (max 600 bytes)'); longer text is wrapped in `<pasted_content>` by Claude and split at 1024 bytes; for long content the UI injects a short `@/path` prompt instead. (4) Pass text to osascript as argv/handler parameter (no escaping needed); if AppleScript source is generated, escape `\\` to `\\\\` first then `"` to `\"`. Emoji, ü, $HOME, backticks, raw LF are byte-identical. A multi-line prompt of ≤600 bytes arrives as one prompt. (5) Match the tab by EXACT tty only; never fall back to the front tab; never inject while a permission dialog is open (the injected CR would pick option 1, 'Yes') — injection is allowed only for `idle`/`done` (the existing rule; `needsYou` is `invalidState` even with `force`). (6) D7 tmux launcher is NOT needed. Tests: `TerminalAppDriverTests.testSubmitSendsTextThenSeparateEnter`, `testInterruptIsCtrlC`, `InjectValidatorTests.testRejectsOver600Bytes`, `testNeverFallsBackToFrontTab`.**

> **AMENDED — Resolutions #3/#5/#10: serves only non-managed sessions (C7 precedes it); inject into `needsYou` is `invalidState` even with `force`; image path check uses `Paths.captures`/`Paths.canvas`; also reads S4 for osascript attribution.**
**Wave** 2 · **Depends** C2, T0.3, S2 (also S4 for the runner choice, see gaps) · **Model** sonnet · **Owns** `Sources/LedgeClaude/{TerminalService,TerminalDrivers,TerminalCommandRunning,AppleScriptEscape}.swift`, `Tests/LedgeClaudeTests/Terminal*`

**Interfaces — Consumes:** `SessionReading`, `ExternalSessionSink.isExternal` (C2), `Paths` (captures/canvas dirs).
  - **Produces:** actions `claude.inject|injectImage|interrupt|focusTerminal`; capability slot `TerminalCapabilities`.
  - `TerminalDriving { func inject(tty:text:) async throws; func sendEscape(tty:) async throws; func focus(tty:) async throws; func open(dir:) async throws }` (throws `TerminalError.noMatchingTab|.ambiguousTab(n)|.automationDenied|.unsupported|.scriptFailed(String)`); `ScriptRunning { func run(_ script: String) async throws -> String }` (real `OsascriptRunner` pipes the script on stdin to `/usr/bin/osascript -` so prompt text never appears in `ps`; maps error -1743 to `.automationDenied`); `CommandRunning { func run(_ exe:String,_ args:[String], stdin: Data?, timeout: Duration) async throws -> CommandResult{status,stdout,stderr} }` (also consumed by C7); `ClipboardWriting { func write(_ text: String) }` (real `NSPasteboard`, marks the item `org.nspasteboard.TransientType` so Ledge's own clipboard history ignores it); `appleScriptEscape(_:) -> String` (`\`→`\\`, `"`→`\"`); `shellQuote(_:)` (single-quote, `'`→`'\''`); `InjectValidator.validate(_ text:) throws` (non-empty, single line: no `\n \r U+0085 U+2028 U+2029`, ≤ 2000 `Character`s, no C0/C1 control characters or DEL → `badRequest`).
  - Drivers: `TerminalAppDriver(scripts:)`, `ITermDriver(scripts:)` (P2: inject only, others `.unsupported`, untested live), `TmuxDriver(commands:)` (P2/D7: `tmux list-panes -a -F "#{pane_tty}\t#{pane_id}"` must match exactly one pane, then `send-keys -t <pane> -l -- <text>` followed by `send-keys -t <pane> Enter`; binary searched in `/opt/homebrew/bin`, `/usr/local/bin`).
**Exact Terminal.app inject script (golden)**, tty must match `^/dev/ttys[0-9]+$` before interpolation:
```
tell application "Terminal"
	set matches to {}
	repeat with w in windows
		repeat with t in tabs of w
			if (tty of t) is "<tty>" then set end of matches to t
		end repeat
	end repeat
	if (count of matches) is not 1 then return "ERR:" & (count of matches)
	do script "<escaped text>" in item 1 of matches
	return "OK"
end tell
```
`ERR:0`/`ERR:n>1` → `unavailable`. `focus` = same lookup then `set selected of t to true`, `set index of w to 1`, `activate`. `open(dir:)` = `do script "cd <appleScriptEscape(shellQuote(dir))> && claude"` (new window; dir must be absolute with no control chars). **S2 default / change points:** default (all of a, b, c, g pass) = `do script`; Interrupt default = `do script (ASCII character 27) in <tab>`; if S2 (e) fails → `EscapeStrategy` constant flips to `.keystroke` (raise tab, then System Events `key code 53`, requires Accessibility; when not granted `claude.interrupt` returns `unsupported`); if S2 (a) or (b) fails → D7: `TmuxDriver` becomes the only `canInject` driver and `TerminalAppDriver` is demoted to `focus`; if S2 (f) shows an open permission dialog consumes injected text, `force` must never override `needsYou` (this is already the stricter default below); if S4 shows an `osascript` child does not inherit Ledge's Automation grant, swap the default `ScriptRunning` to an in-process `NSAppleScriptRunner` (same protocol, adapter file only).
**Gating:**
  - Session via `SessionReading` (unknown → `notFound`; external/managed id → return `nil` so C7 serves it).
  - Status `idle`/`done` inject; `working` requires `force == true`; `needsYou` is ALWAYS `invalidState` (stricter than the brief until S2 (f) proves otherwise; constant `forceOverridesNeedsYou = false`).
  - Missing/invalid tty → `unavailable`; terminal kind `vscode`/`unknown` → clipboard fallback, result `{via:"clipboard"}`; automation denied → `denied`.
  - `claude.injectImage` text = `"<caption> @<path>"` (no caption → `@<path>`; spaces in the path are backslash-escaped, see gaps); `path` must canonicalise (`resolvingSymlinksInPath`) to a regular file under `paths.captures` or `paths.canvas` (prefix check includes the trailing `/`), else `denied`.

- [ ] **Step 1: Failing tests:** `AppleScriptEscapeTests.testFuzzRoundTrip` (500 seeded random strings over printable Unicode plus `" \ ' $ \`` and emoji; a reference AppleScript-literal reader written in the test inverts the escape exactly; the escaped form never contains an unescaped `"` or a lone `\`), `testLiveOsascriptEchoesFuzz` (gated: `return "<escaped>"` through real `osascript -` equals the input for 200 strings incl. `ü` and emoji); `ShellQuoteTests` (`it's` → `'it'\''s'`, spaces, `$HOME`); `InjectValidatorTests` table (empty, `a\nb`, `a\rb`, U+2028, 2001 chars, tab, ESC, DEL rejected; 2000 chars with emoji accepted)
    - `TerminalAppDriverTests.testInjectScriptGolden` (exact string above for tty `/dev/ttys003`, text `say "hi" \ ü 😀`)
    - `testSendEscapeScriptGolden`
    - `testFocusScriptGolden`
    - `testOpenDirScriptGolden` (dir `/Users/me/My Proj/it's`)
    - `testTtyInjectionAttemptRejected` (`/dev/ttys1" & (do shell script "x") & "` → `badRequest`, runner never called)
    - `testWrongTtyNoMatchIsUnavailable` (runner returns `ERR:0`)
    - `testAmbiguousTabUnavailable` (`ERR:2`)
    - `TmuxDriverTests` (argv goldens with `FakeCommandRunning`, two panes same tty → unavailable)
    - `TerminalServiceTests`: `testBusyWithoutForceIsInvalidState` (working, no force) [RF4]
    - `testBusyWithForceInjects`
    - `testNeedsYouAlwaysInvalidState`
    - `testIdleAndDoneInject`
    - `testInjectIntoVSCodeSessionGoesToClipboard` (`via:"clipboard"`, text on fake pasteboard, runner never called)
    - `testUnknownTerminalClipboard`
    - `testNoTtyUnavailable`
    - `testExternalSessionReturnsNil`
    - `testAutomationDeniedMapsToDenied`
    - `testInjectImageBuildsTextAndRequiresCapturesOrCanvas` (`/etc/passwd`, `…/captures/../secret`, a symlink pointing outside → `denied`; valid path → text `look @/…/captures/a.png`)
    - `testCapabilityPublishedOnStart` (fake `ClaudeShared` sees `canInject(.terminalApp, "/dev/ttys003") == true`, `(.vscode, …) == false`)
    - `testInterruptUsesConfiguredStrategy`
    - `testPromptTextNeverInLogs` (Logger spy)
    - `testLiveTerminalAppRoundTrip` (gated and additionally requires `LEDGE_LIVE_TERMINAL=1`; sandbox dir only).
- [ ] **Step 2: Run** `swift test --filter 'AppleScriptEscapeTests|ShellQuoteTests|InjectValidatorTests|TerminalAppDriverTests|TmuxDriverTests|TerminalServiceTests'` → FAIL. **Step 3: Implement. Step 4: Run** → PASS. **Step 5: Commit** `feat(claude): terminal bridge with applescript, tmux, clipboard fallback`.

**Acceptance:** green; golden strings byte-identical to those above.
**Review Focus pins:** RF4 — `testBusyWithoutForceIsInvalidState`, `testWrongTtyNoMatchIsUnavailable`, `testInjectIntoVSCodeSessionGoesToClipboard`, `testTtyInjectionAttemptRejected`.

---

## C6 — ReaperService
**Wave** 2 · **Depends** C2, T0.3 · **Model** sonnet · **Owns** `Sources/LedgeClaude/ReaperService.swift`, `Tests/LedgeClaudeTests/Reaper*`

**Interfaces — Consumes:** `SessionManaging` (C2, via `ClaudeShared`).
  - **Produces:** no slice, no actions (`handle` → `nil`).
  - `ProcessInspecting { func startTime(of pid: Int32) -> Int? }` (unix seconds from `proc_pidinfo(PROC_PIDTBSDINFO).pbi_start_tvsec`; `nil` = no such process). Tick every 10 s on `LedgeClock`; the service keeps `tracked[sessionId] = (pid, startedAt)` recorded the first time a record's pid is observed (≤ 10 s after the hook delivered it; a re-reported different pid replaces the entry).
**Rules:**
  - Pid known: start time `nil` → reap (`.processGone`); start time ≠ tracked → reap (`.pidReused`); first sight with `nil` → reap.
  - Pid known and alive, no event for ≥ 3600 s, status ≠ `idle`, no pending approval → `demote`.
  - No pid known: never reaped by liveness; reaped only when silent ≥ 21 600 s (6 h) (`.silent`).
  - Reap drops the tracking entry; pending approvals are resolved by C2's `reap` as `resolvedElsewhere`.

- [ ] **Step 1: Failing tests (fake `SessionManaging` recording calls, fake `ProcessInspecting` table, `ManualClock`):** `testPidReuseAliveButDifferentStartTimeIsReaped` [RF3]
    - `testCrashWithoutSessionEndReaped` (inspector returns nil after first sight)
    - `testAliveSameStartTimeKept`
    - `testStartTimeRecordedAtFirstSight` (first inspect returns 100; later 100 → kept; a status change in between does not re-record)
    - `testPidChangeReRecords`
    - `testFirstSightDeadReaped`
    - `testDemotionBoundary` (3599 s no, 3600 s yes; already `idle` not demoted again; pending approval blocks demotion)
    - `testNoPidNeverReapedByLivenessButReapedAtSixHours` (5 h 59 m kept, 6 h reaped)
    - `testLiveButSixHoursSilentIsDemotedNotReaped`
    - `testTickCadenceTenSeconds`
    - `testStopCancelsLoop`
    - `testLiveInspectorReportsOwnProcessStartTime` (gated).
- [ ] **Step 2: Run** `swift test --filter ReaperServiceTests` → FAIL. **Step 3: Implement. Step 4: Run** → PASS. **Step 5: Commit** `feat(claude): reaper with pid + start-time liveness`.

**Acceptance:** green. **Review Focus pins:** RF3 — `testPidReuseAliveButDifferentStartTimeIsReaped`, `testCrashWithoutSessionEndReaped`.

---

## C7 — ManagedSessionService (P1)

> **AMENDED — Resolutions #3/#9: listed BEFORE C5 in Composition; handles `claude.inject|interrupt|focusTerminal` only for `managed` sessions (return nil otherwise); `claude.newSession` takes `prompt?`.**
**Wave** 2 · **Depends** C5 · **Model** sonnet · **Owns** `Sources/LedgeClaude/ManagedSessionService*.swift`, `Tests/LedgeClaudeTests/ManagedSession*`

**Interfaces — Consumes:** `CommandRunning`, `TerminalDriving.open(dir:)`, `InjectValidator` (C5), `ExternalSessionSink` (C2).
  - **Produces:** action `claude.newSession{dir,managed[,prompt]}` → `{sessionId?}`; also answers `claude.inject` ONLY for external ids (C5 returns `nil` for them). `ClaudeBinaryLocator` (searches `~/.local/bin/claude`, `/opt/homebrew/bin/claude`, `/usr/local/bin/claude`, `~/.claude/local/claude`; a GUI app's PATH is minimal).
  - `DirectoryChecking { func isDirectory(_ path: String) -> Bool }`.

- [ ] **Step 1 (verify, then record):** run `claude --help`, `claude agents --help`, `claude --bg --help` (and `claude --version`) on this machine and paste the relevant flag lines plus the date into the header comment of `ManagedSessionService.swift` and the fixtures file. If they differ from the docs-reported `claude --bg "<prompt>"`, `claude agents --json --all --cwd <path>`, `claude --resume <id> "<prompt>"`, `claude logs`, `claude stop`, STOP and report `BLOCKED C7` with the observed help text; write no speculative flags. Also record one real `claude agents --json --all --cwd <spikes/sandbox>` output (scrubbed) as `ManagedSessionFixtures.swift`, plus the status strings it uses, which define the status mapping (default for unknown strings: `idle`; running→`working`, needs-input→`needsYou`, finished→`done` only as confirmed by the fixture).
- [ ] **Step 2: Failing tests (fake `CommandRunning` returning the recorded fixtures, fake `TerminalDriving`, `ManualClock`):** `testUnmanagedValidatesDirThenOpensViaDriver` (existing dir → `driver.open(dir:)` called once, result `{}`/no sessionId); `testMissingDirAndFilePathAreBadRequest` (no driver call); `testManagedArgvExact` (`claude --bg "<prompt>"` as argv, `cwd == dir`, no shell; id parsed from the fixture); `testManagedWithoutPromptUnsupported` (until the contract adds `prompt?`, see gaps); `testClaudeBinaryMissingUnavailable`; `testPollMapsFixtureToSessions` (every 5 s on `ManualClock`, `claude agents --json --all --cwd <dir>` for each dir this run launched managed sessions in; `terminal:"unknown"`, `canInject:true`, `project` = basename(cwd), `status` by the fixture mapping) and pushes them through `ExternalSessionSink`; `testRemovedAgentDropsFromSessions`; `testPollFailureKeepsLastSessionsNoCrash`; `testInjectManagedBuildsResumeArgv` (`claude --resume <id> "<text>"` argv, 10 s timeout, validation reused: multi-line text → `badRequest`); `testInjectForNonExternalIdReturnsNil`; `testInterruptForExternalUnsupported`.
- [ ] **Step 3: Run** `swift test --filter ManagedSessionServiceTests` → FAIL. **Step 4: Implement. Step 5: Run** → PASS. **Step 6: Commit** `feat(claude): managed sessions via claude --bg`.

**Acceptance:** green; header comment records the verified flags and date. **Review Focus pins:** RF4 — managed inject reuses `InjectValidator` (single line, ≤ 2000, no control characters).

---

## Contract gaps found
1. **Clock:** index §2.1 lists `Clock` in `LedgeCore` but T0.3's file list has none. Plan assumes T0.3 produces `Sources/LedgeCore/Clock.swift`: `public protocol LedgeClock: Sendable { func now() -> Date; func sleep(for: Duration) async throws }`, `SystemClock`, and a public `ManualClock` with `advance(by:)`. If absent, every W2 task is BLOCKED (§6.4).
2. **T0.3 API details unpinned** (assumed, rename in one place if different): `Hub(paths: Paths)`, `Paths(home: URL)` incl. `captures`/`canvas`, snapshot decode helper `envelope.decode(SystemSlice.self)` (§3.4 returns an untyped `SliceEnvelope`, T0.2 defines `SliceEnvelope<T>`), `LedgeError(code:message:)`, `LedgeLogging`/`LedgeLog.shared`, `HookReply(decision:message:)` with an enum decision.
3. **`handle(...) -> Data?` uses `nil` for "not mine"**, so a no-result success is ambiguous. Plan convention: return `Data("{}".utf8)`; the router must wrap it as `{ok:true}`.
4. **Cross-service wiring with a frozen Composition:** C2–C7 must share state (statusline sink, metrics, terminal capability, reaper, external sessions) but `Composition.swift` only calls `init()`. Plan adds `ClaudeShared.shared` (C2-owned) as the rendezvous.
5. **Settings/modes schema names assumed from the brief** (`scanRoots`, `pinnedServers`, `city{name,latitude,longitude}`, `repoOpener`, `promptTemplates`, `startedAt` as unix seconds): verify against `contracts/schema/settings.json`. The `modes` `Action` type is undefined (assumed `{action,params}`), and there is no action to edit presets or set `modes.active` (`mode.apply` is I4's); B7 exposes `setActiveMode` but I4 has no sanctioned handle to the instance.
6. **T0.1 test targets:** no `ledge-hookTests`/`ledge-statuslineTests` targets or LedgeProto test dependency are specified; `Tests/LedgeCoreTests/**` is owned by T0.3 while B7 owns `…/Stores/**` (resolved by subdirectory).
7. **Missing spike dependencies:** C1 must also read S1 Q6 (native installs may exec a versioned binary, so basename `claude` may never match); C5 must also read S4 (osascript child vs in-process `NSAppleScript` Automation attribution).
8. **§3.6 last row vs subagent PermissionRequest:** "any event with `agent_id` updates activity only" would leave a blocked hook unanswered; plan creates the Approval on the parent session.
9. **`TMUX` env is not transported** by `HookIngest`; plan relies on `TERM_PROGRAM == "tmux"` (tmux ≥ 3.2).
10. **`original-statusline.json` location:** index §3.5 says `~/.ledge/`, the C1/C4 briefs say `$LEDGE_HOME/`; plan uses `paths.appSupport` (shims already resolve it). `Paths.binDir` under `LEDGE_HOME` is unspecified; the `/.ledge/bin/ledge-` recognition marker needs real paths to contain it.
11. **Installer path vs freeze:** the brief says only Composition resolves `CLAUDE_CONFIG_DIR`, but Composition is frozen and calls `init()`; plan keeps a pure `defaultSettingsPath(env:home:)` inside `InstallerService` plus a refusal when `LEDGE_HOME` is set without `CLAUDE_CONFIG_DIR`.
12. **Session lacks `canInterrupt` and `managed` flags:** the UI cannot hide Interrupt when the Escape path is unavailable (action returns `unsupported`), and `claude.inject` is implemented by both C5 and C7 (disambiguated by C5 returning `nil` for external ids).
13. **`claude.newSession{dir,managed}` has no `prompt`,** but `claude --bg "<prompt>"` needs one; contract should add `prompt?:String` (managed returns `unsupported` until then).
14. **`@path` for images with a space:** Ledge's default captures dir sits under `~/Library/Application Support/Ledge/`; S2 does not test spaces in `@path`. Recommend `captures/` and `canvas/` live under a no-space path (e.g. `~/.ledge/`), or add an S2 case; plan backslash-escapes spaces meanwhile.


## Resolutions (orchestrator, applied to index §2.1, §3.4–§3.7)
1. `LedgeClock`/`SystemClock`/`ManualClock`, `CommandRunning`, `LedgeError`, `DisplayChooser` are created by T0.3 (read "Clock" in this file as `LedgeClock`).
2. T0.3 names are pinned in index §3.4: `Hub(paths:)`, `Paths(appSupport:dotLedge:)`, `LedgeLogging`, `HookReply.Decision`; `handle` returns `nil` = not mine, `Data("{}".utf8)` = success with no result (router wraps to `{ok:true}`).
3. Cross-service state: `ClaudeShared` (C2) is accepted; tests inject via `ClaudeShared.install(_:)`. C7 precedes C5 in Composition and handles only `managed` sessions.
4. Settings field names are fixed in index §3.7; a mode preset action is `{action, params}`; `modes.setActive{id?}` is handled by B7 and called by I4 (B7 additionally exposes it, nothing else edits presets at runtime).
5. **C1 shim code lives in `Sources/LedgeShimCore/**` (new library target, T0.1) with a thin `main.swift` in each executable; C1 owns all three directories plus `Tests/LedgeShimCoreTests/**`.** C1 also depends on S1 Q6 (native installs may exec a versioned binary: widen the `claude` match to basename `claude` OR path containing `/claude/versions/` per S1 evidence). C5 also depends on S4 (osascript subprocess vs in-process `NSAppleScript` TCC attribution): the default is the `/usr/bin/osascript` subprocess behind `ScriptRunning`.
6. Subagent `PermissionRequest` creates an Approval on the parent session (index §3.6).
7. Ingest carries `tmux: Bool?`; tmux kind = `tmux == true`.
8. Paths: `original-statusline.json` is `Paths.originalStatusline` (`dotLedge`), sockets/token are under `appSupport`; with `LEDGE_HOME` set both roots are inside it. Captures/canvas are `Paths.captures`/`Paths.canvas` under `dotLedge` (no spaces).
9. `Session.managed?` and `claude.newSession.prompt?` added to the contract.
10. Accepted as written: C5 treats `needsYou` as `invalidState` for inject even with `force` (injecting into a live permission dialog would answer it); B2 makes any other-uid process non-killable.
