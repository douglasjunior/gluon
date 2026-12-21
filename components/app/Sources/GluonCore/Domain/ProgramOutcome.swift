import GluonKit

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

/// A program that did not open, as the user is told.
public struct ProgramFailure: Equatable, Sendable {
    /// The Steam app id of the game in whose Windows it was opened.
    public let appId: String
    public let programTitle: String
    /// What the launcher printed last, or the reason it could not run.
    public let detail: String

    /// How many of the launcher's last lines are kept.
    public static let tailLines = 5

    /// The failure an outcome stands for: a launcher that could not run, or one that says the program did not open
    /// (`ProgramRun.failureStatus`).
    public static func of(_ outcome: ProgramOutcome, appId: String, title: String) -> ProgramFailure? {
        switch outcome {
        case .couldNotStart(let reason):
            return ProgramFailure(appId: appId, programTitle: title, detail: reason)
        case let .exited(status, tail):
            guard status == ProgramRun.failureStatus else { return nil }
            return ProgramFailure(appId: appId, programTitle: title,
                                  detail: tail.suffix(tailLines).joined(separator: "\n"))
        }
    }
}
