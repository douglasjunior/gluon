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
        guard let app = knownSteamApp else {
            tryOutAvailable = nil
            return
        }
        let available = await makeSetup(app: app).canTryOut()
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
            startTryOut()
        }
    }

    /// "Try it without changing Steam": the try-out job gets the chosen runtime, then opens Steam with Gluon.
    func startTryOut() {
        guard steamPath != nil else { return }
        previewMode = .tryOut
        confirmSteamClosed(.openSteam) { [weak self] in self?.startJob() }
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
        guard let app = knownSteamApp else { return }
        confirmSteamClosed(.openSteam) { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                if !self.dryRun, !(await SteamControl.quit()) {
                    self.homeNote = Self.steamStillOpenMessage
                    return
                }
                done(await self.openSteamWithGluon(app: app, setDefault: setDefault))
            }
        }
    }

    /// Try-out mode's launch, with what went wrong in the log.
    func openSteamWithGluon(app: String, setDefault: Bool) async -> CompatLaunchResult {
        if dryRun { add("[dry-run] would register Gluon, copy the anchors, update config.vdf and open Steam with it") }
        let result = await makeSetup(app: app).launchCompat(setDefault: setDefault)
        if let failure = result.failure { add("Steam setup: \(failure)") }
        if case .failed(let why) = result.mapping { add("config.vdf: \(why)") }
        return result
    }
}
