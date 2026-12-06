import AppKit
import LedgeProto

@MainActor
final class MenuBarController: NSObject {
    enum Command {
        case show, settings, pair, fullscreen, mode(UIMode)
    }

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let waiting = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let perform: (Command) -> Void

    init(perform: @escaping (Command) -> Void) {
        self.perform = perform
        super.init()
        let menu = NSMenu()
        menu.addItem(makeItem("Show Ledge", #selector(showWindow)))
        menu.addItem(makeItem("Settings…", #selector(showSettings)))
        menu.addItem(makeItem("Pair iPad…", #selector(pair)))
        menu.addItem(makeItem("Enter Full Screen", #selector(fullscreen)))
        let modeItem = NSMenuItem(title: "UI", action: nil, keyEquivalent: "")
        let modes = NSMenu()
        for (index, title) in ["Window", "iPad", "Both"].enumerated() {
            let option = makeItem(title, #selector(setMode(_:)))
            option.tag = index
            modes.addItem(option)
        }
        modeItem.submenu = modes
        menu.addItem(modeItem)
        menu.addItem(.separator())
        menu.addItem(waiting)
        menu.addItem(makeItem("Quit Ledge", #selector(quit)))
        item.menu = menu
        update(usage: nil, claude: nil)

        let main = NSMenu()
        let app = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(makeItem("Settings…", #selector(showSettings), key: ","))
        appMenu.addItem(makeItem("Quit Ledge", #selector(quit), key: "q"))
        app.submenu = appMenu
        main.addItem(app)
        let edit = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: NSSelectorFromString("redo:"), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.submenu = editMenu
        main.addItem(edit)
        let window = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        let windows = NSMenu(title: "Window")
        let full = makeItem("Enter Full Screen", #selector(fullscreen), key: "f")
        full.keyEquivalentModifierMask = [.control, .command]
        windows.addItem(full)
        window.submenu = windows
        main.addItem(window)
        NSApp.mainMenu = main
    }

    func update(usage: UsageSlice?, claude: ClaudeSlice?) {
        item.button?.title = menuTitle(usage: usage, claude: claude, now: Date())
        let count = claude?.approvals.filter { $0.state == .pending }.count ?? 0
        waiting.title = count == 1 ? "1 approval waiting" : "\(count) approvals waiting"
    }

    func update(mode: UIMode) {
        item.menu?.item(withTitle: "UI")?.submenu?.items.forEach {
            $0.state = UIMode.allCases[$0.tag] == mode ? .on : .off
        }
    }

    private func makeItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = self
        return entry
    }

    @objc private func showWindow() { perform(.show) }
    @objc private func showSettings() { perform(.settings) }
    @objc private func pair() { perform(.pair) }
    @objc private func fullscreen() { perform(.fullscreen) }
    @objc private func setMode(_ sender: NSMenuItem) { perform(.mode(UIMode.allCases[sender.tag])) }
    @objc private func quit() { NSApp.terminate(nil) }
}
