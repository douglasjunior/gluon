import Foundation

/// After a game that ships a lower Direct3D path closes early with an error, Gluon.app is asked to offer that path
/// (ADR 0048). The decision is a pure function; `offer` is the part that touches the disk and starts the app.
enum FailedRunSuggestion {
    /// A run shorter than this counts as "closed at start-up". It is deliberately short, so a crash during play never
    /// triggers an offer; to be refined from measured start-up times of failing games.
    static let earlyExitSeconds: TimeInterval = 30

    /// Lines Wine prints when the game's process dies from a fault.
    static let crashMarkers = ["Unhandled page fault", "Unhandled exception"]

    /// How much of the end of `last-run.log` is searched for a crash line.
    static let logTailBytes = 64 << 10

    private static let appSuffix = "/Contents/Resources/runtime"

    struct Run {
        var elapsed: TimeInterval
        var status: Int32
        var logTail: String

        var failed: Bool { status != 0 || FailedRunSuggestion.crashMarkers.contains { logTail.contains($0) } }
    }

    /// Whether to record an offer of the lower path: the game has one, runs on the preferred one, was neither switched
    /// nor dismissed (nor already offered), and this run failed early.
    static func shouldSuggest(_ game: GameState, after run: Run) -> Bool {
        game.hasLowerPath && !game.useLowerDirectX && !game.suggestionDismissed && !game.suggestionPending
            && run.elapsed < earlyExitSeconds && run.failed
    }

    /// The Gluon.app that holds the runtime at `root` (the tool folder Steam runs is a link to
    /// `Gluon.app/Contents/Resources/runtime`), or nil for a runtime outside an app, such as a development build.
    static func gluonApp(runtimeRoot root: String) -> String? {
        guard root.hasSuffix(appSuffix) else { return nil }
        let app = String(root.dropLast(appSuffix.count))
        return app.hasSuffix(".app") ? app : nil
    }

    /// Records the offer in the game's state and opens Gluon.app so it can show it. Never throws: the offer is a
    /// convenience and the game's exit status is not affected by it.
    static func offer(after run: Run, appId: String, ctx: Context, ops: Ops) {
        let appSupport = ctx.appSupportDir
        var game = GameState.load(appSupport: appSupport, appId: appId)
        guard shouldSuggest(game, after: run), let lower = game.lower, let preferred = game.preferred else { return }
        game.suggestionPending = true
        do {
            try game.save(appSupport: appSupport, appId: appId, ops: ops)
        } catch {
            ops.stderr("gluon: cannot save the DirectX \(lower.rawValue) suggestion: \(error)\n")
            return
        }
        ops.stderr("gluon: the game closed early on Direct3D \(preferred.rawValue); "
                   + "offering Direct3D \(lower.rawValue) in Gluon.app\n")
        guard let app = gluonApp(runtimeRoot: ctx.root) else {
            ops.stderr("gluon: this runtime is not inside Gluon.app, the offer waits until the app is opened\n")
            return
        }
        ops.openInBackground(app)
    }
}
