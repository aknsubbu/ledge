import Foundation
// Startup baseline with Foundation + one JSONSerialization call.
let d = try? JSONSerialization.data(withJSONObject: ["v": 1, "event": "Stop"])
exit(d == nil ? 1 : 0)
