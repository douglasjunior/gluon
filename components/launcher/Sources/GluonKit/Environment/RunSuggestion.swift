/// A remedy Gluon.app offers after a game closed early: the one the launcher decided on (`RunSuggestionPolicy`), kept in
/// `GameState` until the user answers (ADR 0048, ADR 0057).
public enum RunSuggestion: Hashable, Codable {
    /// Start the game on this lower Direct3D generation.
    case lowerDirectX(DirectXVersion)
    /// Run the game on this runtime.
    case variant(WineVariant)

    private static let lowerDirectXPrefix = "lowerDirectX:"
    private static let variantPrefix = "variant:"

    /// The suggestion as `games/<appid>.json` writes it, such as `lowerDirectX:11` or `variant:arm64`. One string keeps
    /// the file readable and lets a set of answers be stored sorted.
    public var token: String {
        switch self {
        case .lowerDirectX(let version): return Self.lowerDirectXPrefix + String(version.rawValue)
        case .variant(let variant): return Self.variantPrefix + variant.rawValue
        }
    }

    /// The suggestion a `token` names, or nil for text that names none (a damaged file, a newer Gluon's remedy).
    public init?(token: String) {
        if token.hasPrefix(Self.lowerDirectXPrefix),
           let number = Int(token.dropFirst(Self.lowerDirectXPrefix.count)),
           let version = DirectXVersion(rawValue: number) {
            self = .lowerDirectX(version)
        } else if token.hasPrefix(Self.variantPrefix),
                  let variant = WineVariant(rawValue: String(token.dropFirst(Self.variantPrefix.count))) {
            self = .variant(variant)
        } else {
            return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let token = try decoder.singleValueContainer().decode(String.self)
        guard let suggestion = RunSuggestion(token: token) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "not a run suggestion: \(token)"))
        }
        self = suggestion
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(token)
    }
}
