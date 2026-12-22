public struct SteamCompatibilityNotice: Equatable {
    public enum GameReference: Equatable {
        case named(String)
        case appID(String)
        case unknown
    }

    public struct MissingInterfaceItem: Equatable {
        public var game: GameReference
        public var interfaceName: String

        public init(game: GameReference, interfaceName: String) {
            self.game = game
            self.interfaceName = interfaceName
        }
    }

    public var failedFeatures: [EnablerFeature]
    public var missingInterfaces: [MissingInterfaceItem]
    /// `nil` when the enabler could not say which build is running.
    public var steamBuild: SteamBuild?

    public init(failedFeatures: [EnablerFeature], missingInterfaces: [MissingInterfaceItem], steamBuild: SteamBuild?) {
        self.failedFeatures = failedFeatures
        self.missingInterfaces = missingInterfaces
        self.steamBuild = steamBuild
    }

    /// A notice only when something failed, on a tested build or not.
    public static func make(status: SteamCompatibilityStatus, games: [GameEntry]) -> SteamCompatibilityNotice? {
        let failed = status.failedFeatures.map(\.feature)
        guard !failed.isEmpty || !status.missingInterfaces.isEmpty else { return nil }

        let gameNames = Dictionary(uniqueKeysWithValues: games.map { ($0.id, $0.name) })
        let missing = status.missingInterfaces.map { item -> MissingInterfaceItem in
            let ref: GameReference
            if let id = item.appID {
                ref = gameNames[id].map(GameReference.named) ?? .appID(id)
            } else {
                ref = .unknown
            }
            return MissingInterfaceItem(game: ref, interfaceName: item.interfaceName)
        }

        return SteamCompatibilityNotice(
            failedFeatures: failed,
            missingInterfaces: missing,
            steamBuild: status.steamBuild
        )
    }
}
