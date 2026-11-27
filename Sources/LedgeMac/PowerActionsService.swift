import ApplicationServices
import Foundation
import LedgeCore
import LedgeProto

/// `power.keepAwake`, `power.lock`, `power.sleep` and `display.sleep` (pmset). Publishes no slice of its own:
/// keep-awake state is shared through `KeepAwakeState`, and `DisplayService` publishes it in the `display` slice.
public final class PowerActionsService: LedgeService {
    public static let defaultLockOrder: [LockMethod] = [.sacLockScreen, .systemEvents]
    public let name = "power-actions"
    private let engine: PowerEngine

    public convenience init() {
        let lockers: [ScreenLocking] = Self.defaultLockOrder.compactMap { method in
            switch method {
            case .sacLockScreen: let l = SacLocker(); return l.isAvailable ? l : nil
            case .systemEvents: return SystemEventsLocker(script: AppleScriptRunner())
            }
        }
        // AXIsProcessTrusted() with no prompt option: only a status query, never a dialog.
        self.init(assertions: IOKitAssertions(), lockers: lockers, accessibilityTrusted: { AXIsProcessTrusted() },
                  runner: ProcessCommandRunner(), keepAwake: .shared)
    }

    public init(assertions: AssertionProviding, lockers: [ScreenLocking], accessibilityTrusted: @escaping @Sendable () -> Bool,
                runner: CommandRunning, keepAwake: KeepAwakeState) {
        engine = PowerEngine(assertions: assertions, lockers: lockers, accessibilityTrusted: accessibilityTrusted,
                             runner: runner, keepAwake: keepAwake)
    }

    public func start(hub: Hub) async {}    // no slice to publish
    public func stop() async { await engine.stop() }
    public func handle(action: String, params: Data) async throws -> Data? { try await engine.handle(action: action, params: params) }
}

private actor PowerEngine {
    private static let pmset = "/usr/bin/pmset"
    private static let assertionReason = "Ledge keep awake"

    private let assertions: AssertionProviding
    private let lockers: [ScreenLocking]
    private let accessibilityTrusted: @Sendable () -> Bool
    private let runner: CommandRunning
    private let keepAwake: KeepAwakeState
    private var handle: AssertionHandle?

    init(assertions: AssertionProviding, lockers: [ScreenLocking], accessibilityTrusted: @escaping @Sendable () -> Bool,
         runner: CommandRunning, keepAwake: KeepAwakeState) {
        self.assertions = assertions; self.lockers = lockers; self.accessibilityTrusted = accessibilityTrusted
        self.runner = runner; self.keepAwake = keepAwake
    }

    func stop() async {
        if let h = handle { assertions.release(h); handle = nil }
        await keepAwake.set(false)
    }

    func handle(action: String, params: Data) async throws -> Data? {
        switch action {
        case "power.keepAwake":
            let p: PowerKeepAwakeParams
            do { p = try JSONDecoder().decode(PowerKeepAwakeParams.self, from: params) } catch {
                throw LedgeError(code: .badRequest, message: "invalid parameters")
            }
            try await setKeepAwake(p.on)
            return Data("{}".utf8)
        case "power.lock":
            try await lock()
            return Data("{}".utf8)
        case "power.sleep":
            try await pmset("sleepnow")
            return Data("{}".utf8)
        case "display.sleep":
            try await pmset("displaysleepnow")
            return Data("{}".utf8)
        default:
            return nil
        }
    }

    private func setKeepAwake(_ on: Bool) async throws {
        if on {
            if handle == nil {
                do { handle = try assertions.create(reason: Self.assertionReason) } catch {
                    throw LedgeError(code: .internal, message: "Could not keep the Mac awake")
                }
            }
        } else if let h = handle {
            assertions.release(h)
            handle = nil
        }
        await keepAwake.set(handle != nil)
    }

    private func pmset(_ arg: String) async throws {
        let result: CommandResult
        do { result = try await runner.run(Self.pmset, [arg], timeout: 5) } catch {
            throw LedgeError(code: .internal, message: "pmset \(arg) did not complete")
        }
        guard result.status == 0 else {
            let line = String(decoding: result.stderr, as: UTF8.self).split(whereSeparator: \.isNewline).first.map(String.init)
            throw LedgeError(code: .internal, message: line ?? "pmset \(arg) failed with status \(result.status)")
        }
    }

    /// Tries the available lockers in order. The System Events keystroke is never sent without Accessibility.
    private func lock() async throws {
        var skippedForAccessibility = false
        var failed = false
        for locker in lockers where locker.isAvailable {
            if locker.method == .systemEvents && !accessibilityTrusted() { skippedForAccessibility = true; continue }
            do { try await locker.lock(); return } catch { failed = true }
        }
        if skippedForAccessibility { throw LedgeError(code: .unsupported, message: "Enable Accessibility to lock") }
        if failed { throw LedgeError(code: .internal, message: "Could not lock the screen") }
        throw LedgeError(code: .unsupported, message: "Locking the screen is not available on this Mac")
    }
}
