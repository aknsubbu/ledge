import Foundation
import LedgeCore
import LedgeProto
import LedgeServer

/// Applies a snapshot of a preset. SettingsService owns persistence and publication of the active mode.
public actor ModesService: LedgeService {
    public nonisolated let name = "modes"
    private let actionTimeout: Duration
    private var hub: Hub?
    private var applying = false

    public init(actionTimeout: Duration = .seconds(10)) {
        self.actionTimeout = actionTimeout
    }

    public func start(hub: Hub) async { self.hub = hub }
    public func stop() async { hub = nil }

    public func handle(action: String, params: Data) async throws -> Data? {
        guard action == "mode.apply" else { return nil }
        guard let hub else { throw LedgeError(code: .unavailable, message: "modes are unavailable") }
        guard let request = try? JSONDecoder().decode(ModeApplyParams.self, from: params) else {
            throw LedgeError(code: .badRequest, message: "expected a mode id")
        }
        guard !applying else { throw LedgeError(code: .invalidState, message: "a mode is already being applied") }
        applying = true
        defer { applying = false }

        guard let raw = await hub.snapshot()["modes"]?.data else {
            throw LedgeError(code: .unavailable, message: "modes are unavailable")
        }
        let modes = try JSONDecoder().decode(ModesSlice.self, from: JSONEncoder().encode(raw))
        guard let preset = modes.presets.first(where: { $0.id == request.id }) else {
            throw LedgeError(code: .notFound, message: "mode preset not found")
        }

        var results: [ModeApplyItem] = []
        for entry in preset.actions {
            try Task.checkCancellation()
            results.append(try await apply(entry, hub: hub))
        }

        try Task.checkCancellation()
        guard self.hub === hub else { throw LedgeError(code: .unavailable, message: "modes are unavailable") }
        let activeID = results.allSatisfy(\.ok) ? preset.id : nil
        let active = try JSONEncoder().encode(ModesSetActiveParams(id: activeID))
        _ = try await hub.perform(action: "modes.setActive", params: active)
        return try JSONEncoder().encode(ModeApplyResult(results: results))
    }

    private func apply(_ entry: ModeAction, hub: Hub) async throws -> ModeApplyItem {
        guard entry.action != "mode.apply", entry.action != "modes.setActive" else {
            return Self.failure(entry.action, code: .badRequest, message: "a preset cannot invoke a mode action")
        }
        guard RequestActionAuthorization.allows(entry.action) else {
            return Self.failure(entry.action, code: .denied, message: "not allowed")
        }

        let params = try JSONEncoder().encode(entry.params)
        let (stream, result) = AsyncStream<ModeApplyItem>.makeStream(bufferingPolicy: .bufferingOldest(1))
        // A task group waits for a cancelled child to finish. This race reports timeout promptly
        // even if a driver cannot interrupt an in-flight system operation.
        let operation = Task {
            let item: ModeApplyItem
            do {
                try Task.checkCancellation()
                _ = try await hub.perform(action: entry.action, params: params)
                item = ModeApplyItem(action: entry.action, ok: true)
            } catch let error as LedgeError {
                item = Self.failure(entry.action, code: error.code, message: error.message)
            } catch {
                item = Self.failure(entry.action, code: .internal, message: "internal error")
            }
            result.yield(item)
            result.finish()
        }
        let timeout = Task {
            do { try await Task.sleep(for: actionTimeout) } catch { return }
            result.yield(Self.failure(entry.action, code: .unavailable, message: "timed out"))
            result.finish()
        }
        defer {
            operation.cancel()
            timeout.cancel()
        }

        var iterator = stream.makeAsyncIterator()
        guard let item = await iterator.next() else { throw CancellationError() }
        return item
    }

    private static func failure(_ action: String, code: ActionErrorCode, message: String) -> ModeApplyItem {
        ModeApplyItem(action: action, ok: false, error: ActionErrorBody(code: code, message: message))
    }
}
