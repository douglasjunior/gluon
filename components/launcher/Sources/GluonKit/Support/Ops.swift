import Foundation

/// The launcher's side-effect gateway: filesystem mutations, Wine invocations and opening Gluon.app.
/// With `dryRun` nothing is executed; each mutation is only recorded in `actions` (GLUON_DRY_RUN=1).
public final class Ops {
    typealias CommandRunner = (_ cmd: [String], _ env: [String: String], _ quiet: Bool) -> Int32

    let dryRun: Bool
    private(set) var actions: [String] = []
    /// Where the launcher's own notices go: its stderr, or the run's log once `redirectNotices(to:)` is called.
    private(set) var stderr: (String) -> Void
    private let runner: CommandRunner

    public convenience init(dryRun: Bool = false) {
        self.init(dryRun: dryRun, stderr: writeStderr)
    }

    init(dryRun: Bool = false, stderr: @escaping (String) -> Void,
         runner: @escaping CommandRunner = { Spawn.run($0, env: $1, quiet: $2) }) {
        self.dryRun = dryRun
        self.stderr = stderr
        self.runner = runner
    }

    /// Sends every notice from now on to `log` instead of stderr, so the log opens with the launcher's own decisions
    /// and the program's output follows. Take `stderr` after this call, not before.
    func redirectNotices(to log: FileHandle) {
        stderr = { log.write(Data($0.utf8)) }
    }

    /// Records an action that has no filesystem helper of its own (dry run only).
    func note(_ action: String) { actions.append(action) }

    // MARK: Filesystem

    func createDirectories(_ path: String) throws {
        if dryRun {
            if !FileSystem.isDir(path) { actions.append("mkdir -p \(path)") }
            return
        }
        try FileSystem.createDirectories(path)
    }

    func mkdir(_ path: String) throws { try perform("mkdir \(path)") { try FileSystem.mkdir(path) } }
    func move(_ src: String, _ dst: String) throws { try perform("mv \(src) \(dst)") { try FileSystem.move(src, dst) } }
    func unlink(_ path: String) throws { try perform("unlink \(path)") { try FileSystem.unlink(path) } }
    func rename(_ src: String, _ dst: String) throws {
        try perform("rename \(src) \(dst)") { try FileSystem.rename(src, dst) }
    }
    func rmdir(_ path: String) throws { try perform("rmdir \(path)") { try FileSystem.rmdir(path) } }
    func copyFile(_ src: String, _ dst: String) throws {
        try perform("copy \(src) \(dst)") { try FileSystem.copyFile(src, dst) }
    }
    func writeFile(_ path: String, _ text: String) throws {
        try perform("write \(path)") { try FileSystem.writeText(text, to: path) }
    }
    func symlink(_ target: String, _ path: String) throws {
        try perform("symlink \(path) -> \(target)") { try FileSystem.symlink(target, path) }
    }

    private func perform(_ description: String, _ action: () throws -> Void) throws {
        if dryRun { actions.append(description) } else { try action() }
    }

    /// Timestamp used in profile backup directory names.
    func stamp() -> String { dryRun ? "STAMP" : Ops.currentStamp() }

    /// Local time as YYYYMMDD-HHMMSS.
    static func currentStamp() -> String {
        var now = time(nil)
        var local = tm()
        localtime_r(&now, &local)
        var buffer = [CChar](repeating: 0, count: 32)
        strftime(&buffer, buffer.count, "%Y%m%d-%H%M%S", &local)
        return String(cString: buffer)
    }

    // MARK: Wine

    /// Runs a wine command for prefix setup (wineboot / reg add). quiet = stdout and stderr discarded.
    @discardableResult
    func wine(_ cmd: [String], env: [String: String], quiet: Bool = false) -> Int32 {
        if dryRun {
            actions.append("exec " + cmd.joined(separator: " "))
            return 0
        }
        return runner(cmd, env, quiet)
    }

    // MARK: Gluon.app

    private static let open = "/usr/bin/open"

    /// Starts Gluon.app (or tells it to look again when it runs) without taking the focus from the game's window.
    func openInBackground(_ app: String) {
        let cmd = [Ops.open, "-g", app]
        if dryRun {
            actions.append("exec " + cmd.joined(separator: " "))
        } else {
            _ = runner(cmd, [:], true)
        }
    }
}
