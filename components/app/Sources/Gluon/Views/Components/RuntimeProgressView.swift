import SwiftUI
import GluonCore
import GluonKit

/// A runtime download's progress or failure, or why an update or removal was refused, under the control that
/// started it (Home's game card, Settings).
struct RuntimeProgressView: View {
    @EnvironmentObject var model: AppModel
    let variant: WineVariant

    var body: some View {
        switch model.runtimeDownloads[variant] {
        case .failed(let failure):
            HStack(spacing: 8) {
                WarningLabel(text: Text(verbatim: failure.message)).fixedSize(horizontal: false, vertical: true)
                if failure.canRetry {
                    Button("Try again") { Task { await model.downloadRuntime(variant) } }.buttonStyle(TextAction())
                }
            }
        case .preparing:
            progress(fraction: nil, detail: L("Getting ready…"))
        case .running(let phase):
            progress(fraction: phase.fraction, detail: phase.detail)
        case nil:
            EmptyView()
        }
    }

    private func progress(fraction: Double?, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let fraction {
                ProgressView(value: fraction).tint(Theme.blue)
            } else {
                ProgressView().progressViewStyle(.linear).tint(Theme.blue)
            }
            HStack {
                Text(verbatim: detail).font(.system(size: 11)).foregroundColor(Theme.text2)
                Spacer(minLength: 8)
                Button("Cancel") { model.cancelRuntimeDownload(variant) }.buttonStyle(TextAction(size: 11))
            }
        }
    }
}
