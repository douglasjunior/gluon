import Foundation
import GluonCore

extension AppModel {
    /// Shown when Steam did not quit in time (install, restore, try-out and the "Restart Steam now" button).
    static var steamStillOpenMessage: String {
        L("Steam is still open. Quit Steam yourself (Steam menu, then Quit), then press Try again.")
    }

    /// Asks `SteamSetup.canTryOut` about the Steam.app Gluon would use. Without it the wizard offers only "Install into
    /// Steam", and a try-out Home (Steam has since updated itself) asks to install again.
    func refreshTryOut() async {
        guard let runtime, let app = knownSteamApp else {
            tryOutAvailable = nil
            return
        }
        let available = await makeSetup(runtime: runtime, app: app).canTryOut()
        tryOutAvailable = available
        if !available && choice == .compat { choice = .install }
    }

    /// Try-out Home whose Steam.app is stock again: Gluon is not injected any more, so it has to be installed.
    var tryOutBroken: Bool { state.steamMode == .compatibility && tryOutAvailable == false }

    func continueFromConnect() {
        let found = SteamLocator.found(steamInstalls)
        if found.count > 1 && !steamPicked {
            presented = .steamChoice
            return
        }
        if choice == .install {
            previewMode = .install
            go(.preview)
        } else {
            openCompat()
        }
    }

    /// "Try it without changing Steam": launches Steam with Gluon and records the choice.
    func openCompat() {
        guard steamPath != nil else { return }
        launchCompat(setDefault: setDefault) { [weak self] result in
            guard let self else { return }
            guard result.launched else {
                compatNote = result.failure != nil
                    ? L("Gluon could not set itself up in Steam, so it did not open Steam. Show details has the "
                        + "reason; you can also go back and choose Install into Steam.")
                    : L("Gluon could not open Steam. Open Steam yourself, or go back and choose Install into Steam.")
                return
            }
            state.steamMode = .compatibility
            state.steamAppPath = steamPath
            state.setupComplete = true
            state.defaultForWindowsGames = setDefault
            saveState()
            route = .home
            refreshHome()
        }
    }

    /// Home's "Install into Steam": the normal install flow, starting at its preview.
    func installFromHome() {
        choice = .install
        setDefault = state.defaultForWindowsGames
        previewMode = .install
        go(.preview)
    }

    // MARK: Closing Steam (shared by install, restore and the compat launch)

    /// Runs `action` once Steam is closed as far as the user is concerned: immediately when it is not running (or in
    /// dry-run), otherwise after the user confirms the dialog. The quitting itself (macOS quit event, wait, timeout) is
    /// `SteamControl.quit`.
    func confirmSteamClosed(_ prompt: QuitPrompt, then action: @escaping () -> Void) {
        Task {
            let running = await SteamControl.isRunning()
            if dryRun || !running {
                action()
                return
            }
            afterQuitConfirm = action
            presented = .quitPrompt(prompt)
        }
    }

    func acceptQuitPrompt() {
        presented = nil
        let action = afterQuitConfirm
        afterQuitConfirm = nil
        action?()
    }

    func cancelQuitPrompt() {
        presented = nil
        afterQuitConfirm = nil
    }

    /// Registers Gluon (and, if asked, makes it the default), then opens Steam without modifying Steam.app.
    func launchCompat(setDefault: Bool, done: @escaping @MainActor (CompatLaunchResult) -> Void) {
        guard let runtime, let app = knownSteamApp else { return }
        confirmSteamClosed(.openSteam) { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                if !self.dryRun, !(await SteamControl.quit()) {
                    self.compatNote = Self.steamStillOpenMessage
                    return
                }
                done(await self.openSteamWithGluon(runtime: runtime, app: app, setDefault: setDefault))
            }
        }
    }

    /// Try-out mode's launch, with what went wrong in the log.
    func openSteamWithGluon(runtime: URL, app: String, setDefault: Bool) async -> CompatLaunchResult {
        if dryRun { add("[dry-run] would register Gluon, copy the anchors, update config.vdf and open Steam with it") }
        let result = await makeSetup(runtime: runtime, app: app).launchCompat(setDefault: setDefault)
        if let failure = result.failure { add("Steam setup: \(failure)") }
        if case .failed(let why) = result.mapping { add("config.vdf: \(why)") }
        return result
    }
}
