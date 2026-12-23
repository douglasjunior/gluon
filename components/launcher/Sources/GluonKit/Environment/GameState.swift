import Foundation

/// What Gluon keeps about one game, saved as `games/<appid>.json` in Gluon's app-support folder. The launcher writes
/// what it detects and records a suggestion after a failed run; Gluon.app writes the user's choices and answers. Unlike
/// the scan caches under `~/Library/Caches/gluon`, the choices and the declined suggestions are preferences and must
/// survive a cache wipe.
/// This type is the only reader and writer of those files (`GameState+Files.swift`).
public struct GameState: Codable, Equatable {

    /// The Direct3D generations the game's executable names (ascending), and the executable they were read from.
    public var directX: [DirectXVersion] = []
    public var exe = ""
    public var exeMtime = 0.0
    /// The user asked for the game's lower Direct3D path (`lower`).
    public var useLowerDirectX = false
    /// What the last run's early failure calls for: Gluon.app offers it and clears it once the user answers.
    public var pendingSuggestion: RunSuggestion?
    /// The suggestions the user declined; none is made again.
    public var dismissedSuggestions = Set<RunSuggestion>()
    /// The runtime the user chose for this game in Gluon.app; nil follows the quirk and the default (ADR 0057).
    public var variant: WineVariant?
    /// The launcher stopped because this runtime is not installed: Gluon.app should offer its download.
    public var pendingRuntime: RuntimeRequest?
    /// What the game's last start from Steam required of its runtime (`D3D12Routing`). That start is the only run that
    /// sees the game's command line and launch options, so Gluon.app and what runs beside the game go by what it
    /// recorded here and in the two fields below (`D3D12Routing.follow`, `VariantResolver.requirement`).
    public var requirement = RuntimeRequirement.none
    /// That start was routed to D3DMetal, on a runtime that has it, which a start can do while requiring nothing.
    /// Nil when no start has recorded it.
    public var usesD3DMetal: Bool?
    /// The runtime that start ran on, when the game's launch options chose it over what Gluon alone picks
    /// (`VariantResolver.launchOptionsVariant`), else nil.
    public var launchOptionsVariant: WineVariant?
    /// The ids of the game's tips (`GameTip`) the user has not dismissed, as the launcher found them at the game's last
    /// start: Gluon.app shows them and clears them when the user dismisses them.
    public var pendingTips: [String] = []
    /// The ids of the tips the user dismissed; a tip added later is shown again.
    public var dismissedTips = Set<String>()

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case directX, exe, exeMtime, useLowerDirectX, pendingSuggestion, dismissedSuggestions, variant, pendingRuntime,
             requirement, usesD3DMetal, launchOptionsVariant, pendingTips, dismissedTips
    }

    /// A missing key or a value of the wrong type keeps the default, so a damaged file changes nothing.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? values.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        let defaults = GameState()
        let numbers: [Int] = value(.directX, [])
        directX = Set(numbers.compactMap(DirectXVersion.init(rawValue:))).sorted()
        exe = value(.exe, defaults.exe)
        exeMtime = value(.exeMtime, defaults.exeMtime)
        useLowerDirectX = value(.useLowerDirectX, defaults.useLowerDirectX)
        // A suggestion that names no remedy is dropped alone, so one damaged entry never loses the others.
        pendingSuggestion = RunSuggestion(token: value(.pendingSuggestion, ""))
        let dismissed: [String] = value(.dismissedSuggestions, [])
        dismissedSuggestions = Set(dismissed.compactMap(RunSuggestion.init(token:)))
        variant = value(.variant, defaults.variant)
        pendingRuntime = value(.pendingRuntime, defaults.pendingRuntime)
        requirement = value(.requirement, defaults.requirement)
        usesD3DMetal = value(.usesD3DMetal, defaults.usesD3DMetal)
        launchOptionsVariant = value(.launchOptionsVariant, defaults.launchOptionsVariant)
        pendingTips = value(.pendingTips, defaults.pendingTips)
        let dismissedIds: [String] = value(.dismissedTips, [])
        dismissedTips = Set(dismissedIds)
    }

    /// Writes the dismissed sets sorted, so a file does not change when nothing did.
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(directX, forKey: .directX)
        try values.encode(exe, forKey: .exe)
        try values.encode(exeMtime, forKey: .exeMtime)
        try values.encode(useLowerDirectX, forKey: .useLowerDirectX)
        try values.encodeIfPresent(pendingSuggestion, forKey: .pendingSuggestion)
        try values.encode(dismissedSuggestions.map(\.token).sorted(), forKey: .dismissedSuggestions)
        try values.encodeIfPresent(variant, forKey: .variant)
        try values.encodeIfPresent(pendingRuntime, forKey: .pendingRuntime)
        try values.encode(requirement, forKey: .requirement)
        try values.encodeIfPresent(usesD3DMetal, forKey: .usesD3DMetal)
        try values.encodeIfPresent(launchOptionsVariant, forKey: .launchOptionsVariant)
        try values.encode(pendingTips, forKey: .pendingTips)
        try values.encode(dismissedTips.sorted(), forKey: .dismissedTips)
    }

    // MARK: Derived

    /// The game ships more than one Direct3D generation, so it can run on a lower one.
    public var hasLowerPath: Bool { directX.count > 1 }

    /// The generation the game runs on by default.
    public var preferred: DirectXVersion? { directX.last }

    /// The generation it falls back to when the preferred one is hidden.
    public var lower: DirectXVersion? { directX.dropLast().last }

    // MARK: Answers

    /// Takes the fields the launcher writes from `other` and keeps the rest, which are Gluon.app's.
    mutating func takeLauncherFields(from other: GameState) {
        directX = other.directX
        exe = other.exe
        exeMtime = other.exeMtime
        pendingSuggestion = other.pendingSuggestion
        pendingRuntime = other.pendingRuntime
        requirement = other.requirement
        usesD3DMetal = other.usesD3DMetal
        launchOptionsVariant = other.launchOptionsVariant
        pendingTips = other.pendingTips
    }

    /// The user's choice of the lower path; making it ends a pending suggestion of it.
    public mutating func chooseLowerDirectX(_ on: Bool) {
        useLowerDirectX = on
        if case .lowerDirectX? = pendingSuggestion { pendingSuggestion = nil }
    }

    /// The user's runtime for the game (nil follows the default); making it ends a pending suggestion of a runtime.
    public mutating func chooseVariant(_ variant: WineVariant?) {
        self.variant = variant
        if case .variant? = pendingSuggestion { pendingSuggestion = nil }
    }

    /// "Got it": the tips are not shown again, here or at the game's next start.
    public mutating func dismissTips(_ ids: [String]) {
        dismissedTips.formUnion(ids)
        pendingTips.removeAll { dismissedTips.contains($0) }
    }

    /// "Not now": the suggestion is withdrawn and not made again.
    public mutating func dismiss(_ suggestion: RunSuggestion) {
        dismissedSuggestions.insert(suggestion)
        pendingSuggestion = nil
    }

    /// The generation whose DLLs the launcher hides: the preferred one, when the user chose the lower path.
    var hidden: DirectXVersion? { useLowerDirectX && hasLowerPath ? preferred : nil }

    // MARK: JSON

    static func decode(_ data: Data) -> GameState {
        (try? JSONDecoder().decode(GameState.self, from: data)) ?? GameState()
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}
