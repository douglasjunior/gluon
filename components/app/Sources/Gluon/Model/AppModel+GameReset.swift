import Foundation
import GluonCore
import GluonKit

/// "Reset this game's Windows" on Home (ADR 0070): the game's prefixes go to the Trash.
extension AppModel {
    /// The installed game and its prefix, or nil when it has none.
    func prefix(of appId: String) -> (installation: GameInstallation, prefix: GamePrefix)? {
        guard let installation = SteamLibrary(steamSupport: paths.steamSupport).installation(ofAppID: appId),
              let prefix = GamePrefix(compatData: installation.compatData.path) else { return nil }
        return (installation, prefix)
    }

    /// The Steam data folder of a game whose Windows can be reset now; else nil, after saying why on Home.
    private func resettableData(appId: String, gameName: String) -> URL? {
        let found = prefix(of: appId)
        switch PrefixResetDecision.decide(prefixExists: found != nil,
                                          serverRunning: found?.prefix.hasLiveServer() ?? false) {
        case .nothingToReset: noteMissingWindows(gameName)
        case .refuseWhileRunning:
            homeNote = L("Close %@ first. Its Windows is in use, so it cannot be reset now.", gameName)
        case .confirm: return found?.installation.compatData
        }
        return nil
    }

    /// The button on a game's card: asks first, or says why it cannot.
    func requestReset(appId: String, gameName: String) {
        homeNote = nil
        guard resettableData(appId: appId, gameName: gameName) != nil else { return }
        presented = .resetGame(GameReset(appId: appId, gameName: gameName))
    }

    /// The confirmation's Reset. The prefix is checked again: the game may have started while the dialog was open.
    func confirmReset(_ reset: GameReset) {
        presented = nil
        guard let compatData = resettableData(appId: reset.appId, gameName: reset.gameName) else { return }
        if dryRun {
            add("[dry-run] would move the Windows of \(reset.gameName) (\(reset.appId)) to the Trash")
            return
        }
        do {
            let moved = try PrefixReset().reset(compatData: compatData)
            let names = moved.map(\.lastPathComponent).joined(separator: ", ")
            add("Reset the Windows of \(reset.gameName) (\(reset.appId)): moved \(names) to the Trash")
        } catch {
            add("Could not reset the Windows of \(reset.gameName) (\(reset.appId)): \(error)")
            homeNote = L("Gluon could not move %@'s Windows to the Trash. Nothing else was changed.", reset.gameName)
        }
        refreshPrograms()
    }
}
