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
        /// What the run required of its runtime (`D3D12Routing`), whichever runtime it ran on. A fact of its own
        /// rather than an `OtherCause`: it explains no failure by itself, it narrows which remedy could fix one.
        var requirement = RuntimeRequirement.none
        /// The runtime the run used and the rule that chose it.
        var variant: WineVariant
        var source: VariantResolver.Source
        var macOS: OperatingSystemVersion
    }

    /// The suggestion to record, or nil. Nothing is suggested when the run did not fail early, when `otherCauses`
    /// explains the failure, or while a suggestion waits for an answer. Then, in order:
    /// - the game's lower Direct3D path, when it has one, does not run on it and the user did not decline it; not for
    ///   a run whose launch arguments ask for Direct3D 12 (`direct3D12`), which the launcher routed for it itself. A game
    ///   set to D3DMetal by its quirk or the user keeps the offer;
    /// - the other runtime, when the run's runtime was not the user's word (an environment variable or the choice for
    ///   the game: they already tried what they asked for), the game's Direct3D generations are known, and that
    ///   runtime runs on this macOS, satisfies what the game requires (`WineVariant.runs`) and was not declined.
    static func suggestion(for launch: Launch, after run: Run) -> RunSuggestion? {
        let game = launch.game
        guard run.failedEarly, launch.otherCauses.isEmpty, game.pendingSuggestion == nil else { return nil }
        if launch.requirement != .direct3D12, game.hasLowerPath, !game.useLowerDirectX, let lower = game.lower,
           !game.dismissedSuggestions.contains(.lowerDirectX(lower)) {
            return .lowerDirectX(lower)
        }
        guard !launch.source.isUsersWord, !game.directX.isEmpty else { return nil }
        return WineVariant.allCases.lazy
            .filter { $0 != launch.variant && $0.runs(requiring: launch.requirement, on: launch.macOS) }
            .map(RunSuggestion.variant)
            .first { !game.dismissedSuggestions.contains($0) }
    }
}
