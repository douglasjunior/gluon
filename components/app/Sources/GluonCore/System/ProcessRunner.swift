import Foundation

public struct ProcessResult: Sendable {
    public let status: Int32
    public let output: String
    public let timedOut: Bool
    public var ok: Bool { status == 0 && !timedOut }
}

public enum ProcessError: Error {
    case launchFailed(String)
}

/// State shared between the pipe's reader thread, the termination handler, the timeout and cancellation.
private final class RunState: @unchecked Sendable {
    let lock = NSLock()
    var process: Process?
    var pendingLine = Data()
    var allOutput = Data()
    var timedOut = false
}

private let newline = UInt8(ascii: "\n")

/// Async process helper: streams output line by line, supports timeout and task cancellation,
/// never blocks the calling thread (everything runs on background queues).
public enum ProcessRunner {
    @discardableResult
    public static func run(_ executable: String, _ arguments: [String] = [], env: [String: String]? = nil,
                           timeout: TimeInterval? = nil,
                           onLine: (@Sendable (String) -> Void)? = nil) async throws -> ProcessResult {
        let state = RunState()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let env { process.environment = ProcessInfo.processInfo.environment.merging(env) { $1 } }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        state.process = process

        /// Records `data` and forwards every completed line (and, when `final`, the unterminated rest).
        @Sendable func emit(_ data: Data, final: Bool) {
            state.lock.lock()
            state.allOutput.append(data)
            state.pendingLine.append(data)
            var lines: [String] = []
            while let end = state.pendingLine.firstIndex(of: newline) {
                lines.append(String(decoding: state.pendingLine[state.pendingLine.startIndex..<end], as: UTF8.self))
                state.pendingLine.removeSubrange(state.pendingLine.startIndex...end)
            }
            if final, !state.pendingLine.isEmpty {
                lines.append(String(decoding: state.pendingLine, as: UTF8.self))
                state.pendingLine.removeAll()
            }
            state.lock.unlock()
            if let onLine { lines.forEach(onLine) }
        }
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty { emit(data, final: false) }
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ProcessResult, Error>) in
                process.terminationHandler = { finished in
                    pipe.fileHandleForReading.readabilityHandler = nil
                    emit(pipe.fileHandleForReading.readDataToEndOfFile(), final: true)
                    state.lock.lock()
                    let output = String(decoding: state.allOutput, as: UTF8.self)
                    let timedOut = state.timedOut
                    state.lock.unlock()
                    continuation.resume(returning: ProcessResult(status: finished.terminationStatus,
                                                                 output: output, timedOut: timedOut))
                }
                do {
                    try process.run()
                } catch {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    let reason = "\(executable): \(error.localizedDescription)"
                    continuation.resume(throwing: ProcessError.launchFailed(reason))
                    return
                }
                if let timeout {
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                        guard process.isRunning else { return }
                        state.lock.lock()
                        state.timedOut = true
                        state.lock.unlock()
                        process.terminate()
                    }
                }
            }
        } onCancel: {
            if let process = state.process, process.isRunning { process.terminate() }
        }
    }
}
