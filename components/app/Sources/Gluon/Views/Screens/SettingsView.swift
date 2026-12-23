import SwiftUI
import GluonCore

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Modal(width: 880) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Settings").font(.system(size: 20, weight: .bold)).foregroundColor(Theme.text1)
                HStack(alignment: .top, spacing: 28) {
                    VStack(alignment: .leading, spacing: 10) { inGames; help }.frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 10) { maintenance }.frame(maxWidth: .infinity)
                }
                SectionLabel(text: "About")
                HStack(alignment: .bottom) {
                    about
                    Spacer()
                    Button("Close") { model.presented = nil }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                }
            }
        }
        .onChange(of: model.settings) { _ in model.saveSettings() }
    }

    @ViewBuilder private var inGames: some View {
        SectionLabel(text: "In games")
        toggle("Steam overlay in games", "Shows Steam's overlay (friends, chat, screenshots) while you play.",
               $model.settings.overlayShim)
        toggle("Faster multithreading (recommended)",
               "Helps many games run smoother. Turn it off only if a game misbehaves. Applies to Rosetta (x86) only.",
               $model.settings.msync)
        toggle("Save detailed logs for bug reports",
               "Makes games a little slower. Turn it on only when asked, to help fix a problem.",
               $model.settings.verboseLogging)
        toggle("Show performance HUD",
               "Shows frame rate, GPU time and memory in a corner of the game, using Apple's Metal HUD.",
               $model.settings.performanceHud)
        Text("Changes apply the next time a game starts.").font(.system(size: 11)).foregroundColor(Theme.text3)
    }

    @ViewBuilder private var help: some View {
        SectionLabel(text: "Help").padding(.top, 8)
        row(ActionRow(title: "Show logs in Finder",
                      hint: "Folder with the logs to attach to a bug report.",
                      button: "Open", icon: "folder", tint: Theme.text1)) {
            NSWorkspace.shared.open(model.paths.logsDir)
        }
    }

    @ViewBuilder private var maintenance: some View {
        SectionLabel(text: "How games run")
        RuntimeSettings()
        SectionLabel(text: "Remove")
        row(ActionRow(title: "Restore Steam",
                      hint: "Take Gluon out of Steam and put Steam back the way it was.",
                      button: "Restore Steam", icon: nil, tint: Theme.danger)) { openPreview(.restore) }
        row(ActionRow(title: "Uninstall Gluon",
                      hint: "Removes Gluon's files and its Steam changes. Your games are not deleted.",
                      button: "Uninstall Gluon", icon: nil, tint: Theme.danger)) { openPreview(.uninstall) }
    }

    /// Compact, secondary block: version and license, author, project links.
    private var about: some View {
        let dot = Text(verbatim: "·").foregroundColor(Theme.text3)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(verbatim: "Gluon v" + model.version).foregroundColor(Theme.text1)
                dot
                LinkText(url: AppLinks.license, title: "Open source, GPL-3.0-or-later")
            }
            HStack(spacing: 6) {
                Text("Made by Douglas Nassif Roma Junior")
                dot
                LinkText(url: AppLinks.author, title: nil, verbatim: "douglasjunior.work")
            }
            HStack(spacing: 6) {
                LinkText(url: AppLinks.repository, icon: "chevron.left.forwardslash.chevron.right",
                         title: "Source code on GitHub")
                dot
                LinkText(url: AppLinks.repository, icon: "star", title: "Star Gluon on GitHub")
                dot
                Button("Report a problem") { model.presented = .reportProblem }.buttonStyle(TextAction(size: 12))
            }
        }.font(.system(size: 12)).foregroundColor(Theme.text2)
    }

    private func openPreview(_ mode: JobKind) {
        model.previewMode = mode
        model.presented = nil
        model.go(.preview)
    }

    private func toggle(_ title: LocalizedStringKey, _ hint: LocalizedStringKey,
                        _ binding: Binding<Bool>) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundColor(Theme.text1)
                Text(hint).font(.system(size: 12)).foregroundColor(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle(isOn: binding) { Text(title) }.labelsHidden().toggleStyle(.switch).tint(Theme.blue)
        }
    }

    private struct ActionRow {
        let title: LocalizedStringKey
        let hint: LocalizedStringKey
        let button: LocalizedStringKey
        let icon: String?
        let tint: Color
    }

    private func row(_ item: ActionRow, action: @escaping () -> Void) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).foregroundColor(Theme.text1)
                Text(item.hint).font(.system(size: 12)).foregroundColor(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(action: action) {
                if let icon = item.icon { Label(item.button, systemImage: icon) } else { Text(item.button) }
            }.buttonStyle(OutlineButton(tint: item.tint))
        }
    }
}
