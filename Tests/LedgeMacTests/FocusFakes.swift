import Foundation
import LedgeCore
import LedgeProto
@testable import LedgeMac

/// Fake settings reader for FocusService tests.
final class FocusSettingsFake: FocusSettingsReading, @unchecked Sendable {
    private let lock = NSLock()
    private var _on: String?
    private var _off: String?

    init(on: String? = "Ledge On", off: String? = "Ledge Off") {
        self._on = on
        self._off = off
    }

    var onShortcut: String? {
        get { lock.withLock { _on } }
        set { lock.withLock { _on = newValue } }
    }

    var offShortcut: String? {
        get { lock.withLock { _off } }
        set { lock.withLock { _off = newValue } }
    }

    func shortcuts() async -> (on: String?, off: String?) {
        lock.withLock { (_on, _off) }
    }
}

/// Fake Focus state reader for FocusService tests. Never reads Assertions.json.
final class FocusStateFake: FocusStateReading, @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Bool?

    init(_ value: Bool? = nil) {
        self._value = value
    }

    var value: Bool? {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }

    func current() async -> Bool? {
        lock.withLock { _value }
    }
}

/// Scriptable CommandRunning double for `/usr/bin/shortcuts`. Never invokes real shortcuts.
final class FocusRunnerFake: CommandRunning, @unchecked Sendable {
    struct Call: Sendable, Equatable {
        let exe: String
        let args: [String]
        let timeout: TimeInterval
    }

    typealias Handler = @Sendable (_ exe: String, _ args: [String], _ timeout: TimeInterval) throws -> CommandResult

    private let lock = NSLock()
    private var _calls: [Call] = []
    private var _listHandler: Handler
    private var _runHandler: Handler

    init(
        listedShortcuts: [String] = ["Ledge On", "Ledge Off"],
        runResult: CommandResult = CommandResult(status: 0)
    ) {
        let stdout = Data(listedShortcuts.joined(separator: "\n").utf8)
        self._listHandler = { _, _, _ in CommandResult(status: 0, stdout: stdout) }
        self._runHandler = { _, _, _ in runResult }
    }

    var calls: [Call] { lock.withLock { _calls } }
    var listCalls: [Call] { lock.withLock { _calls.filter { $0.args.first == "list" } } }
    var runCalls: [Call] { lock.withLock { _calls.filter { $0.args.first == "run" } } }

    func setListOutput(_ shortcuts: [String]) {
        let stdout = Data(shortcuts.joined(separator: "\n").utf8)
        lock.withLock { _listHandler = { _, _, _ in CommandResult(status: 0, stdout: stdout) } }
    }

    func setListRawStdout(_ text: String) {
        let stdout = Data(text.utf8)
        lock.withLock { _listHandler = { _, _, _ in CommandResult(status: 0, stdout: stdout) } }
    }

    func setListHandler(_ handler: @escaping Handler) {
        lock.withLock { _listHandler = handler }
    }

    func setRunHandler(_ handler: @escaping Handler) {
        lock.withLock { _runHandler = handler }
    }

    func run(_ exe: String, _ args: [String], timeout: TimeInterval) async throws -> CommandResult {
        let handler: Handler = lock.withLock {
            _calls.append(Call(exe: exe, args: args, timeout: timeout))
            return args.first == "list" ? _listHandler : _runHandler
        }
        return try handler(exe, args, timeout)
    }
}

struct FocusHarness {
    let service: FocusService
    let runner: FocusRunnerFake
    let settings: FocusSettingsFake
    let state: FocusStateFake
    let clock: ManualClock
    let hub: Hub

    init(
        listedShortcuts: [String] = ["Ledge On", "Ledge Off"],
        onShortcut: String? = "Ledge On",
        offShortcut: String? = "Ledge Off",
        stateValue: Bool? = nil
    ) throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ledge-focus-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        hub = Hub(paths: Paths(appSupport: dir, dotLedge: dir.appendingPathComponent("dot")))
        clock = ManualClock()
        runner = FocusRunnerFake(listedShortcuts: listedShortcuts)
        settings = FocusSettingsFake(on: onShortcut, off: offShortcut)
        state = FocusStateFake(stateValue)
        service = FocusService(runner: runner, settings: settings, state: state, clock: clock)
    }

    func start() async {
        await hub.setServices([service])
        await service.start(hub: hub)
    }

    func slice(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status != .loading }) async -> AnySliceEnvelope? {
        await macWaitSlice(hub, "focus", predicate)
    }

    func focus(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status == .ok }) async -> FocusSlice? {
        await slice(predicate)?.decoded(FocusSlice.self)
    }

    func waitForSleepers(_ n: Int = 1) async {
        let deadline = Date().addingTimeInterval(3)
        while clock.sleeperCount < n && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    func call(_ action: String, _ json: String = "{}") async throws -> Data? {
        try await service.handle(action: action, params: Data(json.utf8))
    }
}
