import Foundation

/// A reset that stopped part-way (`PrefixReset`): what is in the Trash already and what did not move.
public struct PrefixResetFailure: Error, CustomStringConvertible {
    /// The prefixes moved before the failure, in order.
    public let moved: [URL]
    /// The prefix that could not move; it and those after it are where they were.
    public let stuck: URL
    public let reason: Error

    /// For the app's log (English, like every log line).
    public var description: String {
        let done = moved.map(\.lastPathComponent).joined(separator: ", ")
        return "could not move \(stuck.lastPathComponent) to the Trash (\(reason)); "
            + (moved.isEmpty ? "nothing was moved" : "moved to the Trash before it: \(done)")
    }
}
