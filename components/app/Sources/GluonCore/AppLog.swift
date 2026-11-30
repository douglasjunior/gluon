import Foundation

/// Appends to ~/Library/Logs/Gluon/setup.log and keeps an in-memory tail for "Show details".
public final class AppLog: @unchecked Sendable {
    private let lock = NSLock()
    private let file: URL
    public private(set) var lines: [String] = []
    public init(paths: Paths = Paths()) {
        try? FileManager.default.createDirectory(at: paths.logsDir, withIntermediateDirectories: true)
        file = paths.logsDir.appendingPathComponent("setup.log")
    }
    public func add(_ line: String) {
        lock.lock(); defer { lock.unlock() }
        lines.append(line)
        if let d = (line + "\n").data(using: .utf8) {
            if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(d); try? h.close() }
            else { try? d.write(to: file) }
        }
    }
    public func tail(_ n: Int = 30) -> String { lock.lock(); defer { lock.unlock() }; return lines.suffix(n).joined(separator: "\n") }
}
