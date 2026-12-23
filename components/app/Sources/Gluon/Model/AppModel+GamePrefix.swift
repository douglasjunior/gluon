import GluonCore
import GluonKit

/// A game's Windows as Home asks about it, for its programs (ADR 0069) and its reset (ADR 0070).
extension AppModel {
    /// The installed game and its prefix, or nil when it has none.
    func prefix(of appId: String) -> (installation: GameInstallation, prefix: GamePrefix)? {
        guard let installation = SteamLibrary(steamSupport: paths.steamSupport).installation(ofAppID: appId),
              let prefix = GamePrefix(compatData: installation.compatData.path) else { return nil }
        return (installation, prefix)
    }

    /// A game that ran has a prefix; one that never did has none, and Home offers nothing for it.
    func hasPrefix(_ appId: String) -> Bool { gamesWithPrefix.contains(appId) }

    /// Home offered something for a game whose Windows is gone since it was read: says so and reads again.
    func noteMissingWindows(_ gameName: String) {
        homeNote = L("%@ has no Windows yet. Start the game from Steam once.", gameName)
        refreshPrograms()
    }
}
