import Foundation

/// What Gluon keeps about one game, saved as `games/<appid>.json` in Gluon's app-support folder. The launcher writes
/// what it detects and records a suggestion after a failed run; Gluon.app writes the user's choice. Unlike the scan
/// caches under `~/Library/Caches/gluon`, the choice and the dismissal are preferences and must survive a cache wipe.
/// This type is the only reader and writer of those files (`GameState+Files.swift`).
public struct GameState: Codable, Equatable {

    /// The Direct3D generations the game's executable names (ascending), and the executable they were read from.
    public var directX: [DirectXVersion] = []
    public var exe = ""
    public var exeMtime = 0.0
    /// The user asked for the game's lower Direct3D path (`lower`).
    public var useLowerDirectX = false
    /// The last run looked like a failure on the higher path: Gluon.app should offer the lower one.
    public var suggestionPending = false
    /// The user declined the offer; it is not made again.
    public var suggestionDismissed = false
    /// The runtime the user chose for this game in Gluon.app; nil follows the quirk and the default (ADR 0057).
    public var variant: WineVariant?
    /// The launcher stopped because this variant's runtime is not installed: Gluon.app should offer its download.
    public var pendingRuntime: WineVariant?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case directX, exe, exeMtime, useLowerDirectX, suggestionPending, suggestionDismissed, variant, pendingRuntime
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
        suggestionPending = value(.suggestionPending, defaults.suggestionPending)
        suggestionDismissed = value(.suggestionDismissed, defaults.suggestionDismissed)
        variant = value(.variant, defaults.variant)
        pendingRuntime = value(.pendingRuntime, defaults.pendingRuntime)
    }

    // MARK: Derived

    /// The game ships more than one Direct3D generation, so it can run on a lower one.
    public var hasLowerPath: Bool { directX.count > 1 }

    /// The generation the game runs on by default.
    public var preferred: DirectXVersion? { directX.last }

    /// The generation it falls back to when the preferred one is hidden.
    public var lower: DirectXVersion? { directX.dropLast().last }

    /// The user's choice of the lower path; making it ends any pending offer.
    public mutating func chooseLowerDirectX(_ on: Bool) {
        useLowerDirectX = on
        suggestionPending = false
    }

    /// "Not now": the offer is withdrawn and not made again.
    public mutating func dismissOffer() {
        suggestionPending = false
        suggestionDismissed = true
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
