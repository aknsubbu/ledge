import Foundation
import LedgeShimCore

// Thin shim: must never print to stdout except a decision JSON; the stub prints nothing and exits 0 (fail open).
_ = LedgeShimCoreModule.name
exit(0)
