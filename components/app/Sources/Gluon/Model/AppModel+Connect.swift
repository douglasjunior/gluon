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
            state.steamMode = .compatibility
            state.steamAppPath = steamPath
            state.setupComplete = true
            state.defaultForWindowsGames = setDefault
            saveState()
            if result.launched {
                route = .home
                refreshHome()
            } else {
                compatNote = L(
                    "Gluon could not open Steam. Open Steam yourself, or go back and choose Install into Steam."
                )
            }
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
                let result = await self.makeSetup(runtime: runtime, app: app, dryRun: self.dryRun)
                    .launchCompat(setDefault: setDefault)
                if let failure = result.failure { self.add("Steam setup: \(failure)") }
                if case .failed(let why) = result.mapping { self.add("config.vdf: \(why)") }
                done(result)
            }
        }
    }
}
