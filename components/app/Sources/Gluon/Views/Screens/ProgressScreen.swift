import SwiftUI
import GluonCore

struct ProgressScreen: View {
    /// Last lines of the log shown under "Show details".
    private static let visibleLogLines = 30

    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var doneCount: Int { model.progress.rows.filter { $0.status == .done }.count }

    var body: some View {
        ScreenScaffold(spacing: 14, reveal: model.showDetails ? LogView.id : nil) {
            HStack(alignment: .top) {
                ScreenTitle(title: LocalizedStringKey(model.progress.title),
                            subtitle: model.progress.failed
                                ? "This did not finish. Nothing is broken: you can try again."
                                : "You can keep using your Mac. Steam will reopen when done.")
                Spacer()
                if !model.progress.failed {
                    let rows = model.progress.rows
                    Text(verbatim: L("Step %lld of %lld", min(doneCount + 1, rows.count), rows.count))
                        .font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.text2).padding(.top, 8)
                }
            }
            SegmentBar(total: model.progress.rows.count, done: doneCount,
                       running: model.progress.rows.contains { $0.status == .running },
                       failed: model.progress.failed, animate: !reduceMotion)
            RowListCard(items: model.progress.rows) { task in
                TaskRowView(kind: Self.kind(task.status), title: task.title,
                            detail: task.status == .done || task.status == .waiting ? "" : task.detail,
                            trailing: task.seconds.map { L("%lld s", $0) })
            }
            if model.showDetails {
                LogView(text: model.logLines.suffix(Self.visibleLogLines).joined(separator: "\n"))
            }
        } footer: {
            Footer {
                Button("Show details") { model.showDetails.toggle() }.buttonStyle(TextAction())
            } trailing: {
                if model.progress.failed { failedActions } else { cancelButton }
            }
        }
    }

    private var failedActions: some View {
        HStack {
            if let exit = SetupJobPlan.exitAfterFailure(for: model.previewMode) {
                Button("Back") { model.leaveFailedJob(to: exit) }.buttonStyle(OutlineButton())
            } else {
                Button("Restore Steam") {
                    model.previewMode = .restore
                    model.go(.preview)
                }.buttonStyle(OutlineButton())
            }
            Button("Try again") { model.startJob() }.buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
        }
    }

    private var cancelButton: some View {
        Button(model.uninterruptibleStepRunning ? "Please wait…" : "Cancel") { model.presented = .cancel }
            .buttonStyle(OutlineButton()).disabled(model.uninterruptibleStepRunning).keyboardShortcut(.cancelAction)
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
