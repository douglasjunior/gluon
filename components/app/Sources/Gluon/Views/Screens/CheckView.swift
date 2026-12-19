import SwiftUI
import GluonCore

struct CheckView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScreenScaffold(spacing: 16, reveal: model.showDetails ? LogView.id : nil) {
            ScreenTitle(title: "Check your Mac",
                        subtitle: "Gluon needs all of these to work. Continue turns on when they are ready.")
            RowListCard(items: model.checks) { check in
                TaskRowView(kind: Self.kind(check.status), title: Self.title(check.id), detail: check.detail,
                            trailing: nil, action: action(check), actionTitle: Self.actionTitle(check),
                            busy: check.id == .rosetta && model.rosettaBusy)
            }
            if model.showDetails { LogView(text: detailsText) }
        } footer: {
            Footer {
                HStack(spacing: 16) {
                    Button("Show details") { model.showDetails.toggle() }.buttonStyle(TextAction())
                    if model.checks.contains(where: { $0.status == .needsAction || $0.status == .failed }) {
                        Button("Check again") { model.runChecks() }.buttonStyle(TextAction())
                    }
                }
            } trailing: {
                HStack {
                    Button("Back") { model.goToPreviousSetupStep(before: .check) }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Continue") { model.goToNextSetupStep(after: .check) }.buttonStyle(FilledButton())
                        .disabled(!model.requiredOK).keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    /// The log when there is one, otherwise the raw result of every check.
    private var detailsText: String {
        if model.logLines.isEmpty {
            return model.checks.map { "\($0.id.rawValue): \($0.detail)" }.joined(separator: "\n")
        }
        return model.logLines.joined(separator: "\n")
    }

    private static func title(_ id: CheckItem.Kind) -> String {
        switch id {
        case .chip: return L("Apple chip")
        case .macos: return L("macOS version")
        case .rosetta: return L("Rosetta (Apple's translator)")
        case .steam: return L("Steam")
        case .space: return L("Free space")
        }
    }

    private static func kind(_ status: CheckStatus) -> StatusKind {
        switch status {
        case .ok: return .ok
        case .waiting: return .wait
        case .checking: return .running
        case .needsAction: return .warn
        case .failed: return .error
        }
    }

    private static func actionTitle(_ check: CheckItem) -> LocalizedStringKey? {
        guard check.status == .needsAction else { return nil }
        switch check.id {
        case .rosetta: return "Install"
        case .steam: return "Download Steam"
        default: return nil
        }
    }

    private func action(_ check: CheckItem) -> (() -> Void)? {
        guard check.status == .needsAction else { return nil }
        switch check.id {
        case .rosetta: return { model.installRosetta() }
        case .steam: return { NSWorkspace.shared.open(AppLinks.steamDownload) }
        default: return nil
        }
    }
}
