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
                                     ctx: ctx, ops: ops)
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

    /// `waitforexitandrun`: the game goes through the bridge (when shipped) and its output goes to last-run.log.
    private static func runLogged(_ spec: LaunchSpec, ctx: Context, ops: Ops) throws -> Int32 {
        let logDir = ctx.appSupportDir
        try ops.createDirectories(logDir)
        let bridge = FileSystem.join(ctx.lib, "wine", "x86_64-windows", "gluon_bridge.exe")
        let cmd = WineCommand.bridged(
            wine: spec.wine,
            bridge: FileSystem.exists(bridge) ? bridge : nil,
            args: spec.args
        )
        let logPath = ctx.env.nonEmpty(EnvKey.logFile) ?? FileSystem.join(logDir, lastRunLogName)
        if ops.dryRun { return report(env: spec.env, cmd: cmd, cwd: spec.replacedExeFolder, log: logPath, ops: ops) }

        let fd = open(logPath, O_WRONLY | O_CREAT | O_TRUNC, 0o666)
        if fd < 0 { throw OSErr.errno(errno, logPath) }
        let log = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        if spec.replacedExeFolder != nil { log.write(Data("gluon: exe_replace -> \(spec.args[0])\n".utf8)) }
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
