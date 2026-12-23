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
        return verb.exitStatus(context(verb, args).map { launch(verb, args: args, ctx: $0, ops: ops) } ?? 1)
    }

    /// The context on the runtime `VariantResolver` chose, or nil, after saying why, when that runtime cannot run.
    /// What the game requires of its runtime is decided first, since it takes part in the choice; for the game itself
    /// it is also recorded, which is how Gluon.app knows it.
    private static func context(verb: Verb, args: [String], env: [String: String], ops: Ops) -> Context? {
        let appSupport = Context.appSupportDir(env: env)
        let appId = Context.appId(env)
        // The id names the program's log, and without one there is no game whose Windows to open.
        if verb == .runProgram && !GameState.isValid(appId: appId) {
            ops.fatal("gluon: runprogram needs the game's Steam app id in \(EnvKey.steamAppId)\n")
            return nil
        }
        let routing = route(verb: verb, args: args, env: env, ops: ops)
        if verb.isGameStart {
            GameState.update(appSupport: appSupport, appId: appId, ops: ops) {
                $0.requirement = routing.requirement
                $0.usesD3DMetal = routing.usesD3DMetal
                $0.launchOptionsVariant = nil
            }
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
        if verb.isGameStart {
            recordLaunchOptionsVariant(resolution, appSupport: appSupport, appId: appId, ops: ops)
        }
        return Context(resolution: resolution, env: env, routing: routing)
    }

    /// The game is routed on its own command line. What runs beside it for the game, a program Gluon.app opens in its
    /// Windows and Steam's install script evaluator, says nothing about it (a launcher built on a web engine can look
    /// like a Direct3D 12 title) and has to reach the game's runtime, backends and prefix, so it follows what the
    /// game's last start recorded.
    private static func route(verb: Verb, args: [String], env: [String: String], ops: Ops) -> D3D12Routing.Outcome {
        let isEvaluator = verb == .run && args.first.map(InstallScriptEvaluator.isEvaluator) == true
        guard verb == .runProgram || isEvaluator else {
            return D3D12Routing.decide(env: env, args: args, cacheDir: Context.cacheDir(env: env), ops: ops)
        }
        let game = GameState.load(appSupport: Context.appSupportDir(env: env), appId: Context.appId(env))
        return D3D12Routing.follow(game, env: env)
    }

    /// Completes the record of the game's start with the runtime its launch options put it on, which Gluon.app cannot
    /// see.
    private static func recordLaunchOptionsVariant(_ resolution: VariantResolver.Resolution, appSupport: String,
                                                   appId: String, ops: Ops) {
        let chosen = VariantResolver.launchOptionsVariant(
            resolution, appId: appId, game: GameState.load(appSupport: appSupport, appId: appId),
            settings: GluonSettings.load(appSupport: appSupport), macOS: ops.macOS)
        GameState.update(appSupport: appSupport, appId: appId, ops: ops) { $0.launchOptionsVariant = chosen }
    }

    // MARK: Launch

    /// Everything decided before Wine starts: the command for the program Steam asked for (or its replacement), what
    /// Gluon knows about the game, the environment, and a prefix that is ready.
    private struct Prepared {
        /// What Wine is run with, the dry run's report and the real run alike.
        var command: [String]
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

    /// Gluon.app is installing or removing the runtime this launch needs.
    private struct RuntimeBeingReplaced: Error, CustomStringConvertible {
        let variant: WineVariant
        let subject: String

        var description: String {
            "Gluon.app is installing or removing the \(variant.rawValue) runtime; start the \(subject) again when it "
                + "has finished"
        }
    }

    /// A dry run starts nothing, so it takes no lock and writes no log. A real run of a verb that keeps a log opens it
    /// before anything else, so that every notice of this launch lands in it ahead of the program's output; every real
    /// run keeps the runtime locked against Gluon.app's updates while Wine runs.
    private static func launch(_ verb: Verb, args: [String], ctx: Context, ops: Ops) -> Int32 {
        var ops = ops
        do {
            var log: FileHandle?
            var lock: RuntimeLock?
            if !ops.dryRun {
                if verb.keepsLog {
                    let handle = try openLog(logPath(verb, ctx: ctx), ctx: ctx, ops: ops)
                    ops = ops.logging(to: handle)
                    log = handle
                }
                lock = try lockRuntime(verb, ctx: ctx, ops: ops)
            }
            defer { withExtendedLifetime(lock) {} }
            announceTips(verb, ctx: ctx, ops: ops)
            let prepared = try prepare(verb, args: args, ctx: ctx, ops: ops)
            if ops.dryRun { return try dryRun(verb, prepared, ctx: ctx, ops: ops) }
            // `run` / `runinprefix`: Wine inherits the launcher's output.
            guard let log else { return Spawn.run(prepared.command, env: prepared.env, cwd: prepared.workingDirectory) }
            if verb == .runProgram { return runProgramLogged(prepared, log: log, ctx: ctx, ops: ops) }
            return runLogged(prepared, log: log, logPath: logPath(verb, ctx: ctx), ctx: ctx, ops: ops)
        } catch {
            ops.fatal("gluon: \(error)\n")
            return 1
        }
    }

    /// The shared lock that keeps Gluon.app from replacing or removing the runtime, or nil, with a notice, for a runtime
    /// Gluon cannot write to (a read-only development build), which cannot be updated either.
    private static func lockRuntime(_ verb: Verb, ctx: Context, ops: Ops) throws -> RuntimeLock? {
        do {
            return try RuntimeLock(runtime: ctx.root, mode: .shared)
        } catch RuntimeLock.Failure.busy {
            throw RuntimeBeingReplaced(variant: ctx.variant, subject: verb.subject)
        } catch {
            ops.notice("gluon: the runtime is not locked against updates: \(error)\n")
            return nil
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
                PrefixSetup.Request(ctx: ctx, env: env, wine: wine, prefix: prefix, backends: built.backends,
                                    switchesPrefix: verb.switchesPrefix),
                ops: ops
            )
            if outcome.legacyCompatFailed { otherCauses.append(.legacyCompatNotPlaced) }
            env.merge(outcome.activeProcessDlls.environment) { _, decided in decided }
        } else if !verb.switchesPrefix {
            // Without the game's prefix Wine would make one of its own.
            throw PrefixSlots.Failure.notActive(ctx.variant)
        }
        if verb == .runProgram { env = ProgramRun.programEnvironment(env) }
        return Prepared(command: command(verb, wine: wine, args: args, ctx: ctx), workingDirectory: workingDirectory,
                        env: env, game: game, otherCauses: otherCauses, requirement: ctx.routing.requirement)
    }

    /// The game's saved state with its Direct3D generations up to date, or nil when quirks are off (they also switch
    /// off everything else Gluon decides per game) or `program` is not a game on disk.
    private static func describe(program: String?, ctx: Context, ops: Ops) -> GameState? {
        guard let program, !Quirks.isDisabled(env: ctx.env) else { return nil }
        return GameState.refreshed(appSupport: ctx.appSupportDir, appId: Context.appId(ctx.env), program: program,
                                   ops: ops)
    }

    private static func dryRun(_ verb: Verb, _ prepared: Prepared, ctx: Context, ops: Ops) throws -> Int32 {
        if verb.keepsLog { try ops.createDirectories(ctx.appSupportDir) }
        var report = DryRunReport(ctx: ctx, env: prepared.env, cmd: prepared.command, actions: ops.actions)
        report.cwd = prepared.workingDirectory
        if verb.keepsLog { report.log = logPath(verb, ctx: ctx) }
        writeStdout(report.text)
        return 0
    }

    /// The game's log (GLUON_LOG_FILE moves it), or the program's: a program never writes into the game's log.
    private static func logPath(_ verb: Verb, ctx: Context) -> String {
        if verb == .runProgram {
            return ProgramRun.logPath(appSupport: ctx.appSupportDir, appId: Context.appId(ctx.env))
        }
        return ctx.env.nonEmpty(EnvKey.logFile) ?? FileSystem.join(ctx.appSupportDir, lastRunLogName)
    }

    /// Creates the run's log (truncating the previous run's) and its folder.
    private static func openLog(_ path: String, ctx: Context, ops: Ops) throws -> FileHandle {
        try ops.createDirectories(ctx.appSupportDir)
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o666)
        if fd < 0 { throw OSErr.errno(errno, path) }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    /// The game goes through the bridge when the runtime ships it; a program is opened by Wine's shell.
    private static func command(_ verb: Verb, wine: [String], args: [String], ctx: Context) -> [String] {
        switch verb {
        case .waitForExitAndRun: return WineCommand.bridged(wine: wine, bridge: bridge(ctx: ctx), args: args)
        case .runProgram: return WineCommand.start(wine: wine, args: args)
        case .run, .runInPrefix, .getCompatPath, .getNativePath: return wine + args
        }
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
        let status = Spawn.run(prepared.command, env: prepared.env, stdout: log,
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
        let started = Spawn.run(prepared.command, env: prepared.env, stdout: log)
        guard started == 0 else { return started }
        let wait = WineCommand.waitForServer(root: ctx.root, env: prepared.env, translation: ctx.variant.translation)
        let waited = Spawn.run(wait, env: prepared.env, stdout: log)
        if waited != 0 { ops.notice("gluon: waiting for the program's end failed with status \(waited)\n") }
        return 0
    }
}
