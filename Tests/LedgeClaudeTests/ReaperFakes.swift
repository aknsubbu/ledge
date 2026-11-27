import Foundation
import LedgeProto
@testable import LedgeClaude

/// Pid -> start time table; a missing key means "no such process".
final class FakeInspector: ProcessInspecting, @unchecked Sendable {
    private let lock = NSLock()
    private var table: [Int32: Int] = [:]
    private var _calls = 0
    var calls: Int { lock.withLock { _calls } }
    func set(_ pid: Int32, _ start: Int?) { lock.withLock { table[pid] = start } }
    func startTime(of pid: Int32) -> Int? {
        lock.withLock {
            _calls += 1
            return table[pid]
        }
    }
}

/// Records every reap/demote; like the real registry, a reap removes the record.
final class FakeManager: SessionManaging, @unchecked Sendable {
    private let lock = NSLock()
    private var recs: [SessionRecord] = []
    private var _reaped: [(id: String, reason: String)] = []
    private var _demoted: [String] = []
    var reaped: [(id: String, reason: String)] { lock.withLock { _reaped } }
    var demoted: [String] { lock.withLock { _demoted } }
    func set(_ records: [SessionRecord]) { lock.withLock { recs = records } }
    func records() async -> [SessionRecord] { lock.withLock { recs } }
    func reap(sessionId: String, reason: String) async {
        lock.withLock { _reaped.append((sessionId, reason)); recs.removeAll { $0.id == sessionId } }
    }
    func demote(sessionId: String) async { lock.withLock { _demoted.append(sessionId) } }
}
