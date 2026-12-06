import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeClaude

@Suite struct ApprovalBrokerTests {
    func broker(_ clock: ManualClock, timeout: Int = 50, onTimeout: String = "fallthrough") -> ApprovalBroker {
        ApprovalBroker(clock: clock, policy: { ApprovalPolicy(timeoutSec: timeout, onTimeout: onTimeout) })
    }
    func create(_ b: ApprovalBroker, session: String = "s1", ts: Int = 1) async -> (Approval, AsyncStream<ApprovalDecision>) {
        await b.create(sessionId: session, tool: "Bash", summary: "$ ls", detail: "ls", cwd: "/p", ts: ts)
    }
    func next(_ s: AsyncStream<ApprovalDecision>) async -> ApprovalDecision? { var it = s.makeAsyncIterator(); return await it.next() }
    func state(_ b: ApprovalBroker, _ id: String) async -> ApprovalState? { await b.approvals().first { $0.id == id }?.state }

    @Test func testDecideOnlyWhenPending() async throws {
        let b = broker(ManualClock())
        let (a, s) = await create(b)
        try await b.decide(id: a.id, .allow)
        #expect(await next(s) == .allow)
        await #expect(throws: LedgeError.self) { try await b.decide(id: a.id, .deny(message: nil)) }
        await #expect(throws: LedgeError.self) { try await b.decide(id: "nope", .allow) }
        #expect(await state(b, a.id) == .allowed)
    }

    @Test func testStaleClickCannotApproveNewerRequest() async throws {   // RF2
        let b = broker(ManualClock())
        let (a, sa) = await create(b, ts: 1)
        #expect(await b.sweep(sessionId: "s1", eventTs: 2, matchKey: nil) == 1)   // A resolved by Stop
        #expect(await next(sa) == ApprovalDecision.none)
        let (nb, sb) = await create(b, ts: 3)
        await #expect(throws: LedgeError.self) { try await b.decide(id: a.id, .allow) }
        #expect(await state(b, nb.id) == .pending)
        try await b.decide(id: nb.id, .deny(message: "no"))
        #expect(await next(sb) == .deny(message: "no"))   // first yield is B's deny, never an allow
    }

    @Test func testDeadlineIsCreatedAtPlusTimeout() async throws {
        let clock = ManualClock()
        let b = broker(clock)
        let (a, s) = await create(b)
        #expect(a.deadlineAt == a.createdAt + 50)
        _ = await waitUntil { clock.sleeperCount == 1 }
        clock.advance(by: .seconds(49))
        #expect(await state(b, a.id) == .pending)
        clock.advance(by: .seconds(1))
        #expect(await next(s) == ApprovalDecision.none)
        #expect(await state(b, a.id) == .expired)
    }

    @Test(arguments: ["fallthrough", "deny", "maybe", "allow", ""]) func testTimeoutNeverAllows(onTimeout: String) async {
        let clock = ManualClock()
        let b = broker(clock, timeout: 10, onTimeout: onTimeout)
        let (a, s) = await create(b)
        _ = await waitUntil { clock.sleeperCount == 1 }
        clock.advance(by: .seconds(10))
        let d = await next(s)
        #expect(d != .allow)
        #expect(d == (onTimeout == "deny" ? .deny(message: "Ledge approval timed out") : ApprovalDecision.none))
        #expect(await state(b, a.id) == .expired)
    }

    @Test func testMalformedDecisionNeverAllows() async throws {
        let clock = ManualClock()
        let b = broker(clock, timeout: 10)
        let (a, s) = await create(b)
        await #expect(throws: LedgeError.self) { try await b.decide(id: a.id, .none) }   // "none" is not a decision
        #expect(await state(b, a.id) == .pending)
        _ = await waitUntil { clock.sleeperCount == 1 }
        clock.advance(by: .seconds(10))
        #expect(await next(s) == ApprovalDecision.none)
    }

    @Test func testShutdownReleasesWithNoDecision() async {
        let b = broker(ManualClock())
        let (a, s) = await create(b)
        await b.shutdown()
        #expect(await next(s) == ApprovalDecision.none)
        #expect(await state(b, a.id) == .expired)
        let (_, late) = await create(b)   // after shutdown: released at once, never held
        #expect(await next(late) == nil)
    }

    @Test func testHeldRequestCancellationBecomesResolvedElsewhere() async {
        let b = broker(ManualClock())
        let (a, s) = await create(b)
        _ = await b.resolveHeld(id: a.id, as: .resolvedElsewhere)
        #expect(await next(s) == ApprovalDecision.none)
        #expect(await state(b, a.id) == .resolvedElsewhere)
    }

    @Test func testResolvedLingersFiveSecondsThenDrops() async throws {
        let clock = ManualClock()
        let b = broker(clock)
        let (a, _) = await create(b)
        _ = await waitUntil { clock.sleeperCount == 1 }
        try await b.decide(id: a.id, .allow)
        _ = await waitUntil { clock.sleeperCount == 1 }   // timeout timer cancelled, linger timer armed
        clock.advance(by: .seconds(4))
        #expect(await state(b, a.id) == .allowed)
        clock.advance(by: .seconds(1))
        #expect(await waitUntil { await b.approvals().isEmpty })
    }

    @Test func testNewApprovalSupersedesOlderPendingOfSameSession() async {
        let b = broker(ManualClock())
        let (a, sa) = await create(b)
        let (c, _) = await create(b)
        #expect(await next(sa) == ApprovalDecision.none)
        #expect(await state(b, a.id) == .resolvedElsewhere)
        #expect(await state(b, c.id) == .pending)
        let (other, _) = await create(b, session: "s2")
        #expect(await state(b, other.id) == .pending)
        #expect(await state(b, c.id) == .pending)
    }

    @Test func testPolicyReadAtCreateTime() async {
        let clock = ManualClock()
        let box = PolicyBox()
        let b = ApprovalBroker(clock: clock, policy: { box.value })
        box.value = ApprovalPolicy(timeoutSec: 20, onTimeout: "fallthrough")
        let (a, _) = await create(b)
        box.value = ApprovalPolicy(timeoutSec: 99, onTimeout: "deny")
        #expect(a.deadlineAt - a.createdAt == 20)
        _ = await waitUntil { clock.sleeperCount == 1 }
        clock.advance(by: .seconds(20))
        #expect(await waitUntil { await state(b, a.id) == .expired })
    }
}
final class PolicyBox: @unchecked Sendable {
    private let lock = NSLock(); private var _v = ApprovalPolicy(timeoutSec: 50, onTimeout: "fallthrough")
    var value: ApprovalPolicy { get { lock.withLock { _v } } set { lock.withLock { _v = newValue } } }
}

/// Registry/service level behaviours of the approval flow (S1/S5 amendments).
@Suite struct ApprovalFlowTests {
    struct Rig {
        let clock = ManualClock()
        let hub: Hub
        let shared: ClaudeShared
        let service: ClaudeService
        init(onTimeout: String = "fallthrough") throws {
            hub = Hub(paths: try makeTestPaths())
            shared = ClaudeShared(clock: clock, logger: LogSpy(), git: FakeGit(), policy: { ApprovalPolicy(timeoutSec: 50, onTimeout: onTimeout) })
            service = ClaudeService(shared: shared)
        }
        func start() async { await service.start(hub: hub); await shared.registry.flush() }
        func slice() async throws -> ClaudeSlice { await shared.registry.flush(); return try await claudeSlice(hub) }
        func pending() async -> [Approval] { await shared.broker.approvals().filter { $0.state == .pending } }
        func holdPermission(ts: Int = 100, tool: String = "Bash", cmd: String = "ls") async -> Task<HookReply, Never> {
            let t = Task { await service.hook(hookIngest("PermissionRequest", ts: ts, tool: tool, input: bash(cmd))) }
            _ = await waitUntil { await !pending().isEmpty }
            return t
        }
    }

    @Test func testLaterPreToolUseSweepsPendingToResolvedElsewhere() async throws {
        let r = try Rig(); await r.start()
        let held = await r.holdPermission(ts: 100)
        _ = await r.service.hook(hookIngest("PreToolUse", ts: 90, tool: "Bash", input: bash("ls")))   // same call, earlier ts: no sweep
        #expect(await r.pending().count == 1)
        _ = await r.service.hook(hookIngest("PreToolUse", ts: 200, tool: "Bash", input: bash("pwd")))
        #expect(await held.value == HookReply(decision: .none))
        let s = try await r.slice()
        #expect(s.approvals.first?.state == .resolvedElsewhere)
        #expect(s.sessions.first?.status == .working)
    }

    @Test func testDenyInterruptSetsSessionIdleWithoutStop() async throws {
        let r = try Rig(); await r.start()
        let held = await r.holdPermission()
        let id = try #require(await r.pending().first).id
        try await r.shared.registry.decide(approvalId: id, .deny(message: nil), interrupt: true)
        #expect(await held.value.decision == .deny)
        let s = try await r.slice()
        #expect(s.sessions.first?.status == .idle)
        #expect(s.approvals.first?.state == .denied)
    }

    @Test func testPermissionPromptNotificationDoesNotDuplicateApproval() async throws {
        let r = try Rig(); await r.start()
        let held = await r.holdPermission(ts: 100)
        _ = await r.service.hook(hookIngest("Notification", ts: 150, extra: ["notification_type": .string("permission_prompt")]))
        let s = try await r.slice()
        #expect(s.approvals.count == 1)
        #expect(s.sessions.first?.status == .needsYou)
        held.cancel(); _ = await held.value
    }

    @Test func testLateDecisionAfterSweepIsHarmless() async throws {
        let r = try Rig(); await r.start()
        let held = await r.holdPermission(ts: 100)
        let id = try #require(await r.pending().first).id
        _ = await r.service.hook(hookIngest("Stop", ts: 200, extra: ["last_assistant_message": .string("done")]))
        _ = await held.value
        await #expect(throws: LedgeError.self) { try await r.shared.registry.decide(approvalId: id, .allow, interrupt: false) }
        #expect(try await r.slice().sessions.first?.status == .done)
    }

    @Test func testShimKillCancelsPendingApproval() async throws {
        let r = try Rig(); await r.start()
        let held = await r.holdPermission()
        let t0 = Date()
        held.cancel()   // what the ingest server does when the shim's socket closes
        #expect(await held.value == HookReply(decision: .none))
        // The broker can settle before the registry publishes the updated slice.
        #expect(await waitUntil(timeout: 0.1) {
            guard let slice = try? await r.slice() else { return false }
            return slice.approvals.first?.state == .resolvedElsewhere && slice.sessions.first?.status == .working
        })
        #expect(await r.pending().isEmpty)
        #expect(Date().timeIntervalSince(t0) < 0.5)
    }

    @Test func testShutdownResolvesPendingBeforeServerStop() async throws {
        let r = try Rig(); await r.start()
        let held = await r.holdPermission()
        // AppDelegate order: services.reversed().stop() first, then the server (which would wait for held handlers).
        await r.service.stop()
        #expect(await held.value == HookReply(decision: .none))
        #expect(await r.pending().isEmpty)
        // A hook arriving between service stop and server stop is released at once, never held, never allowed.
        let late = await r.service.hook(hookIngest("PermissionRequest", ts: 300, tool: "Bash", input: bash("ls")))
        #expect(late == HookReply(decision: .none))
    }

    @Test func testStalePermissionRequestStillGetsReplyPath() async throws {
        let r = try Rig(); await r.start()
        _ = await r.service.hook(hookIngest("UserPromptSubmit", ts: 500))
        let held = await r.holdPermission(ts: 100)   // older than lastTs
        #expect(try await r.slice().sessions.first?.status == .working)
        let id = try #require(await r.pending().first).id
        try await r.shared.registry.decide(approvalId: id, .allow, interrupt: false)
        #expect(await held.value.decision == .allow)
    }
}
