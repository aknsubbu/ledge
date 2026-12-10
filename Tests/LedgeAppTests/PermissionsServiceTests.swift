import AppKit
import Foundation
import LedgeCore
import LedgeMac
import LedgeProto
import Testing
@testable import LedgeApp

@Suite struct PermissionsServiceTests {
    @Test func publishesEveryKindInEnumOrder() async throws {
        let test = PermissionTest()
        await test.service.start(hub: test.hub)
        let slice = try #require(await test.slice())
        #expect(slice.items.map(\.kind) == PermissionKind.allCases)
        #expect(slice.items.allSatisfy { $0.state == .granted })
        await test.service.stop()
    }

    @Test func hangingQueryBecomesUnknownWithoutDelayingOtherKinds() async throws {
        let test = PermissionTest(query: FakePermissionQuery(hanging: .automationTerminal))
        let start = ContinuousClock.now
        await test.service.start(hub: test.hub)
        let slice = try #require(await test.slice(timeout: .seconds(3)))
        #expect(start.duration(to: .now) < .seconds(3))
        #expect(slice.items.first { $0.kind == .automationTerminal }?.state == .unknown)
        #expect(slice.items.filter { $0.kind != .automationTerminal }.allSatisfy { $0.state == .granted })
        await test.service.stop()
    }

    @Test func requestPromptsWhenNotDetermined() async throws {
        let test = PermissionTest(query: FakePermissionQuery(states: [.microphone: .notDetermined]))
        try await test.act("permissions.request", .microphone)
        #expect(await test.query.requested == [.microphone])
        #expect(await test.opener.urls.isEmpty)
    }

    @Test func requestOpensPaneWhenDenied() async throws {
        let test = PermissionTest(query: FakePermissionQuery(states: [.calendars: .denied]))
        try await test.act("permissions.request", .calendars)
        #expect(await test.query.requested.isEmpty)
        #expect(await test.opener.urls.map(\.absoluteString) == [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars",
        ])
    }

    @Test func openSettingsAlwaysOpens() async throws {
        let test = PermissionTest(query: FakePermissionQuery(states: [.microphone: .notDetermined]))
        try await test.act("permissions.openSettings", .microphone)
        #expect(await test.query.requested.isEmpty)
        #expect(await test.opener.urls.count == 1)
    }

    // macOS lists an app under these two only after the app has asked, so ask before showing the list.
    @Test(arguments: [PermissionKind.accessibility, .screenRecording])
    func openingSettingsAsksFirstSoLedgeIsListed(kind: PermissionKind) async throws {
        let test = PermissionTest(query: FakePermissionQuery(states: [kind: .unknown]))
        try await test.act("permissions.openSettings", kind)
        #expect(await test.query.requested == [kind])
        #expect(await test.opener.urls.count == 1)
    }

    @Test func openingSettingsForAGrantedPermissionDoesNotAskAgain() async throws {
        let test = PermissionTest(query: FakePermissionQuery(states: [.accessibility: .granted]))
        try await test.act("permissions.openSettings", .accessibility)
        #expect(await test.query.requested.isEmpty)
        #expect(await test.opener.urls.count == 1)
    }

    @Test func unknownKindIsBadRequest() async {
        let test = PermissionTest()
        do {
            _ = try await test.service.handle(action: "permissions.request", params: Data(#"{"kind":"doesNotExist"}"#.utf8))
            Issue.record("Expected badRequest")
        } catch {
            #expect((error as? LedgeError)?.code == .badRequest)
        }
    }

    @Test func becomingActiveRequeriesWithoutClients() async throws {
        let test = PermissionTest()
        await test.service.start(hub: test.hub)
        _ = try #require(await test.slice())
        await test.query.set(.denied, for: .microphone)
        test.center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        let updated = await test.slice {
            $0.items.contains { $0.kind == .microphone && $0.state == .denied }
        }
        #expect(updated != nil)
        await test.service.stop()
    }

    @Test func pollsOnlyWhileAClientIsConnected() async throws {
        let test = PermissionTest()
        await test.service.start(hub: test.hub)
        _ = try #require(await test.slice())
        let perRound = PermissionKind.allCases.count
        for _ in 1...3 {
            try #require(await eventually { test.clock.sleeperCount == 1 })
            test.clock.advance(by: .seconds(5))
        }
        try #require(await eventually { test.clock.sleeperCount == 1 })
        #expect(await test.query.readCount == perRound)
        await test.hub.clientConnected()
        for expected in 2...4 {
            test.clock.advance(by: .seconds(5))
            #expect(await eventually { await test.query.readCount == expected * perRound && test.clock.sleeperCount == 1 })
        }
        await test.service.stop()
    }
}

private struct PermissionTest {
    let query: FakePermissionQuery
    let opener = FakePermissionOpener()
    let clock = ManualClock()
    let center = NotificationCenter()
    let hub = testHub()
    let service: PermissionsService

    init(query: FakePermissionQuery = FakePermissionQuery()) {
        self.query = query
        service = PermissionsService(query: query, opener: opener, center: center, clock: clock)
    }

    func act(_ action: String, _ kind: PermissionKind) async throws {
        _ = try await service.handle(action: action, params: JSONEncoder().encode(PermissionsKindParams(kind: kind)))
    }

    func slice(
        timeout: Duration = .seconds(1), where predicate: (PermissionsSlice) -> Bool = { _ in true }
    ) async -> PermissionsSlice? {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let slice = await hub.snapshot()["permissions"]?.decoded(PermissionsSlice.self), predicate(slice) { return slice }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }
}

actor FakePermissionQuery: PermissionQuerying {
    private var states: [PermissionKind: PermissionState]
    private let hanging: PermissionKind?
    private(set) var requested: [PermissionKind] = []
    private(set) var readCount = 0

    init(states: [PermissionKind: PermissionState] = [:], hanging: PermissionKind? = nil) {
        self.states = states
        self.hanging = hanging
    }

    func set(_ state: PermissionState, for kind: PermissionKind) { states[kind] = state }

    func state(of kind: PermissionKind) async -> PermissionState {
        readCount += 1
        if kind == hanging {
            // This queue continuation deliberately ignores the task's cancellation.
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + 10) { continuation.resume() }
            }
        }
        return states[kind] ?? .granted
    }

    func request(_ kind: PermissionKind) async -> Bool {
        requested.append(kind)
        return true
    }
}

actor FakePermissionOpener: URLOpening {
    private(set) var urls: [URL] = []
    func open(_ url: URL) async -> Bool { urls.append(url); return true }
}
