import AppKit
import LedgeProto

@MainActor
final class UIModeController {
    private var mode: UIMode?
    private let show: () -> Void
    private let hide: () -> Void
    private let setPolicy: (NSApplication.ActivationPolicy) -> Void

    init(show: @escaping () -> Void, hide: @escaping () -> Void,
         setPolicy: @escaping (NSApplication.ActivationPolicy) -> Void) {
        self.show = show
        self.hide = hide
        self.setPolicy = setPolicy
    }

    func apply(_ settings: SettingsSlice) {
        let next = settings.ui.mode
        setPolicy(next == .network || settings.hideDockIcon ? .accessory : .regular)
        guard next != mode else { return }
        mode = next
        if next == .network { hide() } else { show() }
    }
}
