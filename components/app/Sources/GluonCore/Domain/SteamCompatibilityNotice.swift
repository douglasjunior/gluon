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
            if let id = item.appID {
                ref = gameNames[id].map(GameReference.named) ?? .appID(id)
            } else {
                ref = .unknown
            }
            return MissingInterfaceItem(game: ref, interfaceName: item.interfaceName)
        }

        let cause: Cause
        switch (status.steamBuild, validatedBuild) {
        case let (installed?, validated) where installed == validated:
            cause = .failureOnValidatedBuild(build: installed)
        case let (installed?, validated):
            cause = .unvalidatedSteamBuild(installed: installed, validated: validated)
        case let (nil, validated):
            cause = .unknownSteamBuild(validated: validated)
        }
        return SteamCompatibilityNotice(
            failedFeatures: failed,
            missingInterfaces: missing,
            cause: cause
        )
    }
}
