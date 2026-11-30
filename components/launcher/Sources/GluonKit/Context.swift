import Foundation

public func writeStderr(_ s: String) { FileHandle.standardError.write(Data(s.utf8)) }
public func writeStdout(_ s: String) { FileHandle.standardOutput.write(Data(s.utf8)) }

/// Everything the launcher reads from the process: the runtime root, the environment, the login name, the
/// variant and the GPTK location (Python's module-level ROOT / LIB / GPTK / VARIANT / getpass).
public struct Context {
    public var root: String
    public var env: [String: String]
    public var variant: String
    public var gptk: String
    public var login: String
    public var homeOverride: String?

    public var lib: String { FS.join(root, "lib") }

    /// os.path.expanduser("~") for the process: $HOME (trailing slashes stripped), else the passwd entry.
    public var home: String {
        if let h = homeOverride { return h.rstrip("/") }
        if let h = env["HOME"] { return h.rstrip("/") }
        if let pw = getpwuid(getuid()), let d = pw.pointee.pw_dir { return String(cString: d).rstrip("/") }
        return ""
    }
    public func expand(_ rel: String) -> String { home + "/" + rel }

    public init(root: String, env: [String: String], variant: String? = nil, gptk: String? = nil, login: String? = nil,
                homeOverride: String? = nil) {
        self.root = root
        self.env = env
        self.homeOverride = homeOverride
        self.variant = ""
        self.gptk = ""
        self.login = ""
        self.variant = variant ?? Context.wineVariant(root)
        self.login = login ?? Context.getUser(env)
        self.gptk = gptk ?? gptkDir()
    }

    /// share/gluon/variant: "cx" (CodeWeavers base, also the default) or "upstream".
    public static func wineVariant(_ root: String) -> String {
        guard let b = FS.readBytes(FS.join(root, "share", "gluon", "variant")) else { return "cx" }
        let s = (String(bytes: b, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "cx" : s
    }

    /// getpass.getuser(): LOGNAME, USER, LNAME, USERNAME, then the passwd entry.
    public static func getUser(_ env: [String: String]) -> String {
        for k in ["LOGNAME", "USER", "LNAME", "USERNAME"] { if let v = env[k], !v.isEmpty { return v } }
        if let pw = getpwuid(getuid()), let n = pw.pointee.pw_name { return String(cString: n) }
        return ""
    }

    /// Where the user's own Game Porting Toolkit lives: $GLUON_GPTK_DIR, else lib/gptk inside the tree, else
    /// ~/Library/Application Support/gluon/gptk. Falls back to lib/gptk (possibly absent).
    public func gptkDir() -> String {
        let cands = [env["GLUON_GPTK_DIR"] ?? "", FS.join(lib, "gptk"), expand("Library/Application Support/gluon/gptk")]
        for c in cands where !c.isEmpty && FS.isDir(c) { return c }
        return FS.join(lib, "gptk")
    }

    /// The SteamAppId / SteamGameId of the environment ("" when neither is set to something non-empty).
    public static func appId(_ env: [String: String]) -> String {
        if let a = env["SteamAppId"], !a.isEmpty { return a }
        if let a = env["SteamGameId"], !a.isEmpty { return a }
        return ""
    }
}

/// Side effects of the launcher. With dryRun, mutations are only recorded in `actions` (GLUON_DRY_RUN=1).
public final class Ops {
    public let dryRun: Bool
    public private(set) var actions: [String] = []
    public var stderr: (String) -> Void
    public var wineRunner: ([String], [String: String], Bool) -> Int32

    public init(dryRun: Bool = false, stderr: @escaping (String) -> Void = writeStderr,
                wineRunner: @escaping ([String], [String: String], Bool) -> Int32 = { Spawn.run($0, env: $1, quiet: $2) }) {
        self.dryRun = dryRun
        self.stderr = stderr
        self.wineRunner = wineRunner
    }

    public func note(_ s: String) { actions.append(s) }

    public func makedirs(_ p: String) throws {
        if dryRun { if !FS.isDir(p) { actions.append("mkdir -p \(p)") }; return }
        try FS.makedirs(p)
    }
    public func mkdir(_ p: String) throws { if dryRun { actions.append("mkdir \(p)") } else { try FS.mkdir(p) } }
    public func move(_ s: String, _ d: String) throws { if dryRun { actions.append("mv \(s) \(d)") } else { try FS.move(s, d) } }
    public func unlink(_ p: String) throws { if dryRun { actions.append("unlink \(p)") } else { try FS.unlink(p) } }
    public func rename(_ s: String, _ d: String) throws { if dryRun { actions.append("rename \(s) \(d)") } else { try FS.rename(s, d) } }
    public func symlink(_ target: String, _ path: String) throws {
        if dryRun { actions.append("symlink \(path) -> \(target)") } else { try FS.symlink(target, path) }
    }
    public func rmdir(_ p: String) throws { if dryRun { actions.append("rmdir \(p)") } else { try FS.rmdir(p) } }
    public func copy2(_ s: String, _ d: String) throws { if dryRun { actions.append("copy \(s) \(d)") } else { try FS.copy2(s, d) } }

    /// Timestamp used in profile backup directory names.
    public func stamp() -> String {
        if dryRun { return "STAMP" }
        var t = time(nil)
        var tmv = tm()
        localtime_r(&t, &tmv)
        var buf = [CChar](repeating: 0, count: 32)
        strftime(&buf, buf.count, "%Y%m%d-%H%M%S", &tmv)
        return String(cString: buf)
    }

    /// Runs a wine command for prefix setup (wineboot / reg add). quiet = stdout and stderr discarded.
    @discardableResult
    public func wine(_ cmd: [String], env: [String: String], quiet: Bool = false) -> Int32 {
        if dryRun { actions.append("exec " + cmd.joined(separator: " ")); return 0 }
        return wineRunner(cmd, env, quiet)
    }
}

public enum Spawn {
    /// subprocess.call: waits; returns the exit status, or -signal when the child was killed by a signal.
    public static func run(_ cmd: [String], env: [String: String], quiet: Bool = false, stdout: FileHandle? = nil,
                           cwd: String? = nil) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: cmd[0])
        p.arguments = Array(cmd.dropFirst())
        p.environment = env
        if let cwd = cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        if quiet {
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
        } else if let out = stdout {
            p.standardOutput = out
            p.standardError = out
        }
        do { try p.run() } catch {
            writeStderr("gluon: cannot run \(cmd[0]): \(error)\n")
            return 127
        }
        p.waitUntilExit()
        return p.terminationReason == .uncaughtSignal ? -p.terminationStatus : p.terminationStatus
    }
}
