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

    /// Writes its own log: the game, and the program Gluon.app opens.
    var keepsLog: Bool { isGameStart || self == .runProgram }

    /// Steam starting the game itself, the one run Gluon describes, gives the game's switches and announces its tips
    /// for; `run` also starts installers and tools.
    var isGameStart: Bool { self == .waitForExitAndRun }

    /// May make another variant's prefix the active one, or a new one (`PrefixSlots`). A program of the game's Windows
    /// runs in the prefix the game left, and never renames it under the game.
    var switchesPrefix: Bool { self != .runProgram }

    /// What the verb starts, as a message to the user calls it.
    var subject: String { self == .runProgram ? "program" : "game" }

    /// The launcher's exit status for a launch that ended with `status`: whatever stopped `runprogram`, Gluon.app is
    /// told the program did not open.
    func exitStatus(_ status: Int32) -> Int32 {
        self == .runProgram && status != 0 ? ProgramRun.failureStatus : status
    }
}
