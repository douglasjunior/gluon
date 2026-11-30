import Foundation

public struct ProcessResult: Sendable {
    public let status: Int32
    public let output: String
    public let timedOut: Bool
    public var ok: Bool { status == 0 && !timedOut }
}

public enum ProcessError: Error { case launchFailed(String) }

private final class Box: @unchecked Sendable {
    let lock = NSLock()
    var process: Process?
    var buffer = Data()
    var all = Data()
    var timedOut = false
}

/// Async process helper: streams output line by line, supports timeout and task cancellation,
/// never blocks the calling thread (everything runs on background queues).
public enum ProcessRunner {
    @discardableResult
    public static func run(_ exe: String, _ args: [String] = [], env: [String: String]? = nil,
                           timeout: TimeInterval? = nil,
                           onLine: (@Sendable (String) -> Void)? = nil) async throws -> ProcessResult {
        let box = Box()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if let env { p.environment = ProcessInfo.processInfo.environment.merging(env) { $1 } }
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        box.process = p

        @Sendable func emit(_ data: Data, final: Bool) {
            box.lock.lock()
            box.all.append(data)
            box.buffer.append(data)
            var lines: [String] = []
            while let nl = box.buffer.firstIndex(of: 10) {
                lines.append(String(decoding: box.buffer[box.buffer.startIndex..<nl], as: UTF8.self))
                box.buffer.removeSubrange(box.buffer.startIndex...nl)
            }
            if final, !box.buffer.isEmpty {
                lines.append(String(decoding: box.buffer, as: UTF8.self)); box.buffer.removeAll()
            }
            box.lock.unlock()
            if let onLine { lines.forEach(onLine) }
        }
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if !d.isEmpty { emit(d, final: false) }
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<ProcessResult, Error>) in
                p.terminationHandler = { proc in
                    pipe.fileHandleForReading.readabilityHandler = nil
                    emit(pipe.fileHandleForReading.readDataToEndOfFile(), final: true)
                    box.lock.lock()
                    let out = String(decoding: box.all, as: UTF8.self)
                    let to = box.timedOut
                    box.lock.unlock()
                    cont.resume(returning: ProcessResult(status: proc.terminationStatus, output: out, timedOut: to))
                }
                do { try p.run() } catch {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    cont.resume(throwing: ProcessError.launchFailed("\(exe): \(error.localizedDescription)"))
                    return
                }
                if let timeout {
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                        if p.isRunning { box.lock.lock(); box.timedOut = true; box.lock.unlock(); p.terminate() }
                    }
                }
            }
        } onCancel: {
            if let p = box.process, p.isRunning { p.terminate() }
        }
    }
}
