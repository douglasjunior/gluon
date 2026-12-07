import SwiftUI
import GluonCore

struct ProgressScreen: View {
    /// Last lines of the log shown under "Show details".
    private static let visibleLogLines = 30

    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var doneCount: Int { model.tasks.filter { $0.status == .done }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                ScreenTitle(title: LocalizedStringKey(model.jobTitle),
                            subtitle: model.failed ? "This did not finish. Nothing is broken: you can try again."
                                                   : "You can keep using your Mac. Steam will reopen when done.")
                Spacer()
                if !model.failed {
                    Text(verbatim: L("Step %lld of %lld", min(doneCount + 1, model.tasks.count), model.tasks.count))
                        .font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.text2).padding(.top, 8)
                }
            }
            SegmentBar(total: model.tasks.count, done: doneCount,
                       running: model.tasks.contains { $0.status == .running },
                       failed: model.failed, animate: !reduceMotion)
            RowListCard(items: model.tasks) { task in
                TaskRowView(kind: Self.kind(task.status), title: task.title,
                            detail: task.status == .done || task.status == .waiting ? "" : task.detail,
                            trailing: task.seconds.map { L("%lld s", $0) })
            }
            if model.showDetails {
                LogView(text: model.logLines.suffix(Self.visibleLogLines).joined(separator: "\n"))
            }
            Spacer(minLength: 0)
            Footer {
                Button("Show details") { model.showDetails.toggle() }.buttonStyle(TextAction())
            } trailing: {
                if model.failed { failedActions } else { cancelButton }
            }
        }
    }

    private var failedActions: some View {
        HStack {
            if model.previewMode == .install {
                Button("Restore Steam") {
                    model.previewMode = .restore
                    model.go(.preview)
                }.buttonStyle(OutlineButton())
            }
            Button("Try again") { model.startJob() }.buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
        }
    }

    private var cancelButton: some View {
        Button(model.enablerRunning ? "Please wait…" : "Cancel") { model.showCancel = true }
            .buttonStyle(OutlineButton()).disabled(model.enablerRunning).keyboardShortcut(.cancelAction)
    }

    private static func kind(_ status: TaskStatus) -> StatusKind {
        switch status {
        case .waiting: return .wait
        case .running: return .running
        case .done: return .ok
        case .failed: return .error
        }
    }
}
