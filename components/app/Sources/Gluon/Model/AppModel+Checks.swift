import Foundation
import GluonCore

extension AppModel {
    /// Shows the synchronous checks at once and the Rosetta and Steam rows as "Checking…" until their probes return.
    func runChecks() {
        let systemCheck = SystemCheck(paths: paths)
        var items = systemCheck.quick()
        items.insert(CheckItem(id: .rosetta, status: .checking, detail: L("Checking…")), at: 2)
        items.insert(CheckItem(id: .steam, status: .checking, detail: L("Checking…")), at: 3)
        checks = items
        Task {
            update(await systemCheck.rosetta())
            let (steamItem, installs) = await systemCheck.steam()
            steamInstalls = installs
            update(steamItem)
            if let found = SteamLocator.found(installs).first, selectedSteam == nil { selectedSteam = found.path }
            steamChecked = true
            state.lastCheck = Date()
            try? state.save(paths)
        }
    }

    func installRosetta() {
        rosettaBusy = true
        Task {
            let installed = await Rosetta.install()
            rosettaBusy = false
            if !installed { add("Rosetta install failed or cancelled") }
            var item = await SystemCheck(paths: paths).rosetta()
            if !installed && item.status != .ok {
                item.detail = L(
                    "The install did not finish. Press Install again and enter your Mac password when asked."
                )
            }
            update(item)
        }
    }

    private func update(_ item: CheckItem) {
        if let index = checks.firstIndex(where: { $0.id == item.id }) { checks[index] = item }
    }
}
