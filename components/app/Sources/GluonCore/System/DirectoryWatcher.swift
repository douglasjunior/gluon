import Foundation

/// Calls `onChange` on the main queue whenever a file in a folder is added, removed or replaced. Writers that replace a
/// file atomically (the launcher's game files) change the folder itself, which is what the watch sees. The folder is
/// created when it is missing, so there is always something to watch. The watch ends when the watcher is released.
public final class DirectoryWatcher {
    private let source: DispatchSourceFileSystemObject

    /// Nil when the folder can be neither created nor opened.
    public init?(directory: URL, onChange: @escaping @MainActor () -> Void) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let descriptor = open(directory.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                                                           eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { onChange() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    deinit { source.cancel() }
}
