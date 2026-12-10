import AppKit
import Foundation
import LedgeCore
import LedgeMac
import LedgeProto

actor PermissionsService: LedgeService {
    let name = "permissions"

    private let query: any PermissionQuerying
    private let opener: any URLOpening
    private let center: NotificationCenter
    private let clock: any LedgeClock
    private struct Read {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: AsyncStream<PermissionState>.Continuation]
    }

    private var reads: [PermissionKind: Read] = [:]
    private var observer: (any NSObjectProtocol)?
    private var requests: AsyncStream<Void>.Continuation?
    private var pollTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?

    init(
        query: any PermissionQuerying = SystemPermissionQuery(),
        opener: any URLOpening = PermissionSettingsOpener(),
        center: NotificationCenter = .default,
        clock: any LedgeClock = SystemClock()
    ) {
        self.query = query
        self.opener = opener
        self.center = center
        self.clock = clock
    }

    func start(hub: Hub) async {
        guard refreshTask == nil else { return }

        let (changes, requestRefresh) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        requests = requestRefresh
        observer = center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
            requestRefresh.yield()
        }
        requestRefresh.yield()
        refreshTask = Task { [self] in
            for await _ in changes {
                if Task.isCancelled { return }
                let items = await readPermissions()
                if Task.isCancelled { return }
                await hub.publish("permissions", status: .ok, message: nil, data: PermissionsSlice(items: items))
            }
        }
        pollTask = Task { [clock] in
            while !Task.isCancelled {
                do { try await clock.sleep(for: .seconds(5)) } catch { return }
                if await hub.connectedClients > 0 { requestRefresh.yield() }
            }
        }
    }

    func stop() async {
        if let observer { center.removeObserver(observer) }
        observer = nil
        requests?.finish()
        requests = nil
        pollTask?.cancel()
        refreshTask?.cancel()
        pollTask = nil
        refreshTask = nil
        for read in reads.values {
            read.task.cancel()
            for waiter in read.waiters.values { waiter.finish() }
        }
        reads.removeAll()
    }

    func handle(action: String, params: Data) async throws -> Data? {
        guard action == "permissions.request" || action == "permissions.openSettings" else { return nil }
        guard let params = try? JSONDecoder().decode(PermissionsKindParams.self, from: params) else {
            throw LedgeError(code: .badRequest, message: "Unknown permission kind")
        }
        let kind = params.kind
        if action == "permissions.request", await readState(kind) == .notDetermined, await query.request(kind) {
            requests?.yield()
            return Data("{}".utf8)
        }
        // macOS lists an app under these two only after the app has asked.
        if kind == .accessibility || kind == .screenRecording, await readState(kind) != .granted {
            _ = await query.request(kind)
        }
        if !(await opener.open(PermissionPane.url(for: kind))) {
            throw LedgeError(code: .unavailable, message: "Could not open System Settings")
        }
        return Data("{}".utf8)
    }

    private func readPermissions() async -> [PermissionItem] {
        await withTaskGroup(of: PermissionItem.self) { group in
            for kind in PermissionKind.allCases {
                group.addTask { await PermissionItem(kind: kind, state: self.readState(kind)) }
            }
            var states: [PermissionKind: PermissionState] = [:]
            for await item in group { states[item.kind] = item.state }
            return PermissionKind.allCases.map { PermissionItem(kind: $0, state: states[$0] ?? .unknown) }
        }
    }

    private func readState(_ kind: PermissionKind) async -> PermissionState {
        let waiter = UUID()
        let (states, reply) = AsyncStream<PermissionState>.makeStream(bufferingPolicy: .bufferingOldest(1))
        if reads[kind] != nil {
            reads[kind]?.waiters[waiter] = reply
        } else {
            // Keep one call in flight per kind. A non-cooperative framework call may outlive
            // individual waiters and must not create a new detached task at every poll.
            let id = UUID()
            let task = Task.detached { [weak self, query] in
                let answer = await query.state(of: kind)
                await self?.completeRead(kind, id: id, state: answer)
            }
            reads[kind] = Read(id: id, task: task, waiters: [waiter: reply])
        }

        let timeout = Task {
            try await Task.sleep(for: .seconds(2))
            reply.yield(.unknown)
            reply.finish()
        }
        defer {
            timeout.cancel()
            reads[kind]?.waiters.removeValue(forKey: waiter)
        }
        for await state in states { return state }
        return .unknown
    }

    private func completeRead(_ kind: PermissionKind, id: UUID, state: PermissionState) {
        guard let read = reads[kind], read.id == id else { return }
        reads[kind] = nil
        for waiter in read.waiters.values {
            waiter.yield(state)
            waiter.finish()
        }
    }

}

struct PermissionSettingsOpener: URLOpening {
    func open(_ url: URL) async -> Bool {
        await MainActor.run { NSWorkspace.shared.open(url) }
    }
}
