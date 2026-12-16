import Foundation
import LedgeCore
import LedgeProto

/// `resets_at` is integer epoch seconds (S3). Doubles are accepted; any other shape (an ISO string, say) yields nil,
/// and the window is then treated as absent. This is the one place to change if Claude Code changes the shape.
public enum ResetsAtDecoder {
    public static func decode(_ v: JSONValue) -> Int? {
        switch v {
        case .int(let i): return i
        case .double(let d): return d.isFinite && abs(d) < 1e15 ? Int(d.rounded(.down)) : nil
        default: return nil
        }
    }
}

/// Typed, tolerant view of one statusline payload. Every field is optional; unknown keys are ignored.
public struct StatuslineSnapshot: Sendable, Equatable {
    public var sessionId: String?
    public var cwd: String?
    public var model: String?
    public var permissionMode: String?
    public var contextPct: Double?
    public var tokensIn: Int?, tokensOut: Int?
    public var costUsd: Double?
    public var linesAdded: Int?, linesRemoved: Int?
    public var fiveHour: UsageWindow?, sevenDay: UsageWindow?
    /// Parsed for completeness; deliberately not shown in the `usage` slice.
    public var spendLimit: UsageWindow?
}

public enum StatuslineParser {
    public static func parse(_ i: StatuslineIngest) -> StatuslineSnapshot {
        let p = i.payload
        let cost = p["cost"], ctx = p["context_window"], limits = p["rate_limits"]
        return StatuslineSnapshot(
            sessionId: p["session_id"]?.stringValue,
            cwd: p["cwd"]?.stringValue ?? p["workspace"]?["current_dir"]?.stringValue,
            model: p["model"]?["display_name"]?.stringValue ?? p["model"]?["id"]?.stringValue,
            permissionMode: p["permission_mode"]?.stringValue,
            contextPct: ctx?["used_percentage"]?.doubleValue,
            tokensIn: ctx?["total_input_tokens"]?.intValue,
            tokensOut: ctx?["total_output_tokens"]?.intValue,
            costUsd: cost?["total_cost_usd"]?.doubleValue,
            linesAdded: cost?["total_lines_added"]?.intValue,
            linesRemoved: cost?["total_lines_removed"]?.intValue,
            fiveHour: window(limits?["five_hour"]),
            sevenDay: window(limits?["seven_day"]),
            spendLimit: window(limits?["spend_limit"]))
    }

    /// Finite 0…100.0001 is clamped to 0…100; anything else (or a missing/unsupported `resets_at`) ignores the window.
    static func window(_ v: JSONValue?) -> UsageWindow? {
        guard let v, let pct = v["used_percentage"]?.doubleValue, pct.isFinite, pct >= 0, pct <= 100.0001,
              let resetsAt = v["resets_at"].flatMap(ResetsAtDecoder.decode) else { return nil }
        return UsageWindow(usedPct: min(pct, 100), resetsAt: resetsAt)
    }
}

/// Last-known plan usage per window, persisted to `usage.json` (numbers only). Freshest `asOf` wins per window;
/// a window the statusline stops reporting keeps its last value until its `resetsAt` passes, then it is dropped (never 0 %).
actor UsageStore {
    struct Stored: Codable, Equatable { var usedPct: Double; var resetsAt: Int; var asOf: Int }
    private struct File: Codable { var v = 1; var fiveHour: Stored?; var sevenDay: Stored? }

    static let fileName = "usage.json"
    static let persistInterval = 5.0

    private let config: ConfigStore
    private let clock: LedgeClock
    private var five: Stored?, seven: Stored?
    private var agents: [AgentUsage]?
    private var publisher: (@Sendable (UsageSlice) async -> Void)?
    private var lastPublished: UsageSlice?
    private var lastPersist: Date?
    private var dirty = false
    private var trailing: Task<Void, Never>?

    init(config: ConfigStore, clock: LedgeClock) { self.config = config; self.clock = clock }

    private var nowSec: Int { Int(clock.now().timeIntervalSince1970) }

    func setPublisher(_ p: @escaping @Sendable (UsageSlice) async -> Void) async {
        publisher = p
        await publish()
    }

    func load() {
        let f: File = config.read(Self.fileName, default: File())
        five = Self.sane(f.fiveHour); seven = Self.sane(f.sevenDay)
        _ = dropExpired()
    }

    func ingest(fiveHour: UsageWindow?, sevenDay: UsageWindow?, asOf: Int) async {
        let now = nowSec
        var valuesChanged = false, anyChanged = false
        func merge(_ cur: inout Stored?, _ w: UsageWindow?) {
            guard let w, w.resetsAt > now else { return }
            if let c = cur, asOf < c.asOf { return }
            let new = Stored(usedPct: w.usedPct, resetsAt: w.resetsAt, asOf: asOf)
            guard new != cur else { return }
            if cur?.usedPct != new.usedPct || cur?.resetsAt != new.resetsAt { valuesChanged = true }
            cur = new; anyChanged = true
        }
        merge(&five, fiveHour); merge(&seven, sevenDay)
        if valuesChanged { persist() }
        if anyChanged { await publish() }
    }

    func ingest(agents newAgents: [AgentUsage]) async {
        let normalized: [AgentUsage]? = newAgents.isEmpty ? nil : newAgents
        guard normalized != agents else { return }
        agents = normalized
        await publish()
    }

    /// 30 s tick: drops windows whose `resetsAt` has passed.
    func tick() async {
        if dropExpired() { persist() }
        await publish()
    }

    /// Writes any pending change now (called on stop).
    func flush() {
        trailing?.cancel(); trailing = nil
        if dirty { writeNow() }
    }

    func currentSlice() -> UsageSlice {
        let now = nowSec
        let f = five.flatMap { $0.resetsAt > now ? $0 : nil }, s = seven.flatMap { $0.resetsAt > now ? $0 : nil }
        guard f != nil || s != nil else { return UsageSlice(source: .none, agents: agents) }
        return UsageSlice(fiveHour: f.map { UsageWindow(usedPct: $0.usedPct, resetsAt: $0.resetsAt) },
                          sevenDay: s.map { UsageWindow(usedPct: $0.usedPct, resetsAt: $0.resetsAt) },
                          asOf: max(f?.asOf ?? 0, s?.asOf ?? 0), source: .statusline, agents: agents)
    }

    // MARK: private

    private static func sane(_ s: Stored?) -> Stored? {
        guard let s, s.usedPct.isFinite, s.usedPct >= 0, s.usedPct <= 100.0001 else { return nil }
        return Stored(usedPct: min(s.usedPct, 100), resetsAt: s.resetsAt, asOf: s.asOf)
    }

    private func dropExpired() -> Bool {
        let now = nowSec
        var changed = false
        if let f = five, f.resetsAt <= now { five = nil; changed = true }
        if let s = seven, s.resetsAt <= now { seven = nil; changed = true }
        return changed
    }

    private func publish() async {
        let slice = currentSlice()
        guard slice != lastPublished else { return }
        lastPublished = slice
        await publisher?(slice)
    }

    private func persist() {
        dirty = true
        if let last = lastPersist {
            let elapsed = clock.now().timeIntervalSince(last)
            if elapsed < Self.persistInterval {
                scheduleTrailing(after: Self.persistInterval - elapsed)
                return
            }
        }
        writeNow()
    }

    private func scheduleTrailing(after seconds: Double) {
        guard trailing == nil else { return }
        let clock = clock
        trailing = Task { [weak self] in
            do { try await clock.sleep(for: .seconds(seconds)) } catch { return }
            await self?.trailingFired()
        }
    }

    private func trailingFired() {
        trailing = nil
        if dirty { writeNow() }
    }

    private func writeNow() {
        dirty = false
        lastPersist = clock.now()
        try? config.write(File(fiveHour: five, sevenDay: seven), to: Self.fileName)
    }
}
