import Carbon

struct HotKeySpec: Equatable {
    let keyCode: UInt32
    let carbonModifiers: UInt32

    static let fallback = HotKeySpec(keyCode: UInt32(kVK_Space), carbonModifiers: UInt32(optionKey))

    static func parse(_ value: String) -> HotKeySpec? {
        let normalized = value.lowercased()
            .replacingOccurrences(of: "⌥", with: "alt+")
            .replacingOccurrences(of: "⌃", with: "ctrl+")
            .replacingOccurrences(of: "⌘", with: "cmd+")
            .replacingOccurrences(of: "⇧", with: "shift+")
        let parts = normalized.split(separator: "+", omittingEmptySubsequences: false)
        let keys: [Substring: Int] = [
            "space": kVK_Space, "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D,
            "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I,
            "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N,
            "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S,
            "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
            "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
        ]
        guard let key = parts.last.flatMap({ keys[$0] }), parts.count > 1 else { return nil }
        let flags = ["alt": optionKey, "option": optionKey, "ctrl": controlKey,
                     "control": controlKey, "cmd": cmdKey, "command": cmdKey, "shift": shiftKey]
        var modifiers: UInt32 = 0
        for part in parts.dropLast() {
            guard let flag = flags[String(part)], modifiers & UInt32(flag) == 0 else { return nil }
            modifiers |= UInt32(flag)
        }
        return HotKeySpec(keyCode: UInt32(key), carbonModifiers: modifiers)
    }
}
