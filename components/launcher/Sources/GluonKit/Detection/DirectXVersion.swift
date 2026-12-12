/// A Direct3D generation a game can run on. A game that ships more than one chooses among them when it starts.
public enum DirectXVersion: Int, Codable, Comparable, CaseIterable {
    case d3d9 = 9
    case d3d10 = 10
    case d3d11 = 11

    public static func < (lhs: DirectXVersion, rhs: DirectXVersion) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The DLLs (without `.dll`) the game loads for this generation. They are what detection looks for in the
    /// executable and what the launcher hides to make the game fall back to the generation below: a game that cannot
    /// load them takes its next path by itself, with no game specific flag.
    var dllNames: [String] {
        switch self {
        case .d3d9: return ["d3d9"]
        case .d3d10: return ["d3d10", "d3d10_1", "d3d10core"]
        case .d3d11: return ["d3d11"]
        }
    }

    /// The generation that owns a DLL name (lowercase, without `.dll`), if any.
    static func owning(dll name: String) -> DirectXVersion? { allCases.first { $0.dllNames.contains(name) } }
}
