import Foundation
import GluonCore
import GluonKit

extension AppModel {
    /// Shows the synchronous checks at once and the Rosetta and Steam rows as "Checking…" until their probes return.
    func runChecks() {
        let systemCheck = makeSystemCheck()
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
            saveState()
        }
    }

    func installRosetta() {
        rosettaBusy = true
        Task {
            let installed = await Rosetta.install()
            rosettaBusy = false
            if !installed { add("Rosetta install failed or cancelled") }
            var item = await makeSystemCheck().rosetta()
            if !installed && item.status != .ok {
                item.detail = L(
                    "The install did not finish. Press Install again and enter your Mac password when asked."
                )
            }
            update(item)
        }
    }

    /// Rosetta is needed for the runtimes that run under it, and the space needed follows the download of the runtime
    /// chosen in setup.
    private func makeSystemCheck() -> SystemCheck {
        var check = SystemCheck(paths: paths)
        check.rosettaRequired = setupVariant?.needsRosetta == true
            || WineVariant.allCases.contains { $0.needsRosetta && runtimeStore.installed($0) != nil }
        if let variant = setupVariant, let release = catalog?.release(for: variant),
           runtimeStatus[variant] != .current {
            check.requiredBytes = max(check.requiredBytes, release.requiredDiskBytes)
        }
        return check
    }

    private func update(_ item: CheckItem) {
        if let index = checks.firstIndex(where: { $0.id == item.id }) { checks[index] = item }
    }
}
