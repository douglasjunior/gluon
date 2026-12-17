import Foundation

/// The advisory lock that keeps Gluon.app from replacing or removing a runtime while a game runs on it (ADR 0057). It
/// is a flock(2) lock on `fileName` inside the runtime folder: the launcher holds a shared lock for the whole run of a
/// game, and Gluon.app's install, update and removal take an exclusive one. Neither side waits: whoever finds the
/// other holding it refuses and says why. The lock lives as long as this object, and the kernel drops it when the
/// process ends, so a crash never leaves a runtime locked. The launcher and Gluon.app share this one definition.
public final class RuntimeLock {
    public static let fileName = ".gluon-in-use"

    /// How often a lock is retried when the folder was swapped while it was taken (`init`).
    private static let attempts = 3

    public enum Mode {
        /// A game runs on the runtime; any number of games may.
        case shared
        /// The runtime is being replaced or removed; nothing may run on it.
        case exclusive
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        /// The other side holds the lock on the runtime at this path.
        case busy(String)
        /// The lock file cannot be opened or locked; `code` is the errno.
        case unavailable(path: String, code: Int32)

        public var description: String {
            switch self {
            case .busy(let runtime): return "the runtime in \(runtime) is in use"
            case let .unavailable(path, code): return "cannot lock \(path): \(String(cString: strerror(code)))"
            }
        }
    }

    private let descriptor: Int32

    /// Takes the lock on the runtime folder at `runtime` without waiting. Throws `busy` when the other side holds it,
    /// `unavailable` when the folder is missing or its lock file cannot be created.
    public init(runtime: String, mode: Mode) throws {
        let path = FileSystem.join(runtime, Self.fileName)
        for _ in 0..<Self.attempts {
            let fd = open(path, O_RDONLY | O_CREAT | O_CLOEXEC, 0o644)
            guard fd >= 0 else { throw Failure.unavailable(path: path, code: errno) }
            if flock(fd, (mode == .shared ? LOCK_SH : LOCK_EX) | LOCK_NB) != 0 {
                let code = errno
                close(fd)
                throw code == EWOULDBLOCK ? Failure.busy(runtime) : Failure.unavailable(path: path, code: code)
            }
            // An install renames a new folder into place: the lock must be on the file the path names now, not on one
            // in the folder that was just replaced.
            if Self.names(path, fd) {
                descriptor = fd
                return
            }
            close(fd)
        }
        throw Failure.busy(runtime)
    }

    deinit { close(descriptor) }

    private static func names(_ path: String, _ fd: Int32) -> Bool {
        var open = stat(), named = stat()
        guard fstat(fd, &open) == 0, stat(path, &named) == 0 else { return false }
        return open.st_dev == named.st_dev && open.st_ino == named.st_ino
    }
}
