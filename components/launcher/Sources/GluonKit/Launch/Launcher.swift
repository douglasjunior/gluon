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
            ops.notice(launcherUsage + "\n")
            return 2
        }
        let args = Array(argv.dropFirst(2))
        guard let verb = Verb(rawValue: argv[1]) else {
            ops.notice("gluon: unknown verb \(argv[1])\n")
            return 2
        }
        if verb.isPathQuery {
            writeStdout((args.first ?? "") + "\n")
            return 0
        }
        return launch(verb, args: args, ctx: ctx, ops: ops)
    }

    // MARK: Launch

    /// Everything decided before Wine starts: the program Steam asked for (or its replacement), what Gluon knows
    /// about the game, the environment, and a prefix that is ready.
    private struct Prepared {
        var wine: [String]
        var args: [String]
        /// Set when a quirk replaced the program; the replacement runs from its own folder.
        var replacedExeFolder: String?
        var env: [String: String]
        /// The game as this run starts it; nil unless this is the game itself and Gluon can describe it.
        var game: GameState?
        /// The launcher knows a reason besides DirectX why this run may fail (`FailedRunSuggestion`).
        var otherCauses: [FailedRunSuggestion.OtherCause]
    }

    private static func launch(_ verb: Verb, args: [String], ctx: Context, ops: Ops) -> Int32 {
        if verb == .waitForExitAndRun && !ops.dryRun { return launchLogged(args: args, ctx: ctx, ops: ops) }
        do {
            let prepared = try prepare(verb, args: args, ctx: ctx, ops: ops)
            guard verb == .waitForExitAndRun else {
                return runDirect(prepared.wine + prepared.args, env: prepared.env, ops: ops)
            }
            try ops.createDirectories(ctx.appSupportDir)
            return report(env: prepared.env, cmd: gameCommand(prepared, ctx: ctx), cwd: prepared.replacedExeFolder,
                          log: logPath(ctx: ctx), ops: ops)
        } catch {
            ops.fatal("gluon: \(error)\n")
            return 1
        }
    }

    /// `waitforexitandrun` for real: the log opens before anything else, so that every notice of this launch lands in
    /// it ahead of the game's output.
    private static func launchLogged(args: [String], ctx: Context, ops: Ops) -> Int32 {
        let path = logPath(ctx: ctx)
        let log: FileHandle
        do {
            log = try openLog(path, ctx: ctx, ops: ops)
        } catch {
            ops.fatal("gluon: \(error)\n")
            return 1
        }
        let logged = ops.logging(to: log)
        do {
            let prepared = try prepare(.waitForExitAndRun, args: args, ctx: ctx, ops: logged)
            return runLogged(prepared, log: log, logPath: path, ctx: ctx, ops: logged)
        } catch {
            logged.fatal("gluon: \(error)\n")
            return 1
        }
    }

    private static func prepare(_ verb: Verb, args originalArgs: [String], ctx: Context, ops: Ops) throws -> Prepared {
        let replaced = Quirks.replaceExe(env: ctx.env, args: originalArgs, ops: ops)
        let args = replaced?.args ?? originalArgs
        // Only the game itself (waitforexitandrun) is described; `run` also starts installers and tools.
        let game = verb == .waitForExitAndRun ? describe(program: args.first, ctx: ctx, ops: ops) : nil
        let built = EnvBuilder.build(ctx: ctx, env: ctx.env, args: args, hiding: game?.hidden, ops: ops)
        var env = built.env
        let wine = WineCommand.wine(root: ctx.root, env: env,
                                    arch: ctx.env.nonEmpty(EnvKey.arch) ?? (ctx.variant == .arm64 ? "fex" : nil))
        var otherCauses: [FailedRunSuggestion.OtherCause] = []
        if case .routed(let reason) = built.routing { otherCauses.append(.d3d12Routed(reason: reason)) }
        if let prefix = env.nonEmpty(EnvKey.winePrefix) {
            let outcome = try PrefixSetup.prepare(
                PrefixSetup.Request(ctx: ctx, env: env, wine: wine, prefix: prefix, backends: built.backends),
                ops: ops
            )
            if outcome.legacyCompatFailed { otherCauses.append(.legacyCompatNotPlaced) }
            env.merge(outcome.activeProcessDlls.environment) { _, decided in decided }
        }
        return Prepared(wine: wine, args: args, replacedExeFolder: replaced?.cwd, env: env, game: game,
                        otherCauses: otherCauses)
    }

    /// The game's saved state with its Direct3D generations up to date, or nil when quirks are off (they also switch
    /// off everything else Gluon decides per game) or `program` is not a game on disk.
    private static func describe(program: String?, ctx: Context, ops: Ops) -> GameState? {
        guard let program, !Quirks.isDisabled(env: ctx.env) else { return nil }
        return GameState.refreshed(appSupport: ctx.appSupportDir, appId: Context.appId(ctx.env), program: program,
                                   ops: ops)
    }

    /// `run` / `runinprefix`: Wine inherits the launcher's output.
    private static func runDirect(_ cmd: [String], env: [String: String], ops: Ops) -> Int32 {
        if ops.dryRun { return report(env: env, cmd: cmd, cwd: nil, log: nil, ops: ops) }
        return Spawn.run(cmd, env: env)
    }

    private static func logPath(ctx: Context) -> String {
        ctx.env.nonEmpty(EnvKey.logFile) ?? FileSystem.join(ctx.appSupportDir, lastRunLogName)
    }

    /// Creates last-run.log (truncating the previous run's) and its folder.
    private static func openLog(_ path: String, ctx: Context, ops: Ops) throws -> FileHandle {
        try ops.createDirectories(ctx.appSupportDir)
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o666)
        if fd < 0 { throw OSErr.errno(errno, path) }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    /// The game goes through the bridge when the runtime ships it.
    private static func gameCommand(_ prepared: Prepared, ctx: Context) -> [String] {
        let bridge = ["aarch64-windows", "x86_64-windows"]
            .map { FileSystem.join(ctx.lib, "wine", $0, "gluon_bridge.exe") }
            .first { FileSystem.exists($0) }
        return WineCommand.bridged(wine: prepared.wine, bridge: bridge, args: prepared.args)
    }

    /// `waitforexitandrun`: the game's output follows the launcher's notices in `log`.
    private static func runLogged(_ prepared: Prepared, log: FileHandle, logPath: String, ctx: Context,
                                  ops: Ops) -> Int32 {
        let started = ProcessInfo.processInfo.systemUptime
        let status = Spawn.run(gameCommand(prepared, ctx: ctx), env: prepared.env, stdout: log,
                               cwd: prepared.replacedExeFolder)
        if let game = prepared.game {
            let start = FailedRunSuggestion.Start(game: game, otherCauses: prepared.otherCauses, logPath: logPath)
            FailedRunSuggestion.afterRun(start, elapsed: ProcessInfo.processInfo.systemUptime - started,
                                         status: status, ctx: ctx, ops: ops)
        }
        return status
    }

    private static func report(env: [String: String], cmd: [String], cwd: String?, log: String?, ops: Ops) -> Int32 {
        writeStdout(DryRunReport.render(env: env, cmd: cmd, cwd: cwd, log: log, actions: ops.actions))
        return 0
    }
}
