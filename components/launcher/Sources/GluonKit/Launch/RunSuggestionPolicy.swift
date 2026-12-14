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
        /// Automatic D3D12 detection routed the game to D3DMetal. The `arm64` runtime has no D3D12 backend, so this
        /// also keeps the policy from suggesting it for such a game.
        case d3d12Routed(reason: String)
    }

    /// What the launcher knew when it started the game.
    struct Launch {
        /// The game's state as the run starts it, with the Direct3D generations it ran on.
        var game: GameState
        var otherCauses: [OtherCause]
        /// The runtime the run used and the rule that chose it.
        var variant: WineVariant
        var source: VariantResolver.Source
        var macOS: OperatingSystemVersion
    }

    /// The suggestion to record, or nil. Nothing is suggested when the run did not fail early, when `otherCauses`
    /// explains the failure, or while a suggestion waits for an answer. Then, in order:
    /// - the game's lower Direct3D path, when it has one, does not run on it and the user did not decline it;
    /// - the other runtime, when the run's runtime was not the user's word (an environment variable or the choice for
    ///   the game: they already tried what they asked for), this macOS runs it, the user did not decline it, and
    ///   the game's Direct3D generations are known. Both runtimes route Direct3D 9 to 11; Direct3D 12, which `arm64`
    ///   lacks, is either a routed game (an other cause) or names none of the generations, so the last rule keeps it
    ///   out.
    static func suggestion(for launch: Launch, after run: Run) -> RunSuggestion? {
        let game = launch.game
        guard run.failedEarly, launch.otherCauses.isEmpty, game.pendingSuggestion == nil else { return nil }
        if game.hasLowerPath, !game.useLowerDirectX, let lower = game.lower,
           !game.dismissedSuggestions.contains(.lowerDirectX(lower)) {
            return .lowerDirectX(lower)
        }
        guard !launch.source.isUsersWord, !game.directX.isEmpty else { return nil }
        return WineVariant.allCases.lazy
            .filter { $0 != launch.variant && $0.isSupported(on: launch.macOS) }
            .map(RunSuggestion.variant)
            .first { !game.dismissedSuggestions.contains($0) }
    }
}
