import Foundation
import GluonCore
import GluonKit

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

    /// Home's "Set up again": the setup of a fresh install in the mode already chosen, or an install when Steam can no
    /// longer be tried out. The runtime is asked for only when the installed ones do not settle it.
    func setUpAgain() {
        selectedSteam = state.steamAppPath ?? selectedSteam
        previewMode = state.steamMode == .compatibility && !tryOutBroken ? .tryOut : .install
        setDefault = state.defaultForWindowsGames
        let usable = WineVariant.allCases.filter { isSupported($0) && isInstalled($0) }
        setupVariant = SetupJobPlan.runtimeToSetUpAgainWith(usable)
        if setupVariant != nil {
            startSetupAgainJob()
        } else {
            settingUpAgain = true
            go(.variant)
        }
    }

    func startSetupAgainJob() {
        confirmSteamClosed(previewMode == .tryOut ? .openSteam : .install) { [weak self] in self?.startJob() }
    }

    // MARK: Closing Steam (shared by the jobs and by Home's try-out launch)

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
}
