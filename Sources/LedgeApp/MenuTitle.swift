import Foundation
import LedgeProto

func menuTitle(usage: UsageSlice?, claude: ClaudeSlice?, now: Date) -> String {
    let waiting = claude?.sessions.filter { $0.status == .needsYou }.count ?? 0
    var result = "—"
    if let window = usage?.fiveHour, Double(window.resetsAt) > now.timeIntervalSince1970,
       window.usedPct.isFinite {
        result = String(format: "%.0f%%", window.usedPct)
    }
    return waiting == 0 ? result : "\(result) · \(waiting) waiting"
}

enum QuitPolicy {
    static func needsConfirmation(pendingApprovals: Int) -> Bool { pendingApprovals > 0 }
}
