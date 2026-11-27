import Foundation
import LedgeProto

public struct ActionResponse: Sendable {
    public var status: Int
    public var body: Data
}

/// `POST /api/actions/<name>` semantics: `{ok:true,data?}` or `{ok:false,error:{code,message}}`.
/// HTTP status is 200 for every outcome except `denied` (403), so clients can always read the JSON body.
public struct ActionRouter: Sendable {
    public let hub: Hub
    public init(hub: Hub) { self.hub = hub }

    public func respond(action: String, body: Data) async -> ActionResponse {
        let params = body.isEmpty ? Data("{}".utf8) : body
        guard (try? JSONDecoder().decode(JSONValue.self, from: params)) != nil else {
            return failure(.badRequest, "body is not valid JSON")
        }
        do {
            let result = try await hub.perform(action: action, params: params) ?? Data("{}".utf8)
            return success(result)
        } catch let e as LedgeError {
            return failure(e.code, e.message)
        } catch {
            // Never echo unexpected error text: it may contain paths or tool input.
            return failure(.internal, "internal error")
        }
    }

    private func success(_ result: Data) -> ActionResponse {
        var obj: [String: JSONValue] = ["ok": .bool(true)]
        if let value = try? JSONDecoder().decode(JSONValue.self, from: result), value != .object([:]) {
            obj["data"] = value
        }
        return ActionResponse(status: 200, body: (try? JSONEncoder().encode(JSONValue.object(obj))) ?? Data("{\"ok\":true}".utf8))
    }

    private func failure(_ code: ErrorCode, _ message: String) -> ActionResponse {
        let body = (try? JSONEncoder().encode(ActionFailure(code: code, message: message))) ?? Data()
        return ActionResponse(status: code == .denied ? 403 : 200, body: body)
    }
}
