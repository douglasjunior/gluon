import SwiftUI
import GluonCore

/// Walks the user through a report: what it is about, the log to attach and the form on GitHub.
struct ReportProblemDialog: View {
    @EnvironmentObject var model: AppModel
    /// The game the problem is with; nil is Gluon itself.
    @State var gameId: String?

    private var game: GameEntry? { model.games.first { $0.id == gameId } }

    var body: some View {
        Modal(width: 600) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Report a problem").font(.system(size: 20, weight: .bold)).foregroundColor(Theme.text1)
                subjectPicker
                if game != nil {
                    step(1, "Make the problem happen again",
                         "The log keeps only the last game you played. If an error shows up, take a screenshot.")
                } else {
                    step(1, "Take a screenshot", "If an error shows up in Gluon or Steam, it helps a lot.")
                }
                logStep
                step(3, "Fill in the form", """
                It opens on GitHub with your Gluon, Steam, macOS and Mac details filled in. Drag the log and the \
                screenshots into it. You review everything before sending. It needs a free GitHub account.
                """)
                HStack {
                    Spacer()
                    Button("Close") { model.presented = nil }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Open the form") { model.openProblemForm(game: game) }
                        .buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private var subjectPicker: some View {
        Picker(selection: $gameId) {
            ForEach(model.games) { Text(verbatim: $0.name).tag(Optional($0.id)) }
            if !model.games.isEmpty { Divider() }
            Text("Gluon itself").tag(String?.none)
        } label: {
            Text("The problem is with").foregroundColor(Theme.text1)
        }.fixedSize()
    }

    private var logStep: some View {
        let log = model.problemLog(game: game)
        return HStack(spacing: 16) {
            step(2, "Find the log",
                 "Reports are public, and the log can show your Mac user name. Remove what you do not want to share.")
            Spacer(minLength: 8)
            Button("Show in Finder") {
                if let log { NSWorkspace.shared.activateFileViewerSelecting([log]) }
            }.buttonStyle(OutlineButton()).disabled(log == nil)
        }
    }

    private func step(_ number: Int, _ title: LocalizedStringKey, _ hint: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: "\(number)").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.text1)
                .frame(width: 24, height: 24).background(Circle().fill(Theme.bgRaised))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundColor(Theme.text1)
                Text(hint).font(.system(size: 12)).foregroundColor(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.accessibilityElement(children: .combine)
    }
}
