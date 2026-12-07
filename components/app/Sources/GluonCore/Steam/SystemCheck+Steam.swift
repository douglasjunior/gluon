import Foundation

extension SystemCheck {
    public func steam() async -> (CheckItem, [SteamInstall]) {
        let all = await SteamLocator.locate(home: paths.home, applicationDirs: applicationDirs,
                                            useSpotlight: useSpotlight)
        if let found = SteamLocator.found(all).first {
            return (CheckItem(id: .steam, status: .ok, detail: L("Found at %@", found.path)), all)
        }
        let detail = L("Steam is not installed. Download it, install it, then press Check again.")
        return (CheckItem(id: .steam, status: .needsAction, detail: detail), all)
    }
}
