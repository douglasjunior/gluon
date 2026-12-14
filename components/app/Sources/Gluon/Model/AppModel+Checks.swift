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

    /// The Install button of the Rosetta row.
    func installRosetta() {
        Task { await ensureRosetta { await Rosetta.ensureInstalled() } }
    }

    /// The runtime can start: it does not run under Rosetta, or Rosetta is there, installed behind macOS's
    /// administrator prompt when it was not. The download of every runtime comes here before it starts, and shares
    /// the check, the consent and the Rosetta row's wording with setup's Install button.
    func ensureRosetta(for variant: WineVariant) async -> Bool {
        await ensureRosetta { await Rosetta.ensureInstalled(for: variant) }
    }

    private func ensureRosetta(_ ensure: () async -> Bool) async -> Bool {
        rosettaBusy = true
        let ready = await ensure()
        rosettaBusy = false
        if !ready { add("Rosetta install failed or cancelled") }
        var item = await makeSystemCheck().rosetta()
        if !ready && item.status != .ok {
            item.detail = L("The install did not finish. Press Install again and enter your Mac password when asked.")
        }
        update(item)
        return ready
    }

    /// Rosetta is needed for the runtimes that run under it, and the space needed follows the download of the runtime
    /// chosen in setup.
    private func makeSystemCheck() -> SystemCheck {
        var check = SystemCheck(paths: paths)
        check.rosettaRequired = setupVariant?.needsRosetta == true
            || WineVariant.allCases.contains { $0.needsRosetta && runtimeStore.installed($0) != nil }
        if let variant = setupVariant, let release = catalog?.release(for: variant),
           !(runtimeStatus[variant]?.isUpToDate ?? false) {
            check.requiredBytes = max(check.requiredBytes, release.requiredDiskBytes)
        }
        return check
    }

    private func update(_ item: CheckItem) {
        if let index = checks.firstIndex(where: { $0.id == item.id }) { checks[index] = item }
    }
}
