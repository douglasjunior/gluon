import SwiftUI
import GluonCore

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Modal(width: 620) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Settings").font(.system(size: 20, weight: .bold)).foregroundColor(T.text1)
                SectionLabel(text: "In games")
                toggle("Steam overlay in games", "Shows Steam's overlay (friends, chat, screenshots) while you play.",
                       $model.settings.overlayShim)
                toggle("Faster multithreading (recommended)",
                       "Helps many games run smoother. Turn it off only if a game misbehaves.",
                       $model.settings.msync)
                toggle("Save detailed logs for bug reports",
                       "Makes games a little slower. Turn it on only when asked, to help fix a problem.",
                       $model.settings.verboseLogging)
                Text("Changes apply the next time a game starts.").font(.system(size: 11)).foregroundColor(T.text3)
                SectionLabel(text: "Help")
                row("Show logs in Finder", "Folder with the logs to attach to a bug report.",
                    button: "Open", icon: "folder", tint: T.text1) { NSWorkspace.shared.open(model.paths.logsDir) }
                SectionLabel(text: "Remove")
                row("Restore Steam", "Take Gluon out of Steam and put Steam back the way it was.",
                    button: "Restore Steam", icon: nil, tint: T.danger) { openPreview(.restore) }
                row("Uninstall Gluon", "Removes Gluon's files and its Steam changes. Your games are not deleted.",
                    button: "Uninstall Gluon", icon: nil, tint: T.danger) { openPreview(.uninstall) }
                SectionLabel(text: "About")
                HStack(alignment: .bottom) {
                    about
                    Spacer()
                    Button("Close") { model.showSettings = false }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                }
            }
        }
        .onChange(of: model.settings) { _ in model.saveSettings() }
    }

    /// Compact, secondary block: version and license, author, project links.
    private var about: some View {
        let dot = Text(verbatim: "·").foregroundColor(T.text3)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(verbatim: "Gluon v" + model.version).foregroundColor(T.text1)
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
            }
        }.font(.system(size: 12)).foregroundColor(T.text2)
    }

    private func openPreview(_ mode: JobKind) {
        model.previewMode = mode
        model.showSettings = false
        model.go(.preview)
    }

    private func toggle(_ title: LocalizedStringKey, _ hint: LocalizedStringKey,
                        _ binding: Binding<Bool>) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundColor(T.text1)
                Text(hint).font(.system(size: 12)).foregroundColor(T.text2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle(isOn: binding) { Text(title) }.labelsHidden().toggleStyle(.switch).tint(T.blue)
        }
    }

    private func row(_ title: LocalizedStringKey, _ hint: LocalizedStringKey, button: LocalizedStringKey,
                     icon: String?, tint: Color, action: @escaping () -> Void) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundColor(T.text1)
                Text(hint).font(.system(size: 12)).foregroundColor(T.text2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(action: action) {
                if let icon { Label(button, systemImage: icon) } else { Text(button) }
            }.buttonStyle(OutlineButton(tint: tint))
        }
    }
}
