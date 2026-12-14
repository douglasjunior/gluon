import Foundation

/// Which remedy to suggest when a game closes right after starting (ADR 0048, ADR 0057). Pure: the effects are in
/// `RunSuggestionRecorder`. One suggestion at a time, the cheaper remedy first: the lower Direct3D path keeps the
/// game's prefix, the other runtime moves it.
enum RunSuggestionPolicy {
    /// A run shorter than this counts as "closed at start-up", so a crash during play never triggers a suggestion.
    static let earlyExitSeconds: TimeInterval = 30

    /// Lines Wine prints when the game's process dies from a fault.
    static let crashMarkers = ["Unhandled page fault", "Unhandled exception"]

    struct Run {
        var elapsed: TimeInterval
        var status: Int32
        var logTail: String

        var failed: Bool { status != 0 || RunSuggestionPolicy.crashMarkers.contains { logTail.contains($0) } }

        /// The game ended at start-up with an error.
        var failedEarly: Bool { elapsed < RunSuggestionPolicy.earlyExitSeconds && failed }
    }

    /// A reason the launcher itself knows for a failure that neither remedy would fix, so none is suggested.
    enum OtherCause: Equatable {
        /// A file of Valve's legacycompat set could not be placed (`Steam.dll` in the game's Steam library, or a
        /// steamclient DLL in the prefix), so a game with Steam DRM may stop at it.
        case legacyCompatNotPlaced
    }

    /// What the launcher knew when it started the game.
    struct Launch {
        /// The game's state as the run starts it, with the Direct3D generations it ran on.
        var game: GameState
        var otherCauses: [OtherCause]
        /// `D3D12Routing` took the run for a Direct3D 12 one, whichever runtime it ran on. A fact of its own rather
        /// than an `OtherCause`: it explains no failure by itself, it narrows which runtime could fix one. On `arm64`
        /// the run fell back to wined3d because D3DMetal is unavailable there, and that is what the other runtime
        /// answers.
        var needsD3D12: Bool = false
        /// The runtime the run used and the rule that chose it.
        var variant: WineVariant
        var source: VariantResolver.Source
        var macOS: OperatingSystemVersion
    }

    /// The suggestion to record, or nil. Nothing is suggested when the run did not fail early, when `otherCauses`
    /// explains the failure, or while a suggestion waits for an answer. Then, in order:
    /// - the game's lower Direct3D path, when it has one, does not run on it and the user did not decline it (not for
    ///   a Direct3D 12 run, which has no lower path to try);
    /// - the other runtime, when the run's runtime was not the user's word (an environment variable or the choice for
    ///   the game: they already tried what they asked for), this macOS runs it and the user did not decline it. A
    ///   Direct3D 12 run (`needsD3D12`) is offered only a runtime with a D3D12 backend, which `arm64` is not, so a
    ///   routed game on `cx` gets nothing. Any other game needs its Direct3D generations known, since both runtimes
    ///   route Direct3D 9 to 11.
    static func suggestion(for launch: Launch, after run: Run) -> RunSuggestion? {
        let game = launch.game
        guard run.failedEarly, launch.otherCauses.isEmpty, game.pendingSuggestion == nil else { return nil }
        if !launch.needsD3D12, game.hasLowerPath, !game.useLowerDirectX, let lower = game.lower,
           !game.dismissedSuggestions.contains(.lowerDirectX(lower)) {
            return .lowerDirectX(lower)
        }
        guard !launch.source.isUsersWord, launch.needsD3D12 || !game.directX.isEmpty else { return nil }
        return WineVariant.allCases.lazy
            .filter { $0 != launch.variant && $0.isSupported(on: launch.macOS) }
            .filter { !launch.needsD3D12 || $0.supportsD3DMetal }
            .map(RunSuggestion.variant)
            .first { !game.dismissedSuggestions.contains($0) }
    }
}
