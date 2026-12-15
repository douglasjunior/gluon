import Foundation

/// The one HTTP download of GluonCore: Valve's legacycompat package, the runtime catalog and the runtimes all come
/// through here.
public enum FileDownloader {
    /// Bytes received so far.
    public typealias Progress = @Sendable (_ received: Int64) -> Void

    /// Downloads `url` into `file` (replacing it). Only a 200 answer counts; cancelling the calling task cancels the
    /// transfer.
    public static func download(_ url: URL, to file: URL, progress: Progress? = nil) async throws {
        let transfer = Transfer()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let task = URLSession.shared.downloadTask(with: url) { temporary, response, error in
                    continuation.resume(with: Result { try finish(temporary, response, error, into: file) })
                }
                transfer.start(task, progress: progress)
            }
        } onCancel: {
            transfer.cancel()
        }
    }

    /// The body of `url`, fetched past any cache so a published file that changed is seen at once. Only a 200 answer
    /// counts.
    public static func data(from url: URL) async throws -> Data {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        let (data, response) = try await URLSession.shared.data(for: request)
        try requireOK(response)
        return data
    }

    private static func requireOK(_ response: URLResponse?) throws {
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(status)"])
        }
    }

    /// URLSession deletes `temporary` when the completion handler returns, so the file is moved here.
    private static func finish(_ temporary: URL?, _ response: URLResponse?, _ error: Error?,
                               into file: URL) throws {
        if let error { throw error }
        try requireOK(response)
        guard let temporary else { throw URLError(.cannotCreateFile) }
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: temporary, to: file)
    }

    /// The running task and its progress observation. Cancellation can arrive before the task exists, so it is
    /// remembered and applied when the task starts.
    private final class Transfer: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionDownloadTask?
        private var observation: NSKeyValueObservation?
        private var cancelled = false

        func start(_ task: URLSessionDownloadTask, progress: Progress?) {
            lock.lock()
            defer { lock.unlock() }
            self.task = task
            observation = progress.map { report in
                task.observe(\.countOfBytesReceived) { task, _ in report(task.countOfBytesReceived) }
            }
            if cancelled { task.cancel() } else { task.resume() }
        }

        func cancel() {
            lock.lock()
            defer { lock.unlock() }
            cancelled = true
            task?.cancel()
        }
    }
}
