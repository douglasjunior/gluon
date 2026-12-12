import Foundation

/// What Gluon keeps about one game, saved as `games/<appid>.json` in Gluon's app-support folder. The launcher writes
/// what it detects and records a suggestion after a failed run; Gluon.app writes the user's choice. Unlike the scan
/// caches under `~/Library/Caches/gluon`, the choice and the dismissal are preferences and must survive a cache wipe.
public struct GameState: Codable, Equatable {
    public static let folderName = "games"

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

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case directX, exe, exeMtime, useLowerDirectX, suggestionPending, suggestionDismissed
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
    }

    // MARK: Derived

    /// The game ships more than one Direct3D generation, so it can run on a lower one.
    public var hasLowerPath: Bool { directX.count > 1 }

    /// The generation the game runs on by default.
    public var preferred: DirectXVersion? { directX.last }

    /// The generation it falls back to when the preferred one is hidden.
    public var lower: DirectXVersion? { directX.dropLast().last }

    /// The generation whose DLLs the launcher hides: the preferred one, when the user chose the lower path.
    var hidden: DirectXVersion? { useLowerDirectX && hasLowerPath ? preferred : nil }

    // MARK: Files

    /// Steam app ids are numbers; anything else would be a path component the launcher must not build.
    public static func isValid(appId: String) -> Bool {
        !appId.isEmpty && appId.allSatisfy { $0.isASCII && $0.isNumber }
    }

    public static func fileName(appId: String) -> String { appId + ".json" }

    /// The app id a file in the games folder belongs to, or nil for any other name.
    public static func appId(fileName: String) -> String? {
        guard fileName.hasSuffix(".json") else { return nil }
        let id = String(fileName.dropLast(".json".count))
        return isValid(appId: id) ? id : nil
    }

    static func path(appSupport: String, appId: String) -> String {
        FileSystem.join(appSupport, folderName, fileName(appId: appId))
    }

    /// The saved state of `appId`, or the defaults when there is none (or `appId` is not a Steam app id).
    static func load(appSupport: String, appId: String) -> GameState {
        guard isValid(appId: appId),
              let bytes = FileSystem.readBytes(path(appSupport: appSupport, appId: appId)) else { return GameState() }
        return decode(Data(bytes))
    }

    /// Saves the state through `ops`, so a dry run only reports it.
    func save(appSupport: String, appId: String, ops: Ops) throws {
        guard GameState.isValid(appId: appId), let text = String(data: try encoded(), encoding: .utf8) else { return }
        try ops.createDirectories(FileSystem.join(appSupport, GameState.folderName))
        try ops.writeFile(GameState.path(appSupport: appSupport, appId: appId), text)
    }

    // MARK: JSON, shared with Gluon.app

    public static func decode(_ data: Data) -> GameState {
        (try? JSONDecoder().decode(GameState.self, from: data)) ?? GameState()
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}
