import Foundation

/// After a game that ships a lower Direct3D path closes early, Gluon.app is asked to offer that path (ADR 0048). The
/// decision (`shouldSuggest`) is a pure function; `afterRun` reads the log, records the offer and starts the app.
enum FailedRunSuggestion {
    /// A run shorter than this counts as "closed at start-up", so a crash during play never triggers an offer.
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

    /// A reason the launcher itself knows for a failure that has nothing to do with DirectX, so the lower path would
    /// not help.
    enum OtherCause: Equatable {
        /// A file of Valve's legacycompat set could not be placed (`Steam.dll` in the game's Steam library, or a
        /// steamclient DLL in the prefix), so a game with Steam DRM may stop at it.
        case legacyCompatNotPlaced
        /// Automatic D3D12 detection routed the game to D3DMetal.
        case d3d12Routed(reason: String)
    }

    /// Whether to record an offer of the lower path: the game has one, ran on the preferred one, was neither switched
    /// nor dismissed (nor already offered), nothing in `otherCauses` explains the failure, and this run failed early.
    static func shouldSuggest(_ game: GameState, otherCauses: [OtherCause], after run: Run) -> Bool {
        game.hasLowerPath && !game.useLowerDirectX && !game.suggestionDismissed && !game.suggestionPending
            && otherCauses.isEmpty && run.elapsed < earlyExitSeconds && run.failed
    }

    /// The Gluon.app that holds the runtime at `root` (the tool folder Steam runs is a link to
    /// `Gluon.app/Contents/Resources/runtime`), or nil for a runtime outside an app, such as a development build.
    static func gluonApp(runtimeRoot root: String) -> String? {
        guard root.hasSuffix(appSuffix) else { return nil }
        let app = String(root.dropLast(appSuffix.count))
        return app.hasSuffix(".app") ? app : nil
    }

    /// What the launcher knew when it started a game, and where the run's output goes.
    struct Start {
        /// The game's state as the run starts it, with the Direct3D generations it ran on.
        var game: GameState
        /// See `shouldSuggest`.
        var otherCauses: [OtherCause]
        var logPath: String
    }

    /// The end of a run: when it qualifies, records the offer in the game's file and opens Gluon.app so it can show
    /// it. The offer is a convenience, so nothing here throws or changes the game's exit status.
    static func afterRun(_ start: Start, elapsed: TimeInterval, status: Int32, ctx: Context, ops: Ops) {
        // The tail is Latin-1 because that never fails, even when it starts inside a multi-byte character, and the
        // markers are ASCII.
        let tail = FileSystem.readTail(start.logPath, limit: logTailBytes).flatMap {
            String(bytes: $0, encoding: .isoLatin1)
        }
        let run = Run(elapsed: elapsed, status: status, logTail: tail ?? "")
        guard shouldSuggest(start.game, otherCauses: start.otherCauses, after: run),
              let lower = start.game.lower else { return }
        // The app may have saved its own fields during the run, so only the launcher's field is changed.
        let appId = Context.appId(ctx.env)
        var current = GameState.load(appSupport: ctx.appSupportDir, appId: appId)
        current.suggestionPending = true
        do {
            try current.save(appSupport: ctx.appSupportDir, appId: appId, ops: ops)
        } catch {
            ops.notice("gluon: cannot save the DirectX \(lower.rawValue) suggestion: \(error)\n")
            return
        }
        ops.notice("gluon: the game closed early; offering DirectX \(lower.rawValue) in Gluon.app\n")
        guard let app = gluonApp(runtimeRoot: ctx.root) else {
            ops.notice("gluon: this runtime is not inside Gluon.app, the offer waits until the app is opened\n")
            return
        }
        ops.openInBackground(app)
    }
}
