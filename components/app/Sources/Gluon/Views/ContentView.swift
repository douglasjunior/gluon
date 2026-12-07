import SwiftUI
import GluonCore

/// The window: top bar, wizard stepper, the current screen and the dialogs layered above it.
struct ContentView: View {
    @EnvironmentObject var model: AppModel

    /// Position in the stepper, `nil` on the screens that do not show it.
    private var stepIndex: Int? {
        switch model.route {
        case .check: return 0
        case .directx: return 1
        case .connect, .preview, .progress: return model.previewMode == .install ? 2 : nil
        default: return nil
        }
    }

    /// The credit line is shown only on the calm screens (welcome and home), never on progress screens or over dialogs.
    private var showsCredit: Bool { model.route == .welcome || model.route == .home }

    var body: some View {
        ZStack {
            Theme.bgWindow.ignoresSafeArea()
            VStack(spacing: 0) {
                TopBar()
                if let step = stepIndex { Stepper(current: step).padding(.bottom, 12) }
                Group {
                    if model.moveNeeded { MoveView() } else { screen }
                }.padding(.horizontal, 40).frame(maxWidth: .infinity, maxHeight: .infinity)
                if showsCredit && !model.moveNeeded { CreditFooter() }
            }
            .disabled(model.modalOpen)   // keeps Return / Esc from reaching the screen behind an open dialog
            overlays
            WindowConfigurator().frame(width: 0, height: 0)
        }
        .frame(minWidth: 900, idealWidth: 960, minHeight: 560, idealHeight: 600)
        .preferredColorScheme(.dark)
        // Coming back to Gluon (e.g. after quitting Steam by hand) re-reads Steam's state, so Home never shows stale
        // info.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if model.route == .home { model.refreshHome() }
        }
    }

    @ViewBuilder private var screen: some View {
        switch model.route {
        case .welcome: WelcomeView()
        case .check: CheckView()
        case .directx: DirectXView()
        case .connect: ConnectView()
        case .preview: PreviewView()
        case .progress: ProgressScreen()
        case .home: HomeView()
        }
    }

    @ViewBuilder private var overlays: some View {
        if model.showSteamChoice { SteamChoiceDialog() }
        if let prompt = model.quitPrompt { quitDialog(prompt) }
        if model.showPostpone {
            ConfirmDialog(
                title: "Do this later?",
                message: """
                DirectX 12 games won't start until you add it. \
                You can add it any time from the Gluon window.
                """,
                confirm: "Do this later", cancel: "Cancel",
                onConfirm: { model.postponeGptk() }, onCancel: { model.showPostpone = false }
            )
        }
        if model.showCancel {
            ConfirmDialog(title: "Undo the steps so far?",
                          message: "Gluon will stop and put back what it already changed.",
                          confirm: "Undo and stop", cancel: "Keep going", destructive: true,
                          onConfirm: { model.cancelJob() }, onCancel: { model.showCancel = false })
        }
        if model.showRemoveConfirm { removeDialog }
        if model.showSettings { SettingsView() }
        if model.showAppManagement { AppManagementDialog() }
    }

    @ViewBuilder private func quitDialog(_ prompt: QuitPrompt) -> some View {
        switch prompt {
        case .install:
            ConfirmDialog(
                title: "Quit Steam now?",
                message: """
                Steam is open. Gluon will close it and open it again when finished. \
                Downloads in progress will pause.
                """,
                confirm: "Quit Steam",
                onConfirm: { model.acceptQuitPrompt() }, onCancel: { model.cancelQuitPrompt() }
            )
        case .openSteam:
            ConfirmDialog(
                title: "Restart Steam to use Gluon?",
                message: """
                Steam is already open. It has to be restarted for Gluon to be registered and set as the default. \
                Gluon will close it and open it again. Downloads in progress will pause.
                """,
                confirm: "Quit and reopen",
                onConfirm: { model.acceptQuitPrompt() }, onCancel: { model.cancelQuitPrompt() }
            )
        }
    }

    private var removeDialog: some View {
        let restoring = model.previewMode == .restore
        return ConfirmDialog(
            title: restoring ? "Restore Steam?" : "Uninstall Gluon?",
            message: restoring
                ? """
                Steam will close and open again. Gluon is taken out of Steam and Steam goes back to how it was. \
                Your games and saves are not deleted.
                """
                : """
                Steam will close and open again. Gluon is taken out of Steam, and Gluon's files, including the \
                DirectX 12 toolkit you added, are deleted from this Mac. Your games and saves are not deleted.
                """,
            confirm: restoring ? "Restore Steam" : "Uninstall Gluon", destructive: true,
            onConfirm: { model.showRemoveConfirm = false; model.startJob() },
            onCancel: { model.showRemoveConfirm = false })
    }
}
