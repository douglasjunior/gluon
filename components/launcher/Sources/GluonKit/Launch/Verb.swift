/// The verbs Steam passes to the compatibility tool: `gluon <verb> <program> [args...]`.
enum Verb: String {
    case waitForExitAndRun = "waitforexitandrun"
    case run
    case runInPrefix = "runinprefix"
    case getCompatPath = "getcompatpath"
    case getNativePath = "getnativepath"

    /// Path-translation queries: Gluon has no path mapping, so the argument is echoed back.
    var isPathQuery: Bool { self == .getCompatPath || self == .getNativePath }
}
