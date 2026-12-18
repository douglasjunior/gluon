import SwiftUI
import GluonCore

/// "What changes in Steam": the confirmation step before an install, a restore or an uninstall.
struct PreviewView: View {
    @EnvironmentObject var model: AppModel

    private var restoring: Bool { model.previewMode.isRemoval }
    /// An install changes Steam.app; a removal changes it back only when Gluon was installed into it (a try-out never
    /// touches it).
    private var changesSteamApp: Bool { !restoring || model.state.steamMode == .installed }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenTitle(title: "What changes in Steam",
                        subtitle: restoring ? "Nothing changes until you choose."
                                            : "Nothing changes until you choose Install.")
            HStack(spacing: 16) {
                side(restoring ? "Steam with Gluon" : "Steam today",
                     restoring ? ["Gluon: set up", changesSteamApp ? "Steam app: updated" : "Steam app: untouched"]
                               : ["Gluon: not set up", "Steam app: untouched"],
                     badge: false)
                Image(systemName: "arrow.right").font(.system(size: 18, weight: .semibold)).foregroundColor(Theme.text2)
                side(restoring ? "Steam as before" : "Steam with Gluon",
                     restoring ? ["Gluon: removed",
                                  changesSteamApp ? "Steam app: back to the original" : "Steam app: untouched"]
                               : ["Gluon: ready to use", "Steam app: updated"],
                     badge: !restoring)
            }
            if restoring { removalBanner } else { installOptions }
            Label { Text("A backup of Steam's settings is saved first.") } icon: {
                Image(systemName: "clock.arrow.circlepath")
            }.font(.system(size: 12)).foregroundColor(Theme.text2)
            details
            Spacer(minLength: 0)
            Footer {
                Text(SetupJobPlan.reopensSteam(for: model.previewMode) ? "Steam will be closed and reopened."
                                                                       : "Steam will be closed.")
                    .font(.system(size: 11)).foregroundColor(Theme.text3)
            } trailing: {
                HStack {
                    Button("Back") { model.go(model.previewMode == .install ? .connect : .home) }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    if restoring {
                        Button(model.previewMode == .restore ? "Restore Steam" : "Uninstall Gluon") {
                            model.presented = .removeConfirm
                        }.buttonStyle(FilledButton(color: Theme.danger))
                    } else {
                        Button("Install") { model.requestInstall() }
                            .buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
    }

    private var removalBanner: some View {
        Banner(text: model.previewMode == .restore
                   ? "Steam goes back to how it was before Gluon."
                   : "Removes Gluon's files and its Steam changes. Your games are not deleted.",
               lines: model.previewMode == .uninstall ? ["Move Gluon to the Trash to finish."] : [])
    }

    @ViewBuilder private var installOptions: some View {
        Banner(text: "Gluon adds a small helper to Steam so Steam can use it.",
               lines: ["You choose Gluon for a game in its Properties, under Compatibility."]
                   + (model.setDefault ? ["Gluon is also used for every Windows-only game."] : []))
        Toggle("Use Gluon for all Windows games", isOn: $model.setDefault)
            .toggleStyle(.checkbox).foregroundColor(Theme.text1)
        Text("You can change this later on the Home screen.")
            .font(.system(size: 11)).foregroundColor(Theme.text3).padding(.leading, 20)
    }

    private var details: some View {
        DetailsBox(open: $model.showPreviewDetails) {
            VStack(alignment: .leading, spacing: 3) {
                if model.previewMode == .install {
                    Text("""
                    The helper is added to Steam.app, which is signed again with an ad hoc signature. \
                    Gluon is registered as a Steam compatibility tool.
                    """)
                } else if changesSteamApp {
                    Text("The helper is removed from Steam.app and Gluon's compatibility tool registration is deleted.")
                } else {
                    Text("Gluon's compatibility tool registration is deleted. Steam.app is not changed.")
                }
                Text(verbatim: L("Backups: %@", "~/Library/Application Support/gluon/backups"))
            }
        }
    }

    /// One "before" or "after" column; `badge` marks the last line as modified.
    private func side(_ title: LocalizedStringKey, _ lines: [LocalizedStringKey], badge: Bool) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text1)
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    HStack {
                        Text(line)
                        if badge && index == lines.count - 1 {
                            Badge(text: "Modified", color: Theme.warn.opacity(0.35))
                        }
                    }.font(.system(size: 13)).foregroundColor(Theme.text2)
                }
            }.frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
        }
    }
}
