import Foundation
import LedgeProto
import LedgeCore

enum LANRedaction {
    static func filter(sliceName: String, _ env: AnySliceEnvelope, principal: Principal) -> AnySliceEnvelope {
        guard case .device(_, let scope) = principal else { return env }
        guard let data = env.data else { return env }

        var out = env
        switch sliceName {
        case "appinfo":
            guard var obj = data.objectValue else { return env }
            obj["client"] = .object([
                "kind": .string(ClientKind.lan.rawValue),
                "scope": .string(scope.rawValue)
            ])
            out.data = .object(obj)
            return out

        case "clipboard":
            // Copied text can be a password or a key, and only Control can put an item back on the clipboard.
            guard scope != .control else { return env }
            out.status = .unavailable
            out.message = "Hidden on View only devices"
            out.data = nil
            return out

        case "lan":
            let enabled = data["enabled"] ?? .bool(false)
            out.data = .object(["enabled": enabled])
            return out

        case "settings":
            guard var obj = data.objectValue else { return env }
            obj.removeValue(forKey: "scanRoots")
            obj.removeValue(forKey: "repoOpener")
            obj.removeValue(forKey: "lan")
            if obj["focus"] != nil {
                obj["focus"] = .object([:])
            }
            if let servers = obj["pinnedServers"]?.arrayValue {
                obj["pinnedServers"] = .array(servers.map { item in
                    guard var serverObj = item.objectValue else { return item }
                    serverObj.removeValue(forKey: "startCommand")
                    serverObj.removeValue(forKey: "logPath")
                    return .object(serverObj)
                })
            }
            out.data = .object(obj)
            return out

        case "claude":
            guard var obj = data.objectValue else { return env }
            if let approvals = obj["approvals"]?.arrayValue {
                obj["approvals"] = .array(approvals.map { redactCwd($0) })
            }
            if let sessions = obj["sessions"]?.arrayValue {
                obj["sessions"] = .array(sessions.map { redactCwd($0) })
            }
            out.data = .object(obj)
            return out

        default:
            return env
        }
    }

    private static func redactCwd(_ item: JSONValue) -> JSONValue {
        guard var obj = item.objectValue, let cwd = obj["cwd"]?.stringValue, !cwd.isEmpty else {
            return item
        }
        obj["cwd"] = .string(URL(fileURLWithPath: cwd).lastPathComponent)
        return .object(obj)
    }
}
