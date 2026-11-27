import Foundation

enum ServerFixtures {
    /// Dual-stack node (two `n` lines, one pid) plus ControlCenter on 5000 and 7000, as `lsof -Fpcn` prints it.
    static let dualStack = "p501\ncnode\nf21\nn*:3000\nf22\nn[::1]:3000\np777\ncControlCenter\nf9\nn*:5000\nf10\nn*:7000\n"
    /// Garbage before any pid, a non-numeric pid, bad and out-of-range ports, an empty `n` line.
    static let malformed = "garbage\nnx:1234\npabc\ncnode\nn*:4000\np12\ncvite\nn*:notaport\nn*:5173\nn\np13\nn*:70000\n"
}
