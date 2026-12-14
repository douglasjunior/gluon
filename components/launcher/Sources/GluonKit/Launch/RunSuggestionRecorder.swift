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
        var needsD3D12 = false
        var logPath: String
    }

    /// `ctx` names the runtime the run used and the rule that chose it.
    static func afterRun(_ start: Start, elapsed: TimeInterval, status: Int32, ctx: Context, ops: Ops) {
        // The tail is Latin-1 because that never fails, even when it starts inside a multi-byte character, and the
        // markers are ASCII.
        let tail = FileSystem.readTail(start.logPath, limit: logTailBytes).flatMap {
            String(bytes: $0, encoding: .isoLatin1)
        }
        let launch = RunSuggestionPolicy.Launch(game: start.game, otherCauses: start.otherCauses,
                                                needsD3D12: start.needsD3D12, variant: ctx.variant,
                                                source: ctx.variantSource, macOS: ops.macOS)
        let run = RunSuggestionPolicy.Run(elapsed: elapsed, status: status, logTail: tail ?? "")
        guard let suggestion = RunSuggestionPolicy.suggestion(for: launch, after: run) else { return }
        // The app may have saved its own fields during the run, so only the launcher's field is changed.
        let appId = Context.appId(ctx.env)
        var current = GameState.load(appSupport: ctx.appSupportDir, appId: appId)
        current.pendingSuggestion = suggestion
        do {
            try current.save(appSupport: ctx.appSupportDir, appId: appId, ops: ops)
        } catch {
            ops.notice("gluon: cannot save the suggestion \(suggestion.token): \(error)\n")
            return
        }
        ops.notice("gluon: the game closed early; suggesting \(suggestion.token) in Gluon.app\n")
        ops.openGluonApp(background: true)
    }
}
