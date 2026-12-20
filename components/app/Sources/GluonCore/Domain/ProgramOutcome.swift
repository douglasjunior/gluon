import Foundation

/// How a `gluon runprogram` process ended.
public enum ProgramOutcome: Equatable, Sendable {
    /// It ran and ended with `status` after `seconds`; `tail` is the last lines it printed (the launcher's own
    /// messages, before its log opens).
    case exited(status: Int32, seconds: TimeInterval, tail: [String])
    /// The launcher could not be run at all.
    case couldNotStart(String)
}

/// A program that did not start, as the user is told.
public struct ProgramFailure: Equatable, Sendable {
    public let programTitle: String
    /// What the launcher printed last, or the reason it could not run.
    public let detail: String

    /// A launcher that ends with an error soon after it started means the program did not open (a runtime in use, a
    /// prefix that cannot be set up). After that a status is the program's own: many return codes on a normal exit.
    public static let startWindow: TimeInterval = 10
    /// How many of the launcher's last lines are kept.
    public static let tailLines = 5

    public static func of(_ outcome: ProgramOutcome, title: String) -> ProgramFailure? {
        switch outcome {
        case .couldNotStart(let reason):
            return ProgramFailure(programTitle: title, detail: reason)
        case let .exited(status, seconds, tail):
            guard status != 0, seconds < startWindow else { return nil }
            return ProgramFailure(programTitle: title, detail: tail.suffix(tailLines).joined(separator: "\n"))
        }
    }
}
