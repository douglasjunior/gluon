import Foundation

/// Entry point logic of the `gluon` executable (Steam runs `<tool dir>/gluon <verb> <program> [args...]`).
public enum Launcher {
    private static let lastRunLogName = "last-run.log"

    /// Resolves the runtime root from the executable's own path (symlinks resolved), like realpath of the executable
    /// path.
    public static func runtimeRoot(executable: String) -> String { FileSystem.dirname(FileSystem.realpath(executable)) }

    /// Runs one verb and returns the process exit code.
    public static func main(argv: [String], ctx: Context, ops: Ops) -> Int32 {
        guard argv.count >= 2 else {
            ops.stderr(launcherUsage + "\n")
            return 2
        }
        let args = Array(argv.dropFirst(2))
        guard let verb = Verb(rawValue: argv[1]) else {
            ops.stderr("gluon: unknown verb \(argv[1])\n")
            return 2
        }
        if verb.isPathQuery {
            writeStdout((args.first ?? "") + "\n")
            return 0
        }
        return launch(verb, args: args, ctx: ctx, ops: ops)
    }

    // MARK: Launch

    private static func launch(_ verb: Verb, args originalArgs: [String], ctx: Context, ops: Ops) -> Int32 {
        // The log opens before anything else so that every notice of this launch lands in it, ahead of the game's
        // output. A dry run opens nothing and only reports the log's path.
        let log: FileHandle?
        if verb == .waitForExitAndRun && !ops.dryRun {
            do {
                log = try openLog(ctx: ctx, ops: ops)
                ops.redirectNotices(to: log!)
            } catch {
                ops.stderr("gluon: \(error)\n")
                return 1
            }
        } else {
            log = nil
        }
        let replaced = Quirks.replaceExe(env: ctx.env, args: originalArgs, stderr: ops.stderr)
        let args = replaced?.args ?? originalArgs
        // Only the game itself (waitforexitandrun) is described; `run` also starts installers and tools.
        let game = verb == .waitForExitAndRun ? LowerDirectX.prepare(ctx: ctx, env: ctx.env, args: args, ops: ops) : nil
        let built = EnvBuilder.build(ctx: ctx, env: ctx.env, args: args, hiding: game?.hidden, ops: ops)
        let env = built.env
        let wine = WineCommand.wine(root: ctx.root, env: env, arch: ctx.env.nonEmpty(EnvKey.arch))
        do {
            if let prefix = env.nonEmpty(EnvKey.winePrefix) {
                try PrefixSetup.prepare(
                    PrefixSetup.Request(ctx: ctx, env: env, wine: wine, prefix: prefix, backends: built.backends),
                    ops: ops
                )
            }
            if verb == .waitForExitAndRun {
                return try runLogged(LaunchSpec(wine: wine, args: args, replacedExeFolder: replaced?.cwd, env: env,
                                                described: game != nil),
                                     log: log, ctx: ctx, ops: ops)
            }
            return runDirect(wine + args, env: env, ops: ops)
        } catch {
            ops.stderr("gluon: \(error)\n")
            return 1
        }
    }

    /// `run` / `runinprefix`: Wine inherits the launcher's output.
    private static func runDirect(_ cmd: [String], env: [String: String], ops: Ops) -> Int32 {
        if ops.dryRun { return report(env: env, cmd: cmd, cwd: nil, log: nil, ops: ops) }
        return Spawn.run(cmd, env: env)
    }

    private struct LaunchSpec {
        let wine: [String]
        let args: [String]
        /// Set when a quirk replaced the program; the replacement runs from its own folder.
        let replacedExeFolder: String?
        let env: [String: String]
        /// `GameState` describes this game, so a failed run may lead to an offer of its lower DirectX path.
        let described: Bool
    }

    private static func logPath(ctx: Context) -> String {
        ctx.env.nonEmpty(EnvKey.logFile) ?? FileSystem.join(ctx.appSupportDir, lastRunLogName)
    }

    /// Creates last-run.log (truncating the previous run's) and its folder.
    private static func openLog(ctx: Context, ops: Ops) throws -> FileHandle {
        try ops.createDirectories(ctx.appSupportDir)
        let path = logPath(ctx: ctx)
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o666)
        if fd < 0 { throw OSErr.errno(errno, path) }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    /// `waitforexitandrun`: the game goes through the bridge (when shipped) and its output follows the launcher's
    /// notices in `log`. `log` is nil only in a dry run.
    private static func runLogged(_ spec: LaunchSpec, log: FileHandle?, ctx: Context, ops: Ops) throws -> Int32 {
        let bridge = FileSystem.join(ctx.lib, "wine", "x86_64-windows", "gluon_bridge.exe")
        let cmd = WineCommand.bridged(
            wine: spec.wine,
            bridge: FileSystem.exists(bridge) ? bridge : nil,
            args: spec.args
        )
        let logPath = logPath(ctx: ctx)
        guard let log = log else {
            try ops.createDirectories(ctx.appSupportDir)
            return report(env: spec.env, cmd: cmd, cwd: spec.replacedExeFolder, log: logPath, ops: ops)
        }
        let started = ProcessInfo.processInfo.systemUptime
        let status = Spawn.run(cmd, env: spec.env, stdout: log, cwd: spec.replacedExeFolder)
        if spec.described {
            let tail = FileSystem.readTail(logPath, limit: FailedRunSuggestion.logTailBytes) ?? []
            // Latin-1 never fails, even when the tail starts inside a multi-byte character; the markers are ASCII.
            let run = FailedRunSuggestion.Run(elapsed: ProcessInfo.processInfo.systemUptime - started, status: status,
                                              logTail: String(bytes: tail, encoding: .isoLatin1) ?? "")
            FailedRunSuggestion.offer(after: run, appId: Context.appId(spec.env), ctx: ctx, ops: ops)
        }
        return status
    }

    private static func report(env: [String: String], cmd: [String], cwd: String?, log: String?, ops: Ops) -> Int32 {
        writeStdout(DryRunReport.render(env: env, cmd: cmd, cwd: cwd, log: log, actions: ops.actions))
        return 0
    }
}
