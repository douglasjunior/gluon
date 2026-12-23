import Foundation
import GluonCore

extension AppModel {
    /// What config.vdf has now (read from disk, never cached by hand); `nil` while there is no config.vdf.
    func refreshConfigDefault() {
        configDefault = SteamLibrary(steamSupport: paths.steamSupport).globalDefaultIsGluon()
    }

    /// The saved choice is not in config.vdf yet. Only possible while Steam runs, because Steam rewrites config.vdf on
    /// exit.
    var defaultPending: Bool {
        steamRunning && configDefault.map { $0 != state.defaultForWindowsGames } == true
    }

    /// Re-reads what Home shows. Changes nothing on disk.
    func refreshHome() {
        let currentGames = SteamLibrary(steamSupport: paths.steamSupport).games()
        games = currentGames
        refreshGameStates()
        refreshPrograms()
        refreshRuntimes()
        gptkImported = GptkImporter(paths: paths).isImported()
        refreshConfigDefault()
        refreshNeedsSetupAgain()
        let statusURL = paths.steamStatusFile
        Task {
            let notice = await Task.detached(priority: .utility) {
                let status = SteamStatusReader.load(from: statusURL)
                return SteamCompatibilityNotice.make(status: status, games: currentGames)
            }.value
            steamCompatibilityNotice = notice
            steamRunning = await SteamControl.isRunning()
            await refreshTryOut()
        }
    }

    /// Only for a finished setup: before it, or after Restore Steam, there is nothing to set up "again".
    private func refreshNeedsSetupAgain() {
        guard state.steamMode != nil, let app = state.steamAppPath ?? knownSteamApp else {
            needsSetupAgain = false
            return
        }
        needsSetupAgain = makeSetup(app: app).needsSetupAgain()
    }

    /// Home follows the launcher's game files while it is shown: a run records a game's runtime, its requirement or a
    /// pending download, and Home shows it at once. The offers stay with the launcher, which brings Gluon forward when
    /// it has one.
    func watchGameFiles(_ on: Bool) {
        guard on != (gameFilesWatcher != nil), !dryRun else { return }
        gameFilesWatcher = on
            ? DirectoryWatcher(directory: paths.gamesDir) { [weak self] in self?.refreshGameStates() }
            : nil
    }

    /// Re-reads Home and writes a pending choice. Run when Gluon starts on Home and when it comes back to the front,
    /// which is often right after the user quit Steam.
    func syncHome() {
        refreshHome()
        writePendingDefaultIfSteamClosed()
    }

    /// Writes a choice saved while Steam was open, if Steam is closed now.
    private func writePendingDefaultIfSteamClosed() {
        Task {
            steamRunning = await SteamControl.isRunning()
            refreshConfigDefault()
            guard !steamRunning, !defaultBusy, let current = configDefault, current != state.defaultForWindowsGames
            else { return }
            if applySavedDefault() { refreshConfigDefault() }
        }
    }

    func openSteam() {
        guard let app = knownSteamApp else { return }
        // A try-out launch installs the tool, which would leave the other build's records in place.
        if state.steamMode == .compatibility && needsSetupAgain { return setUpAgain() }
        if state.steamMode == .compatibility {
            confirmSteamClosed(.openSteam) { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    if !self.dryRun, !(await SteamControl.quit()) {
                        self.homeNote = Self.steamStillOpenMessage
                        return
                    }
                    await self.openSteamWithGluon(app: app)
                }
            }
        } else if !dryRun {
            Task {
                steamRunning = await SteamControl.isRunning()
                refreshConfigDefault()
                if !steamRunning {
                    _ = applySavedDefault()
                    _ = await SteamControl.launch(appPath: app)
                } else if defaultPending {
                    confirmSteamClosed(.openSteam) { self.restartSteamToApplyDefault() }
                } else {
                    _ = await SteamControl.launch(appPath: app)   // already open: just bring it forward
                }
            }
        }
    }

    // MARK: "Use Gluon for all Windows games"

    /// Saves the choice at once. With Steam closed it is also written to config.vdf; with Steam open it waits for the
    /// next time Steam is opened from Gluon (`openSteam`) or "Restart Steam now" (`restartSteamToApplyDefault`).
    func requestGlobalDefault(_ on: Bool) {
        guard on != state.defaultForWindowsGames, !defaultBusy else { return }
        let before = state.defaultForWindowsGames
        homeNote = nil
        state.defaultForWindowsGames = on
        saveState()
        Task {
            steamRunning = await SteamControl.isRunning()
            if !steamRunning, !applySavedDefault() {
                state.defaultForWindowsGames = before
                saveState()
            }
            refreshConfigDefault()
        }
    }

    /// "Restart Steam now": quits Steam (macOS quit event), applies the saved choice, reopens it the way the current
    /// mode does.
    func restartSteamToApplyDefault() {
        guard !defaultBusy, let app = knownSteamApp else { return }
        if state.steamMode == .compatibility && needsSetupAgain { return setUpAgain() }
        defaultBusy = true
        homeNote = nil
        Task { @MainActor in
            defer { defaultBusy = false }
            if !dryRun, !(await SteamControl.quit()) {
                homeNote = Self.steamStillOpenMessage
                return
            }
            steamRunning = false
            _ = applySavedDefault()
            await reopenSteam(app: app)
            steamRunning = await SteamControl.isRunning()
            refreshConfigDefault()
        }
    }

    /// Writes the saved choice to config.vdf. Steam must be closed (else nothing happens and the choice stays pending).
    /// Returns false, with `homeNote` set, when the edit failed.
    private func applySavedDefault() -> Bool {
        guard let app = knownSteamApp else {
            homeNote = Self.defaultChangeFailedMessage
            return false
        }
        if dryRun {
            add("[dry-run] would set the global default to \(state.defaultForWindowsGames)")
            return true
        }
        do {
            _ = try makeSetup(app: app).setGlobalDefault(state.defaultForWindowsGames)
            return true
        } catch {
            add("config.vdf: \(error)")
            homeNote = Self.defaultChangeFailedMessage
            return false
        }
    }

    private static var defaultChangeFailedMessage: String {
        L("Gluon could not change this. Nothing was changed. Try again.")
    }

    /// Reopens Steam the way the current mode does (try-out: Gluon's own launch with the enabler; installed: plain
    /// open).
    private func reopenSteam(app: String) async {
        guard !dryRun else { return }
        if state.steamMode == .compatibility {
            await openSteamWithGluon(app: app)
        } else {
            _ = await SteamControl.launch(appPath: app)
        }
    }

    /// Try-out mode's launch from Home, once Steam is closed. When Gluon cannot set itself up, Steam opens without it
    /// rather than staying closed, and Home says so.
    private func openSteamWithGluon(app: String) async {
        let result = await SetupFlow(makeSetup(app: app))
            .openSteamWithGluon(setDefault: state.defaultForWindowsGames, onLine: logSink())
        guard result.failure != nil else { return }
        homeNote = L("Gluon could not set itself up in Steam, so Steam opened without it. Try again, or use Install "
            + "into Steam.")
        if !dryRun { _ = await SteamControl.launch(appPath: app) }
    }
}
