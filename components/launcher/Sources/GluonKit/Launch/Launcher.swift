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
        let status = context(verb, args).map { launch(verb, args: args, ctx: $0, ops: ops) } ?? 1
        // Whatever stopped `runprogram`, Gluon.app is told the program did not open.
        return verb == .runProgram && status != 0 ? ProgramRun.failureStatus : status
    }

    /// The context on the runtime `VariantResolver` chose, or nil, after saying why, when that runtime cannot run.
    /// What the game requires of its runtime is decided first, since it takes part in the choice; for the game itself
    /// it is also recorded, which is how Gluon.app knows it.
    private static func context(verb: Verb, args: [String], env: [String: String], ops: Ops) -> Context? {
        let appSupport = Context.appSupportDir(env: env)
        let appId = Context.appId(env)
        let routed = routingArguments(verb: verb, args: args, appSupport: appSupport, appId: appId)
        let routing = D3D12Routing.decide(env: env, args: routed, cacheDir: Context.cacheDir(env: env), ops: ops)
        if verb.isGameStart {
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

    /// What `D3D12Routing` reads: the program Steam starts. A program Gluon.app opens in the game's Windows says nothing
    /// about the game (a launcher built on a web engine can look like a Direct3D 12 title), and the game's runtime,
    /// backends and prefix files must stay the game's, so it is the program the game last ran that decides.
    private static func routingArguments(verb: Verb, args: [String], appSupport: String, appId: String) -> [String] {
        guard verb == .runProgram else { return args }
        let exe = GameState.load(appSupport: appSupport, appId: appId).exe
        return exe.isEmpty ? [] : [exe]
    }

    // MARK: Launch

    /// Everything decided before Wine starts: the program Steam asked for (or its replacement), what Gluon knows
    /// about the game, the environment, and a prefix that is ready.
    private struct Prepared {
        var wine: [String]
        var args: [String]
        /// The folder the program runs from when Gluon chose it, for a program it replaced; nil leaves the launcher's.
        var workingDirectory: String?
        var env: [String: String]
        /// The game as this run starts it; nil unless this is the game itself and Gluon can describe it.
        var game: GameState?
        /// The launcher knows a reason besides DirectX why this run may fail (`RunSuggestionPolicy`).
        var otherCauses: [RunSuggestionPolicy.OtherCause]
        /// What the game requires of its runtime (`D3D12Routing`).
        var requirement: RuntimeRequirement
    }

    private static func launch(_ verb: Verb, args: [String], ctx: Context, ops: Ops) -> Int32 {
        if verb.logsAndLocksRuntime && !ops.dryRun { return launchLogged(verb, args: args, ctx: ctx, ops: ops) }
        do {
            announceTips(verb, ctx: ctx, ops: ops)
            let prepared = try prepare(verb, args: args, ctx: ctx, ops: ops)
            guard verb.logsAndLocksRuntime else {
                return runDirect(prepared.wine + prepared.args, env: prepared.env,
                                 cwd: prepared.workingDirectory, ctx: ctx, ops: ops)
            }
            try ops.createDirectories(ctx.appSupportDir)
            var dryRun = DryRunReport(ctx: ctx, env: prepared.env, cmd: command(verb, prepared, ctx: ctx),
                                      actions: ops.actions)
            dryRun.cwd = prepared.workingDirectory
            dryRun.log = logPath(verb, ctx: ctx)
            return report(dryRun)
        } catch {
            ops.fatal("gluon: \(error)\n")
            return 1
        }
    }

    /// `waitforexitandrun` and `runprogram` for real: the log opens before anything else, so that every notice of this
    /// launch lands in it ahead of the program's output. The runtime stays locked against Gluon.app's updates until
    /// the program ends.
    private static func launchLogged(_ verb: Verb, args: [String], ctx: Context, ops: Ops) -> Int32 {
        let path = logPath(verb, ctx: ctx)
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
                         + "\(verb == .runProgram ? "program" : "game") again when it has finished\n")
            return 1
        } catch {
            // A runtime Gluon cannot write to (a read-only development build) cannot be updated either.
            logged.notice("gluon: the runtime is not locked against updates: \(error)\n")
            lock = nil
        }
        defer { withExtendedLifetime(lock) {} }
        do {
            announceTips(verb, ctx: ctx, ops: logged)
            let prepared = try prepare(verb, args: args, ctx: ctx, ops: logged)
            if verb == .runProgram { return runProgramLogged(prepared, log: log, ctx: ctx, ops: logged) }
            return runLogged(prepared, log: log, logPath: path, ctx: ctx, ops: logged)
        } catch {
            logged.fatal("gluon: \(error)\n")
            return 1
        }
    }

    /// The game's tips, when this is the game starting; before the prefix is set up, which takes a while the first
    /// time.
    private static func announceTips(_ verb: Verb, ctx: Context, ops: Ops) {
        guard verb.isGameStart else { return }
        TipAnnouncement.announce(env: ctx.env, appSupport: ctx.appSupportDir, ops: ops)
    }

    /// What Wine is to run for `args`, Steam's program and its arguments: the program or what replaces it, then the
    /// game's own switches.
    private static func program(_ verb: Verb, args: [String], ctx: Context,
                                ops: Ops) -> (args: [String], workingDirectory: String?) {
        var program = replacement(verb, args: args, ctx: ctx, ops: ops) ?? (args, nil)
        program.args += quirkArguments(verb, args: program.args, ctx: ctx, ops: ops)
        return program
    }

    private static func replacement(_ verb: Verb, args: [String], ctx: Context,
                                    ops: Ops) -> (args: [String], workingDirectory: String?)? {
        // A program of the game's Windows is no game: the quirk that replaces the game's launcher must not replace it.
        if verb == .runProgram { return nil }
        let quirk = Quirks.replaceExe(env: ctx.env, args: args, ops: ops)
        // Steam's install script evaluator, which macOS Steam does not ship (ADR 0072).
        if verb == .run, let evaluator = InstallScriptEvaluator.replacement(args: quirk?.args ?? args,
                                                                           appSupport: ctx.appSupportDir, ops: ops) {
            return (evaluator.args, evaluator.cwd)
        }
        return quirk.map { ($0.args, $0.cwd) }
    }

    /// The game's own switches, from its quirk; a program of its Windows and the other verbs get none.
    private static func quirkArguments(_ verb: Verb, args: [String], ctx: Context, ops: Ops) -> [String] {
        guard verb.isGameStart else { return [] }
        let extra = Quirks.extraArguments(for: Context.appId(ctx.env), args: args, env: ctx.env)
        if !extra.isEmpty { ops.notice("gluon: quirk arguments \(extra.joined(separator: " "))\n") }
        return extra
    }

    private static func prepare(_ verb: Verb, args: [String], ctx: Context, ops: Ops) throws -> Prepared {
        let (args, workingDirectory) = program(verb, args: args, ctx: ctx, ops: ops)
        // Only the game itself is described.
        let game = verb.isGameStart ? describe(program: args.first, ctx: ctx, ops: ops) : nil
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
        if verb == .runProgram { env = ProgramRun.programEnvironment(env) }
        return Prepared(wine: wine, args: args, workingDirectory: workingDirectory, env: env, game: game,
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
    private static func runDirect(_ cmd: [String], env: [String: String], cwd: String?, ctx: Context,
                                  ops: Ops) -> Int32 {
        if ops.dryRun {
            var dryRun = DryRunReport(ctx: ctx, env: env, cmd: cmd, actions: ops.actions)
            dryRun.cwd = cwd
            return report(dryRun)
        }
        return Spawn.run(cmd, env: env, cwd: cwd)
    }

    /// The game's log (GLUON_LOG_FILE moves it), or the program's: a program never writes into the game's log.
    private static func logPath(_ verb: Verb, ctx: Context) -> String {
        if verb == .runProgram { return ProgramRun.logPath(appSupport: ctx.appSupportDir) }
        return ctx.env.nonEmpty(EnvKey.logFile) ?? FileSystem.join(ctx.appSupportDir, lastRunLogName)
    }

    /// Creates last-run.log (truncating the previous run's) and its folder.
    private static func openLog(_ path: String, ctx: Context, ops: Ops) throws -> FileHandle {
        try ops.createDirectories(ctx.appSupportDir)
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o666)
        if fd < 0 { throw OSErr.errno(errno, path) }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    private static func command(_ verb: Verb, _ prepared: Prepared, ctx: Context) -> [String] {
        verb == .runProgram ? WineCommand.start(wine: prepared.wine, args: prepared.args)
                            : gameCommand(prepared, ctx: ctx)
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
                               cwd: prepared.workingDirectory)
        if let game = prepared.game {
            let start = RunSuggestionRecorder.Start(game: game, otherCauses: prepared.otherCauses,
                                                   requirement: prepared.requirement, logPath: logPath)
            RunSuggestionRecorder.afterRun(start, elapsed: ProcessInfo.processInfo.systemUptime - started,
                                         status: status, ctx: ctx, ops: ops)
        }
        return status
    }

    /// `runprogram`: Wine's shell starts the program, then the launcher stays (with the runtime locked) until the
    /// prefix's wineserver ends. `start.exe /wait` would not do: it waits for a process it created itself, and Wine's
    /// shell hands a shortcut to the shortcut handler, which starts the target without returning its process. The
    /// server outlives its last program by a few seconds and also waits for what the program started, such as a game
    /// its launcher opened. Only a start that failed ends with an error (`ProgramRun.failureStatus`): once the program
    /// has started, a wait that fails is a notice.
    private static func runProgramLogged(_ prepared: Prepared, log: FileHandle, ctx: Context, ops: Ops) -> Int32 {
        let started = Spawn.run(WineCommand.start(wine: prepared.wine, args: prepared.args), env: prepared.env,
                                stdout: log)
        guard started == 0 else { return started }
        let wait = WineCommand.waitForServer(root: ctx.root, env: prepared.env, translation: ctx.variant.translation)
        let waited = Spawn.run(wait, env: prepared.env, stdout: log)
        if waited != 0 { ops.notice("gluon: waiting for the program's end failed with status \(waited)\n") }
        return 0
    }

    private static func report(_ dryRun: DryRunReport) -> Int32 {
        writeStdout(dryRun.text)
        return 0
    }
}
