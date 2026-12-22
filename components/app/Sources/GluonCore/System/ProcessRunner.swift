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
    private static func makeProcess(_ executable: String, _ arguments: [String],
                                    env: [String: String]?, inherit: (String) -> Bool, pipe: Pipe) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let inherited = ProcessInfo.processInfo.environment.filter { inherit($0.key) }
        process.environment = inherited.merging(env ?? [:]) { $1 }
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        return process
    }

    private static func scheduleTimeout(_ timeout: TimeInterval?, for process: Process, state: RunState) {
        guard let timeout else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            guard process.isRunning else { return }
            state.lock.lock()
            state.timedOut = true
            state.lock.unlock()
            process.terminate()
        }
    }

    /// Runs `executable` with the variables of this process that `inherit` accepts, plus those of `env`, which win.
    @discardableResult
    public static func run(_ executable: String, _ arguments: [String] = [], env: [String: String]? = nil,
                           inherit: (String) -> Bool = { _ in true }, timeout: TimeInterval? = nil,
                           onLine: (@Sendable (String) -> Void)? = nil) async throws -> ProcessResult {
        let state = RunState()
        let pipe = Pipe()
        let process = makeProcess(executable, arguments, env: env, inherit: inherit, pipe: pipe)
        state.process = process

        /// Records `data` and forwards every completed line (and, when `final`, the unterminated rest).
        @Sendable func emit(_ data: Data, final: Bool) {
            state.lock.lock()
            state.allOutput.append(data)
            state.pendingLine.append(data)
            var lines: [String] = []
            while let end = state.pendingLine.firstIndex(of: newline) {
                let slice = state.pendingLine[state.pendingLine.startIndex..<end]
                lines.append(decodeToolOutput(slice))
                state.pendingLine.removeSubrange(state.pendingLine.startIndex...end)
            }
            if final, !state.pendingLine.isEmpty {
                lines.append(decodeToolOutput(state.pendingLine))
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
                    let output = decodeToolOutput(state.allOutput)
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
                scheduleTimeout(timeout, for: process, state: state)
            }
        } onCancel: {
            if let process = state.process, process.isRunning { process.terminate() }
        }
    }
}

/// External tools can print bytes that are not valid UTF-8; they become U+FFFD instead of losing the whole output.
private func decodeToolOutput<Bytes: Collection>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
    // swiftlint:disable:next optional_data_string_conversion
    String(decoding: bytes, as: UTF8.self)
}
