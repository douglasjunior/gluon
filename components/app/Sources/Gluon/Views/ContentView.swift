import SwiftUI
import GluonCore

/// The window: top bar, wizard stepper, the current screen and the dialogs layered above it.
struct ContentView: View {
    @EnvironmentObject var model: AppModel

    /// The one size every screen and dialog is laid out for (.agents/skills/app-ui/references/design-language.md
    /// §1.1): the window's content under the hidden title bar's strip, which macOS adds above it. Not resizable.
    static let windowSize = CGSize(width: 960, height: 600)

    /// The credit line is shown only on the calm screens (welcome and home), never on progress screens or over dialogs.
    private var showsCredit: Bool { model.route == .welcome || model.route == .home }

    var body: some View {
        ZStack {
            Theme.bgWindow.ignoresSafeArea()
            VStack(spacing: 0) {
                TopBar()
                if let step = model.setupStep(of: model.route) {
                    Stepper(routes: model.setupRoutes, current: step).padding(.bottom, 12)
                }
                // Animated here, not with `withAnimation` in the model: that can redraw the window between a
                // `@Published` property's announcement and its new value, and leave the old screen up.
                screen.padding(.horizontal, 40).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .animation(.easeInOut(duration: 0.15), value: model.route)
                if showsCredit { CreditFooter() }
            }
            .disabled(model.modalOpen)   // keeps Return / Esc from reaching the screen behind an open dialog
            overlays
            WindowConfigurator().frame(width: 0, height: 0)
        }
        .frame(width: Self.windowSize.width, height: Self.windowSize.height)
        .preferredColorScheme(.dark)
        // Coming back to Gluon (e.g. after quitting Steam by hand) re-reads Steam's state, so Home never shows stale
        // info.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if model.route == .home { model.syncHome() }
            model.refreshOffers()
        }
        .onReceive(NotificationCenter.default.publisher(for: .gluonOpenedAgain)) { _ in model.refreshOffers() }
        .onChange(of: model.presented) { model.showNextOffer() }
    }

    @ViewBuilder private var screen: some View {
        switch model.route {
        case .welcome: WelcomeView()
        case .variant: VariantView()
        case .check: CheckView()
        case .directx: DirectXView()
        case .connect: ConnectView()
        case .preview: PreviewView()
        case .progress: ProgressScreen()
        case .home: HomeView()
        }
    }

    @ViewBuilder private var overlays: some View {
        if model.presented == .steamChoice { SteamChoiceDialog() }
        if case .quitPrompt(let prompt) = model.presented { quitDialog(prompt) }
        if model.presented == .postpone {
            ConfirmDialog(
                title: "Do this later?",
                message: """
                DirectX 12 games won't start until you add it. \
                You can add it any time from the Gluon window.
                """,
                confirm: "Do this later", cancel: "Cancel",
                onConfirm: { model.postponeGptk() }, onCancel: { model.presented = nil }
            )
        }
        if model.presented == .cancel {
            ConfirmDialog(title: "Undo the steps so far?",
                          message: "Gluon will stop and put back what it already changed.",
                          confirm: "Undo and stop", cancel: "Keep going", destructive: true,
                          onConfirm: { model.cancelJob() }, onCancel: { model.presented = nil })
        }
        if model.presented == .removeConfirm { removeDialog }
        if model.presented == .settings { SettingsView() }
        if model.presented == .appManagement { AppManagementDialog() }
        if case .runSuggestion(let offer) = model.presented { RunSuggestionDialog(offer: offer) }
        if case .runtimeOffer(let offer) = model.presented { RuntimeOfferDialog(offer: offer) }
        if case let .gameTips(offer, mode) = model.presented { GameTipsDialog(offer: offer, mode: mode) }
        if case .variantChange(let change) = model.presented { VariantChangeDialog(change: change) }
        if case .programNeedsRuntime(let offer) = model.presented { ProgramRuntimeDialog(offer: offer) }
        if case .resetGame(let reset) = model.presented { GameResetDialog(reset: reset) }
        if case .programFailed(let failure) = model.presented { ProgramFailedDialog(failure: failure) }
        if model.presented == .reportProblem { ReportProblemDialog(games: model.games) }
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
                Steam will close. Gluon is taken out of Steam, and Gluon's files, including the \
                downloaded runtimes and the DirectX 12 toolkit you added, are deleted from this Mac. Your games and \
                saves are not deleted.
                """,
            confirm: restoring ? "Restore Steam" : "Uninstall Gluon", destructive: true,
            onConfirm: { model.presented = nil; model.startJob() },
            onCancel: { model.presented = nil })
    }
}
