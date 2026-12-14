import Foundation

/// Entry point logic of the `gluon` executable (Steam runs `<tool dir>/gluon <verb> <program> [args...]`).
public enum Launcher {
    private static let lastRunLogName = "last-run.log"

    /// Runs one verb and returns the process exit code. The runtime comes from `VariantResolver`, not from where the
    /// executable is: Steam runs the launcher from the tool folder, and the runtimes are installed beside it.
    public static func main(argv: [String], env: [String: String], ops: Ops) -> Int32 {
        run(argv: argv, ops: ops) { context(verb: $0, args: $1, env: env, ops: ops) }
    }

    /// `main` on a context made by the caller.
    static func main(argv: [String], ctx: Context, ops: Ops) -> Int32 {
        run(argv: argv, ops: ops) { _, _ in ctx }
    }

    /// Verbs that only answer a query need no runtime, so `context` runs only for a launch.
    private static func run(argv: [String], ops: Ops, context: (Verb, [String]) -> Context?) -> Int32 {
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
        guard let ctx = context(verb, args) else { return 1 }
        return launch(verb, args: args, ctx: ctx, ops: ops)
    }

    /// The context on the runtime `VariantResolver` chose, or nil, after saying why, when that runtime cannot run.
    /// What the game requires of its runtime is decided first, since it takes part in the choice; for the game itself
    /// it is also recorded, which is how Gluon.app knows it.
    private static func context(verb: Verb, args: [String], env: [String: String], ops: Ops) -> Context? {
        let appSupport = Context.appSupportDir(env: env)
        let appId = Context.appId(env)
        let routing = D3D12Routing.decide(env: env, args: args, cacheDir: Context.cacheDir(env: env), ops: ops)
        if verb == .waitForExitAndRun {
            GameState.update(appSupport: appSupport, appId: appId, ops: ops) { $0.requirement = routing.requirement }
        }
        let resolution: VariantResolver.Resolution
        do {
            resolution = try VariantResolver.resolve(env: env, appSupport: appSupport,
                                                     requirement: routing.requirement, ops: ops)
        } catch {
            ops.fatal("gluon: \(error)\n")
            return nil
        }
        guard resolution.isInstalled else {
            PendingRuntime.stop(resolution, appSupport: appSupport, appId: appId, ops: ops)
            return nil
        }
        PendingRuntime.clear(appSupport: appSupport, appId: appId, ops: ops)
        return Context(resolution: resolution, env: env, routing: routing)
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
        /// The launcher knows a reason besides DirectX why this run may fail (`RunSuggestionPolicy`).
        var otherCauses: [RunSuggestionPolicy.OtherCause]
        /// What the game requires of its runtime (`D3D12Routing`).
        var requirement: RuntimeRequirement
    }

    private static func launch(_ verb: Verb, args: [String], ctx: Context, ops: Ops) -> Int32 {
        if verb == .waitForExitAndRun && !ops.dryRun { return launchLogged(args: args, ctx: ctx, ops: ops) }
        do {
            let prepared = try prepare(verb, args: args, ctx: ctx, ops: ops)
            guard verb == .waitForExitAndRun else {
                return runDirect(prepared.wine + prepared.args, env: prepared.env, ctx: ctx, ops: ops)
            }
            try ops.createDirectories(ctx.appSupportDir)
            var dryRun = DryRunReport(ctx: ctx, env: prepared.env, cmd: gameCommand(prepared, ctx: ctx),
                                      actions: ops.actions)
            dryRun.cwd = prepared.replacedExeFolder
            dryRun.log = logPath(ctx: ctx)
            return report(dryRun)
        } catch {
            ops.fatal("gluon: \(error)\n")
            return 1
        }
    }

    /// `waitforexitandrun` for real: the log opens before anything else, so that every notice of this launch lands in
    /// it ahead of the game's output. The runtime stays locked against Gluon.app's updates until the game ends.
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
        let lock: RuntimeLock?
        do {
            lock = try RuntimeLock(runtime: ctx.root, mode: .shared)
        } catch RuntimeLock.Failure.busy {
            logged.fatal("gluon: Gluon.app is installing or removing the \(ctx.variant.rawValue) runtime; start the "
                         + "game again when it has finished\n")
            return 1
        } catch {
            // A runtime Gluon cannot write to (a read-only development build) cannot be updated either.
            logged.notice("gluon: the runtime is not locked against updates: \(error)\n")
            lock = nil
        }
        defer { withExtendedLifetime(lock) {} }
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
        let built = EnvBuilder.build(ctx: ctx, env: ctx.env, hiding: game?.hidden, ops: ops)
        var env = built.env
        let wine = WineCommand.wine(root: ctx.root, env: env, translation: ctx.variant.translation)
        var otherCauses: [RunSuggestionPolicy.OtherCause] = []
        if let prefix = env.nonEmpty(EnvKey.winePrefix) {
            let outcome = try PrefixSetup.prepare(
                PrefixSetup.Request(ctx: ctx, env: env, wine: wine, prefix: prefix, backends: built.backends),
                ops: ops
            )
            if outcome.legacyCompatFailed { otherCauses.append(.legacyCompatNotPlaced) }
            env.merge(outcome.activeProcessDlls.environment) { _, decided in decided }
        }
        return Prepared(wine: wine, args: args, replacedExeFolder: replaced?.cwd, env: env, game: game,
                        otherCauses: otherCauses, requirement: ctx.routing.requirement)
    }

    /// The game's saved state with its Direct3D generations up to date, or nil when quirks are off (they also switch
    /// off everything else Gluon decides per game) or `program` is not a game on disk.
    private static func describe(program: String?, ctx: Context, ops: Ops) -> GameState? {
        guard let program, !Quirks.isDisabled(env: ctx.env) else { return nil }
        return GameState.refreshed(appSupport: ctx.appSupportDir, appId: Context.appId(ctx.env), program: program,
                                   ops: ops)
    }

    /// `run` / `runinprefix`: Wine inherits the launcher's output.
    private static func runDirect(_ cmd: [String], env: [String: String], ctx: Context, ops: Ops) -> Int32 {
        if ops.dryRun { return report(DryRunReport(ctx: ctx, env: env, cmd: cmd, actions: ops.actions)) }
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
        WineCommand.bridged(wine: prepared.wine, bridge: bridge(ctx: ctx), args: prepared.args)
    }

    /// `gluon_bridge.exe` among the runtime's 64-bit PE files, or nil when the runtime has none.
    static func bridge(ctx: Context) -> String? {
        let bridge = FileSystem.join(ctx.lib, "wine", ctx.variant.windows64Folder, "gluon_bridge.exe")
        return FileSystem.exists(bridge) ? bridge : nil
    }

    /// `waitforexitandrun`: the game's output follows the launcher's notices in `log`.
    private static func runLogged(_ prepared: Prepared, log: FileHandle, logPath: String, ctx: Context,
                                  ops: Ops) -> Int32 {
        let started = ProcessInfo.processInfo.systemUptime
        let status = Spawn.run(gameCommand(prepared, ctx: ctx), env: prepared.env, stdout: log,
                               cwd: prepared.replacedExeFolder)
        if let game = prepared.game {
            let start = RunSuggestionRecorder.Start(game: game, otherCauses: prepared.otherCauses,
                                                   requirement: prepared.requirement, logPath: logPath)
            RunSuggestionRecorder.afterRun(start, elapsed: ProcessInfo.processInfo.systemUptime - started,
                                         status: status, ctx: ctx, ops: ops)
        }
        return status
    }

    private static func report(_ dryRun: DryRunReport) -> Int32 {
        writeStdout(dryRun.text)
        return 0
    }
}
