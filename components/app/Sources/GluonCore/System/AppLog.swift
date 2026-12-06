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
        lock.lock()
        defer { lock.unlock() }
        lines.append(line)
        guard let data = (line + "\n").data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: file)
        }
    }
}
