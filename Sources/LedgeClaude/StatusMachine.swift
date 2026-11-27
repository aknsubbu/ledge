import Foundation
import LedgeProto

struct SessionState: Equatable, Sendable {
    var status: SessionStatus
    var activity: String
    var lastTs: Int
}

enum ApprovalEffect: Equatable, Sendable {
    case none
    case create
    case resolveAll        // every pending approval of the session (event ts later than the approval's)
    case resolveMatching   // pending approvals with the same tool + input
    case sweepLater        // pending approvals created before this event's ts
}

enum SessionChange: Equatable, Sendable {
    case ignored
    case upsert(SessionState)
    case remove
}

struct Transition: Equatable, Sendable {
    var change: SessionChange
    var approval: ApprovalEffect
}

/// Pure session status rules (index 3.6). `hasPending` is "an approval is still pending after this event's sweep".
enum StatusMachine {
    static func reduce(session: SessionState?, event: ClaudeEvent, ts: Int, hasPending: Bool) -> Transition {
        if event.agentId != nil { return reduceSubagent(session: session, event: event, ts: ts) }
        if event.kind == .sessionEnd { return Transition(change: .remove, approval: .resolveAll) }

        if let session, ts < session.lastTs {
            // Out of order: no status change. A PermissionRequest still needs its approval and reply path.
            return Transition(change: .ignored, approval: event.kind == .permissionRequest ? .create : .none)
        }
        var s = session ?? SessionState(status: .idle, activity: "", lastTs: 0)
        s.lastTs = max(s.lastTs, ts)
        var effect = ApprovalEffect.none
        switch event.kind {
        case .sessionStart:
            if session == nil { s.activity = "Session started" }
        case .userPromptSubmit:
            s.status = .working; s.activity = "Thinking…"; effect = .resolveAll
        case .preToolUse:
            s.status = hasPending ? .needsYou : .working
            if let a = event.toolActivity { s.activity = a }
            effect = .sweepLater
        case .postToolUse:
            s.status = hasPending ? .needsYou : .working
            effect = .resolveMatching
        case .permissionRequest:
            s.status = .needsYou; effect = .create
        case .notification(let type):
            switch type {
            case .permissionPrompt, .elicitationDialog, .agentNeedsInput: s.status = .needsYou
            case .idlePrompt: if s.status != .done && !hasPending { s.status = .idle }
            case .unknown: break
            }
        case .stop:
            s.status = .done; s.activity = oneLine(event.lastAssistantMessage, limit: 80, fallback: "Done"); effect = .resolveAll
        case .sessionEnd, .other:
            break
        }
        return Transition(change: .upsert(s), approval: effect)
    }

    /// Subagent events never create a card or change status; they only touch the parent's activity. A subagent
    /// PermissionRequest is the exception: its hook blocks until answered, so it gets an Approval on the parent.
    private static func reduceSubagent(session: SessionState?, event: ClaudeEvent, ts: Int) -> Transition {
        switch event.kind {
        case .permissionRequest:
            var s = session ?? SessionState(status: .idle, activity: "", lastTs: 0)
            s.status = .needsYou
            return Transition(change: .upsert(s), approval: .create)
        case .preToolUse:
            guard var s = session else { return Transition(change: .ignored, approval: .none) }
            if let a = event.toolActivity { s.activity = a }
            return Transition(change: .upsert(s), approval: .none)
        case .postToolUse:
            return Transition(change: .ignored, approval: .resolveMatching)
        default:
            return Transition(change: .ignored, approval: .none)
        }
    }

    static func oneLine(_ text: String?, limit: Int, fallback: String) -> String {
        let collapsed = (text ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return collapsed.isEmpty ? fallback : String(collapsed.prefix(limit))
    }
}
