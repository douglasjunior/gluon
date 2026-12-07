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

    public enum Cause: Equatable {
        case unvalidatedSteamBuild(installed: String, validated: String?)
        case failureOnValidatedBuild(build: String)
        case unknownSteamBuild(validated: String?)
    }

    public var failedFeatures: [EnablerFeature]
    public var missingInterfaces: [MissingInterfaceItem]
    public var cause: Cause

    public init(failedFeatures: [EnablerFeature], missingInterfaces: [MissingInterfaceItem], cause: Cause) {
        self.failedFeatures = failedFeatures
        self.missingInterfaces = missingInterfaces
        self.cause = cause
    }

    public static func make(
        status: SteamCompatibilityStatus,
        games: [GameEntry],
        validatedBuild: String? = nil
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
        let validated = validatedBuild.flatMap { $0.isEmpty || $0 == "unknown" ? nil : $0 }
        let cause: Cause
        if let installed, let validated, installed == validated {
            cause = .failureOnValidatedBuild(build: installed)
        } else if let installed {
            cause = .unvalidatedSteamBuild(installed: installed, validated: validated)
        } else {
            cause = .unknownSteamBuild(validated: validated)
        }
        return SteamCompatibilityNotice(
            failedFeatures: failed,
            missingInterfaces: missing,
            cause: cause
        )
    }
}
