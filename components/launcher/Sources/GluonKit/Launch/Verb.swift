/// The verbs Steam passes to the compatibility tool: `gluon <verb> <program> [args...]`, and `runprogram`, which only
/// Gluon.app uses (`ProgramRun`).
enum Verb: String {
    case waitForExitAndRun = "waitforexitandrun"
    case run
    case runInPrefix = "runinprefix"
    case getCompatPath = "getcompatpath"
    case getNativePath = "getnativepath"
    /// Opens a program of the game's Windows (a Start menu shortcut or an executable, as a host path) the way
    /// Windows' Start menu does, on the runtime, variant and settings of the game, until it has ended.
    case runProgram = "runprogram"

    /// Path-translation queries: Gluon has no path mapping, so the argument is echoed back.
    var isPathQuery: Bool { self == .getCompatPath || self == .getNativePath }

    /// Holds the shared runtime lock until the run ends and writes its own log: the game, and the program Gluon.app
    /// opens.
    var logsAndLocksRuntime: Bool { isGameStart || self == .runProgram }

    /// Steam starting the game itself, the one run Gluon describes, gives the game's switches and announces its tips
    /// for; `run` also starts installers and tools.
    var isGameStart: Bool { self == .waitForExitAndRun }
}
