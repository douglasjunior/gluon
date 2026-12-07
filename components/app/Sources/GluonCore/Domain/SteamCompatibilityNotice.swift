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
    public var installedBuild: String?
    public var validatedBuild: String

    public init(failedFeatures: [EnablerFeature], missingInterfaces: [MissingInterfaceItem],
                installedBuild: String?, validatedBuild: String) {
        self.failedFeatures = failedFeatures
        self.missingInterfaces = missingInterfaces
        self.installedBuild = installedBuild
        self.validatedBuild = validatedBuild
    }

    public static func make(
        status: SteamCompatibilityStatus,
        games: [GameEntry],
        validatedBuild: String = SteamCompatibility.fallbackValidatedSteamBuild
    ) -> SteamCompatibilityNotice? {
        let failed = status.failedFeatures.map(\.feature)
        guard !failed.isEmpty || !status.missingInterfaces.isEmpty else { return nil }

        let gameNames = Dictionary(uniqueKeysWithValues: games.map { ($0.id, $0.name) })
        let missing = status.missingInterfaces.map { item -> MissingInterfaceItem in
            let ref: GameReference
            if let name = gameNames[item.appID] {
                ref = .named(name)
            } else if item.appID != "unknown" && !item.appID.isEmpty {
                ref = .appID(item.appID)
            } else {
                ref = .unknown
            }
            return MissingInterfaceItem(game: ref, interfaceName: item.interfaceName)
        }

        let installed = status.steamBuild.flatMap { $0.isEmpty || $0 == "unknown" ? nil : $0 }
        return SteamCompatibilityNotice(
            failedFeatures: failed,
            missingInterfaces: missing,
            installedBuild: installed,
            validatedBuild: validatedBuild
        )
    }
}
