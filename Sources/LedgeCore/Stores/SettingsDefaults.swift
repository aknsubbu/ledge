import Foundation
import LedgeProto

/// B7 product defaults (plan W2 B7). The bare `SettingsSlice()` values are contract defaults only.
enum SettingsDefaults {
    static let dock = [
        "com.apple.Terminal", "com.apple.Safari", "com.apple.Notes", "com.apple.Music",
        "com.apple.mail", "com.apple.MobileSMS", "com.apple.finder", "com.microsoft.VSCode",
    ]

    static let promptTemplates: [PromptTemplate] = [
        PromptTemplate(id: "run-tests", label: "Run tests", text: "Run the test suite and report any failures."),
        PromptTemplate(id: "summarize", label: "Summarize", text: "Summarize what you have done so far in three bullets."),
        PromptTemplate(id: "review-diff", label: "Review diff", text: "Review the current git diff and list risks."),
        PromptTemplate(id: "commit", label: "Commit", text: "Commit the current changes with a clear conventional commit message."),
    ]

    static var settings: SettingsSlice { SettingsSlice(dock: dock, promptTemplates: promptTemplates) }

    /// Wireframe `DEF` (docs/design/command-centre-v5.html), 6 x 4 grid.
    static let layout = LayoutSlice(version: 1, placed: [
        "clock": [0, 0, 3, 2], "next": [3, 0, 3, 1], "claude": [3, 1, 3, 1], "weather": [0, 2, 2, 1],
        "tasks": [2, 2, 2, 1], "focus": [4, 2, 2, 1], "battery": [0, 3, 2, 1],
    ])

    static let modes = ModesSlice(active: nil, presets: [
        ModePreset(id: "deep-work", name: "Deep work", actions: [
            ModeAction(action: "focus.set", params: .object(["on": .bool(true)])),
            ModeAction(action: "power.keepAwake", params: .object(["on": .bool(true)])),
            ModeAction(action: "audio.setInputMuted", params: .object(["muted": .bool(false)])),
        ]),
        ModePreset(id: "study", name: "Study", actions: [
            ModeAction(action: "focus.set", params: .object(["on": .bool(true)])),
            ModeAction(action: "power.keepAwake", params: .object(["on": .bool(true)])),
        ]),
        ModePreset(id: "meeting", name: "Meeting", actions: [
            ModeAction(action: "power.keepAwake", params: .object(["on": .bool(true)])),
            ModeAction(action: "audio.setInputMuted", params: .object(["muted": .bool(false)])),
        ]),
        ModePreset(id: "break", name: "Break", actions: [
            ModeAction(action: "focus.set", params: .object(["on": .bool(false)])),
            ModeAction(action: "power.keepAwake", params: .object(["on": .bool(false)])),
        ]),
    ])

    static let timerDurationSec = 1500
}
