/// How a `gluon runprogram` process ended.
public enum ProgramOutcome: Equatable, Sendable {
    /// It ended with `status`; `tail` is the last lines it printed (the launcher's own messages, before its log
    /// opens).
    case exited(status: Int32, tail: [String])
    /// The launcher could not be run at all.
    case couldNotStart(String)

    /// The outcome in the app's log (English, like every log line).
    public var logDescription: String {
        switch self {
        case .exited(let status, _): return "ended with status \(status)"
        case .couldNotStart(let reason): return "could not be run: \(reason)"
        }
    }
}
