import Foundation

/// The end of a run: when `RunSuggestionPolicy` finds a remedy, records it in the game's file and opens Gluon.app so it
/// can show it. The suggestion is a convenience, so nothing here throws or changes the game's exit status.
enum RunSuggestionRecorder {
    /// How much of the end of `last-run.log` is searched for a crash line.
    static let logTailBytes = 64 << 10

    /// What the launcher knew when it started a game, and where the run's output goes.
    struct Start {
        /// The game's state as the run starts it, with the Direct3D generations it ran on.
        var game: GameState
        var otherCauses: [RunSuggestionPolicy.OtherCause]
        var requirement = RuntimeRequirement.none
        var logPath: String
    }

    /// `ctx` names the runtime the run used and the rule that chose it. The policy runs on the game's file as it is
    /// after the run, since the user may have answered or changed a choice in Gluon.app meanwhile, with the Direct3D
    /// generations the run started with.
    static func afterRun(_ start: Start, elapsed: TimeInterval, status: Int32, ctx: Context, ops: Ops) {
        // The tail is Latin-1 because that never fails, even when it starts inside a multi-byte character, and the
        // markers are ASCII.
        let tail = FileSystem.readTail(start.logPath, limit: logTailBytes).flatMap {
            String(bytes: $0, encoding: .isoLatin1)
        }
        let run = RunSuggestionPolicy.Run(elapsed: elapsed, status: status, logTail: tail ?? "")
        var recorded: RunSuggestion?
        let saved = GameState.update(appSupport: ctx.appSupportDir, appId: Context.appId(ctx.env), ops: ops) { state in
            var game = state
            game.directX = start.game.directX
            let launch = RunSuggestionPolicy.Launch(game: game, otherCauses: start.otherCauses,
                                                    requirement: start.requirement, variant: ctx.variant,
                                                    source: ctx.variantSource, macOS: ops.macOS)
            recorded = RunSuggestionPolicy.suggestion(for: launch, after: run)
            if let recorded { state.pendingSuggestion = recorded }
        }
        guard let suggestion = recorded, saved else { return }
        ops.notice("gluon: the game closed early; suggesting \(suggestion.token) in Gluon.app\n")
        ops.openGluonApp(background: true)
    }
}
