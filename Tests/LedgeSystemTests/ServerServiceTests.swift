import Darwin
import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeSystem

private let live = ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"

private func expectFailure(_ code: ErrorCode, _ body: () async throws -> Void) async {
    do {
        try await body()
        Issue.record("expected \(code)")
    } catch let e as LedgeError {
        #expect(e.code == code)
    } catch {
        Issue.record("unexpected error \(error)")
    }
}

private let systemControlCenter = "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter"

@Suite struct ServerServiceTests {
    // MARK: parsing

    @Test func testLsofParseCollapsesDualStack() {
        let l = LsofParser.parse(ServerFixtures.dualStack)
        #expect(l == [
            Listener(pid: 501, command: "node", port: 3000),
            Listener(pid: 777, command: "ControlCenter", port: 5000),
            Listener(pid: 777, command: "ControlCenter", port: 7000),
        ])
    }

    @Test func testParseIgnoresMalformedLines() {
        #expect(LsofParser.parse(ServerFixtures.malformed) == [Listener(pid: 12, command: "vite", port: 5173)])
        #expect(LsofParser.parse("") == [])
    }

    @Test func testSystemListenerFilter() {
        let table: [(path: String?, command: String, system: Bool)] = [
            (systemControlCenter, "ControlCenter", true),
            (nil, "ControlCenter", true), // path unresolvable: deny list by command
            (nil, "rapportd", true),
            ("/Applications/Slack.app/Contents/Frameworks/Slack Helper.app/Contents/MacOS/Slack Helper", "Slack Helper", true),
            ("/usr/libexec/rapportd", "x", true),
            ("/usr/sbin/netbiosd", "x", true),
            ("/opt/homebrew/bin/node", "node", false),
            ("/Applications/Slack.app/Contents/MacOS/Slack", "Slack", false),
            (nil, "node", false),
        ]
        for row in table {
            #expect(ServerFilter.isSystemListener(exePath: row.path, command: row.command) == row.system, "\(row.path ?? "nil") \(row.command)")
        }
    }

    @Test func testExpandTilde() {
        #expect(expandTilde("~/Dev/app", home: "/Users/me") == "/Users/me/Dev/app")
        #expect(expandTilde("~", home: "/Users/me") == "/Users/me")
        #expect(expandTilde("/abs/~x", home: "/Users/me") == "/abs/~x")
    }

    // MARK: lsof adapter

    @Test func testLsofAdapterArgsAndStatusHandling() async throws {
        let ok = FakeCommandRunner { _, _ in CommandResult(status: 0, stdout: Data("p5\ncnode\nn*:3000\n".utf8)) }
        #expect(try await LsofPortTable(runner: ok).listeners() == [Listener(pid: 5, command: "node", port: 3000)])
        #expect(ok.calls.first?.exe == "/usr/sbin/lsof")
        #expect(ok.calls.first?.args == ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"])

        // lsof exits 1 when it found nothing; that is an empty table, not a failure.
        let none = FakeCommandRunner { _, _ in CommandResult(status: 1) }
        #expect(try await LsofPortTable(runner: none).listeners() == [])

        // Non-empty stdout is parsed whatever the status (lsof exits 1 if any single file errored).
        let partial = FakeCommandRunner { _, _ in CommandResult(status: 1, stdout: Data("p5\ncnode\nn*:3000\n".utf8), stderr: Data("warn".utf8)) }
        #expect(try await LsofPortTable(runner: partial).listeners().count == 1)

        let broken = FakeCommandRunner { _, _ in CommandResult(status: 2, stderr: Data("usage".utf8)) }
        await #expect(throws: (any Error).self) { try await LsofPortTable(runner: broken).listeners() }
        let timeout = FakeCommandRunner { exe, _ in throw CommandError.timedOut(exe) }
        await #expect(throws: (any Error).self) { try await LsofPortTable(runner: timeout).listeners() }
    }

    // MARK: sampling

    @Test func testDiscoveredRowsOwnedByCurrentUidOnly() async throws {
        let rig = try await makeServerRig()
        rig.add(pid: 100, port: 3000)
        rig.add(pid: 101, port: 3001, uid: 0)
        rig.add(pid: 102, port: 3002, resolvable: false)
        await rig.svc.sample()
        let rows = try await rig.rows()
        #expect(rows.map(\.port) == [3000])
        let r = try #require(rows.first)
        #expect(r.source == .discovered && r.state == .up && r.key == "d:3000" && r.pid == 100)
        #expect(r.canOpen && r.canStop && !r.canRestart && !r.canLogs)
        #expect(r.upSec == 120)
    }

    @Test func testSystemListenersNeverListed() async throws {
        let rig = try await makeServerRig(pinned: [PinnedServer(key: "flask", label: "Flask", port: 5000, startCommand: "flask run")])
        rig.add(pid: 777, port: 5000, command: "ControlCenter", path: systemControlCenter)
        rig.add(pid: 777, port: 7000, command: "ControlCenter", path: systemControlCenter)
        rig.add(pid: 778, port: 55004, command: "rapportd", path: nil)
        rig.add(pid: 9000, port: 47821, command: "Ledge", path: "/Applications/Ledge.app/Contents/MacOS/Ledge") // Ledge itself
        await rig.svc.sample()
        let rows = try await rig.rows()
        #expect(rows.map(\.key) == ["flask"])
        #expect(rows.first?.state == .down) // a pinned port held by a system listener is not "up", and never stoppable
        #expect(rows.first?.canStop == false)
    }

    @Test func testPinnedShownDownWhenNothingListens() async throws {
        let rig = try await makeServerRig(pinned: [
            PinnedServer(key: "a", label: "A", port: 3000, startCommand: "npm start"),
            PinnedServer(key: "b", label: "B", port: 3001, logPath: "/tmp/b.log"),
        ])
        await rig.svc.sample()
        let (status, slice, _) = try await rig.publishedSlice()
        #expect(status == .ok)
        let a = try #require(slice?.rows.first { $0.key == "a" })
        #expect(a.state == .down && a.pid == nil && a.upSec == nil && a.source == .pinned)
        #expect(!a.canOpen && !a.canStop && a.canRestart && !a.canLogs)
        let b = try #require(slice?.rows.first { $0.key == "b" })
        #expect(!b.canRestart && b.canLogs)
    }

    @Test func testPinnedUpMergesDiscoveredOnSamePort() async throws {
        let rig = try await makeServerRig(pinned: [PinnedServer(key: "shop", label: "Shop", port: 3000, startCommand: "npm start", logPath: "/tmp/s.log")])
        rig.add(pid: 4242, port: 3000)
        await rig.svc.sample()
        let rows = try await rig.rows()
        #expect(rows.count == 1)
        let r = rows[0]
        #expect(r.key == "shop" && r.label == "Shop" && r.source == .pinned && r.state == .up)
        #expect(r.pid == 4242 && r.upSec == 120)
        #expect(r.canOpen && r.canStop && r.canRestart && r.canLogs)
    }

    @Test func testPinnedOwnedByOtherUidCannotBeStopped() async throws {
        let rig = try await makeServerRig(pinned: [PinnedServer(key: "x", label: "X", port: 3000)])
        rig.add(pid: 4242, port: 3000, uid: 0)
        await rig.svc.sample()
        let r = try #require(try await rig.row("x"))
        #expect(r.state == .up && r.canOpen && !r.canStop)
    }

    @Test func testKeyUniqueness() async throws {
        let rig = try await makeServerRig(pinned: [
            PinnedServer(key: "dup", label: "First", port: 4000),
            PinnedServer(key: "dup", label: "Second", port: 4001),
        ])
        rig.add(pid: 10, port: 3000)
        rig.add(pid: 20, port: 3000)
        await rig.svc.sample()
        await rig.svc.sample()
        let rows = try await rig.rows()
        #expect(rows.map(\.key) == ["dup", "d:3000", "d:3000-20"])
        #expect(rows[0].label == "First")
        #expect(rig.spy.lines.count == 1)
        #expect(rig.spy.lines.first?.contains("dup") == true)
    }

    @Test func testRowOrder() async throws {
        let rig = try await makeServerRig(pinned: [
            PinnedServer(key: "b", label: "B", port: 4000),
            PinnedServer(key: "a", label: "A", port: 3000),
        ])
        rig.add(pid: 1, port: 9000)
        rig.add(pid: 2, port: 5173)
        rig.add(pid: 3, port: 4000)
        await rig.svc.sample()
        #expect(try await rig.rows().map(\.key) == ["b", "a", "d:5173", "d:9000"])
    }

    @Test func testLsofFailureKeepsLastRowsStatusError() async throws {
        let rig = try await makeServerRig()
        rig.ports.setFailing(true)
        await rig.svc.sample()
        let first = try await rig.publishedSlice()
        #expect(first.status == .error && first.slice == nil)

        rig.ports.setFailing(false)
        rig.add(pid: 100, port: 3000)
        await rig.svc.sample()
        #expect(try await rig.rows().map(\.key) == ["d:3000"])
        rig.ports.setFailing(true)
        await rig.svc.sample()
        let (status, slice, message) = try await rig.publishedSlice()
        #expect(status == .error)
        #expect(slice?.rows.map(\.key) == ["d:3000"])
        #expect(message != nil)
    }

    // MARK: open

    @Test func testOpenBuildsLocalhostURL() async throws {
        let rig = try await makeServerRig(pinned: [PinnedServer(key: "down", label: "D", port: 3999)])
        rig.add(pid: 100, port: 3000)
        await rig.svc.sample()
        _ = try await rig.svc.handle(action: "server.open", params: serverKeyParams("d:3000"))
        #expect(rig.opener.urls.map(\.absoluteString) == ["http://localhost:3000"])
        await expectFailure(.invalidState) { _ = try await rig.svc.handle(action: "server.open", params: serverKeyParams("down")) }
        await expectFailure(.notFound) { _ = try await rig.svc.handle(action: "server.open", params: serverKeyParams("nope")) }
        await expectFailure(.badRequest) { _ = try await rig.svc.handle(action: "server.open", params: Data("{}".utf8)) }
        #expect(rig.opener.urls.count == 1)
        #expect(try await rig.svc.handle(action: "something.else", params: Data("{}".utf8)) == nil)
    }

    // MARK: stop

    @Test func testStopSendsSIGTERMToValidatedPid() async throws {
        let rig = try await makeServerRig()
        rig.add(pid: 4242, port: 3000)
        await rig.svc.sample()
        let reply = try await rig.svc.handle(action: "server.stop", params: serverKeyParams("d:3000"))
        #expect(reply == Data("{}".utf8))
        #expect(rig.control.signals.map(\.pid) == [4242])
        #expect(rig.control.signals.map(\.sig) == [SIGTERM])
    }

    @Test func testStopRevalidatesPidAndStartedAt() async throws {
        // Different pid now listens on the port.
        let rig = try await makeServerRig()
        rig.add(pid: 4242, port: 3000)
        await rig.svc.sample()
        rig.replace([Listener(pid: 5555, command: "node", port: 3000)])
        rig.owners.set(5555, ListenerOwner(uid: 501, exePath: "/opt/homebrew/bin/node", startedAt: serverBaseEpoch - 5))
        await expectFailure(.invalidState) { _ = try await rig.svc.handle(action: "server.stop", params: serverKeyParams("d:3000")) }

        // Same pid, but it was reused by a new process (different start time).
        let rig2 = try await makeServerRig()
        rig2.add(pid: 4242, port: 3000, startedAt: 1000)
        await rig2.svc.sample()
        rig2.owners.set(4242, ListenerOwner(uid: 501, exePath: "/opt/homebrew/bin/node", startedAt: 2000))
        await expectFailure(.invalidState) { _ = try await rig2.svc.handle(action: "server.stop", params: serverKeyParams("d:3000")) }

        // Gone entirely.
        let rig3 = try await makeServerRig()
        rig3.add(pid: 4242, port: 3000)
        await rig3.svc.sample()
        rig3.replace([])
        await expectFailure(.invalidState) { _ = try await rig3.svc.handle(action: "server.stop", params: serverKeyParams("d:3000")) }

        #expect(rig.control.signals.isEmpty && rig2.control.signals.isEmpty && rig3.control.signals.isEmpty)
    }

    @Test func testStopRefusesOwnPidAndOtherUid() async throws {
        let rig = try await makeServerRig(pinned: [
            PinnedServer(key: "me", label: "Ledge", port: 47821),
            PinnedServer(key: "root", label: "Root", port: 3000),
        ])
        rig.add(pid: 9000, port: 47821, command: "Ledge", path: "/Applications/Ledge.app/Contents/MacOS/Ledge")
        rig.add(pid: 300, port: 3000, uid: 0)
        await rig.svc.sample()
        await expectFailure(.denied) { _ = try await rig.svc.handle(action: "server.stop", params: serverKeyParams("me")) }
        await expectFailure(.denied) { _ = try await rig.svc.handle(action: "server.stop", params: serverKeyParams("root")) }
        #expect(rig.control.signals.isEmpty)
    }

    @Test func testStopMapsSignalErrors() async throws {
        let rig = try await makeServerRig()
        rig.add(pid: 4242, port: 3000)
        await rig.svc.sample()
        rig.control.failSignals(with: POSIXError(.ESRCH))
        await expectFailure(.notFound) { _ = try await rig.svc.handle(action: "server.stop", params: serverKeyParams("d:3000")) }
        rig.control.failSignals(with: POSIXError(.EPERM))
        await expectFailure(.denied) { _ = try await rig.svc.handle(action: "server.stop", params: serverKeyParams("d:3000")) }
    }

    // MARK: restart

    private func restartRig(freeAfterCalls: Int) async throws -> (ServerRig, String) {
        let dir = try serverTempDir()
        let rig = try await makeServerRig(pinned: [
            PinnedServer(key: "app", label: "App", port: 3000, cwd: dir, startCommand: "npm start", logPath: dir + "/app.log"),
        ])
        rig.add(pid: 4242, port: 3000)
        await rig.svc.sample()
        let ports = rig.ports, box = rig.listenerBox
        rig.control.onSignal = { ports.scheduleFree(afterCalls: freeAfterCalls) }
        rig.spawner.onSpawn = { _ in
            box.set([Listener(pid: 31337, command: "node", port: 3000)])
            ports.set(box.value)
        }
        rig.owners.set(31337, ListenerOwner(uid: 501, exePath: "/opt/homebrew/bin/node", startedAt: serverBaseEpoch))
        return (rig, dir)
    }

    @Test func testRestartSequencing() async throws {
        let (rig, dir) = try await restartRig(freeAfterCalls: 0)
        let svc = rig.svc
        let out = await serverDrive(rig.clock) { try await svc.handle(action: "server.restart", params: serverKeyParams("app")) }
        _ = try out.result.get()
        #expect(rig.events.events == [
            "terminate 4242", "listeners-empty", "spawn /bin/zsh -lc npm start cwd=\(dir) log=\(dir)/app.log",
        ])
        // The immediate re-sample sees the new server.
        #expect(try await rig.row("app")?.pid == 31337)
    }

    @Test func testRestartSpawnsOnlyAfterPortObservedFree() async throws {
        let (rig, _) = try await restartRig(freeAfterCalls: 3)
        let svc = rig.svc
        let out = await serverDrive(rig.clock) { try await svc.handle(action: "server.restart", params: serverKeyParams("app")) }
        _ = try out.result.get()
        #expect(out.advances == 3) // three 250 ms polls still saw the port busy
        #expect(rig.events.events.count == 3)
        #expect(rig.events.events.first == "terminate 4242" && rig.events.events[1] == "listeners-empty")
        #expect(rig.spawner.calls.count == 1)
    }

    @Test func testRestartPortNeverFreesNoSpawn() async throws {
        let (rig, _) = try await restartRig(freeAfterCalls: .max)
        let svc = rig.svc
        let out = await serverDrive(rig.clock) { try await svc.handle(action: "server.restart", params: serverKeyParams("app")) }
        switch out.result {
        case .success: Issue.record("expected internal")
        case .failure(let e): #expect((e as? LedgeError)?.code == .internal)
        }
        #expect(out.advances >= 19 && out.advances <= 21) // 5 s of 250 ms polls on the manual clock
        #expect(rig.spawner.calls.isEmpty)
    }

    @Test func testRestartWhenDownJustSpawns() async throws {
        let dir = try serverTempDir()
        let rig = try await makeServerRig(pinned: [PinnedServer(key: "app", label: "App", port: 3000, cwd: dir, startCommand: "npm start")])
        await rig.svc.sample()
        _ = try await rig.svc.handle(action: "server.restart", params: serverKeyParams("app"))
        #expect(rig.events.events == ["spawn /bin/zsh -lc npm start cwd=\(dir) log=-"])
        #expect(rig.control.signals.isEmpty)
    }

    @Test func testRestartRefusedUnlessPinnedWithStartCommand() async throws {
        let rig = try await makeServerRig(pinned: [PinnedServer(key: "nocmd", label: "N", port: 3001)])
        rig.add(pid: 100, port: 3000)
        rig.add(pid: 101, port: 3001)
        await rig.svc.sample()
        await expectFailure(.unsupported) { _ = try await rig.svc.handle(action: "server.restart", params: serverKeyParams("d:3000")) }
        await expectFailure(.unsupported) { _ = try await rig.svc.handle(action: "server.restart", params: serverKeyParams("nocmd")) }
        await expectFailure(.notFound) { _ = try await rig.svc.handle(action: "server.restart", params: serverKeyParams("zzz")) }
        #expect(rig.control.signals.isEmpty && rig.spawner.calls.isEmpty)
    }

    @Test func testRestartCommandOnlyFromSettings() async throws {
        let rig = try await makeServerRig(pinned: [PinnedServer(key: "app", label: "App", port: 3000, startCommand: "npm start")])
        await rig.svc.sample()
        let evil = Data(#"{"key":"app","startCommand":"rm -rf /","cwd":"/","logPath":"/etc/passwd"}"#.utf8)
        _ = try await rig.svc.handle(action: "server.restart", params: evil)
        #expect(rig.spawner.calls == [SpawnCall(argv: ["/bin/zsh", "-lc", "npm start"], cwd: nil, logPath: nil)])
    }

    @Test func testRestartBadCwdIsBadRequestBeforeTerminate() async throws {
        let missing = try serverTempDir() + "/does-not-exist"
        let rig = try await makeServerRig(pinned: [PinnedServer(key: "app", label: "App", port: 3000, cwd: missing, startCommand: "npm start")])
        rig.add(pid: 4242, port: 3000)
        await rig.svc.sample()
        await expectFailure(.badRequest) { _ = try await rig.svc.handle(action: "server.restart", params: serverKeyParams("app")) }
        #expect(rig.control.signals.isEmpty && rig.spawner.calls.isEmpty)
    }

    // MARK: logs

    @Test func testLogsTailTruncation() async throws {
        let rig = try await makeServerRig(pinned: [PinnedServer(key: "app", label: "App", port: 3000, logPath: "/logs/app.log")])
        await rig.svc.sample()
        let big = (1...1000).map { i -> String in
            let head = "L\(String(format: "%04d", i)) "
            return head + String(repeating: "x", count: 99 - head.count)
        }
        rig.tail.set("/logs/app.log", Data((big.joined(separator: "\n") + "\n").utf8))
        let reply = try #require(try await rig.svc.handle(action: "server.logs", params: serverKeyParams("app")))
        let lines = try JSONDecoder().decode(ServerLogsResult.self, from: reply).lines
        #expect(lines.count <= 200 && lines.count > 100)
        #expect(lines.last?.hasPrefix("L1000 ") == true)
        #expect(lines.allSatisfy { $0.count == 99 }) // the partial first line of the 64 KB window was dropped

        // One 100 KB line: its tail, not [].
        rig.tail.set("/logs/app.log", Data(String(repeating: "y", count: 100_000).utf8))
        let one = try #require(try await rig.svc.handle(action: "server.logs", params: serverKeyParams("app")))
        let oneLines = try JSONDecoder().decode(ServerLogsResult.self, from: one).lines
        #expect(oneLines.count == 1 && oneLines[0].count == 64 * 1024)
    }

    @Test func testLogsRefusedWithoutLogPath() async throws {
        let rig = try await makeServerRig(pinned: [PinnedServer(key: "app", label: "App", port: 3000)])
        rig.add(pid: 100, port: 3001)
        await rig.svc.sample()
        await expectFailure(.unsupported) { _ = try await rig.svc.handle(action: "server.logs", params: serverKeyParams("app")) }
        await expectFailure(.unsupported) { _ = try await rig.svc.handle(action: "server.logs", params: serverKeyParams("d:3001")) }
        #expect(rig.tail.requests.isEmpty)
    }

    @Test func testLogsUnreadableFileIsUnavailable() async throws {
        let rig = try await makeServerRig(pinned: [PinnedServer(key: "app", label: "App", port: 3000, logPath: "/logs/missing.log")])
        await rig.svc.sample()
        await expectFailure(.unavailable) { _ = try await rig.svc.handle(action: "server.logs", params: serverKeyParams("app")) }
    }

    // MARK: live (gated; reads lsof output and binds one ephemeral listener, never signals or spawns anything)

    @Test(.enabled(if: live)) func testLiveLsofParsesRealOutput() async throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #expect(fd >= 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr = in_addr(s_addr: UInt32(INADDR_LOOPBACK).bigEndian)
        addr.sin_port = 0
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        #expect(bound == 0)
        #expect(listen(fd, 4) == 0)
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        let port = Int(UInt16(bigEndian: addr.sin_port))

        let all = try await LsofPortTable().listeners()
        let mine = all.first { $0.port == port }
        #expect(mine?.pid == getpid())

        let resolver = LibprocOwnerResolver()
        let owner = try #require(resolver.owner(pid: getpid()))
        #expect(owner.uid == getuid())

        // Acceptance: the system listeners (ControlCenter :5000/:7000 here) never survive the filter.
        let rows = all.filter { l in
            let o = resolver.owner(pid: l.pid)
            return !ServerFilter.isSystemListener(exePath: o?.exePath, command: l.command)
        }
        for l in rows where l.port == 5000 || l.port == 7000 {
            let path = resolver.owner(pid: l.pid)?.exePath ?? ""
            #expect(!path.hasPrefix("/System/"), "system listener leaked: \(l)")
        }
        let leaked = all.filter { ($0.port == 5000 || $0.port == 7000) && $0.command == "ControlCenter" }
            .filter { l in !ServerFilter.isSystemListener(exePath: resolver.owner(pid: l.pid)?.exePath, command: l.command) }
        #expect(leaked.isEmpty)
    }
}
