import ServiceManagement

@MainActor
struct LoginItemController {
    let isEnabled: () -> Bool
    let register: () throws -> Void
    let unregister: () throws -> Void

    init(isEnabled: @escaping () -> Bool = { SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval },
         register: @escaping () throws -> Void = { try SMAppService.mainApp.register() },
         unregister: @escaping () throws -> Void = { try SMAppService.mainApp.unregister() }) {
        self.isEnabled = isEnabled
        self.register = register
        self.unregister = unregister
    }

    func apply(_ enabled: Bool) throws {
        guard enabled != isEnabled() else { return }
        if enabled { try register() } else { try unregister() }
    }
}
