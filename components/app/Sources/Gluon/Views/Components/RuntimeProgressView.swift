import SwiftUI
import GluonCore
import GluonKit

/// A runtime download's progress or failure, under the control that started it (Home's game card, Settings).
struct RuntimeProgressView: View {
    @EnvironmentObject var model: AppModel
    let variant: WineVariant

    var body: some View {
        if let download = model.runtimeDownloads[variant] {
            if let error = download.error {
                HStack(spacing: 8) {
                    WarningLabel(text: Text(verbatim: error))
                    Button("Try again") { Task { await model.downloadRuntime(variant) } }.buttonStyle(TextAction())
                }
            } else if let phase = download.phase {
                VStack(alignment: .leading, spacing: 4) {
                    if let fraction = phase.fraction {
                        ProgressView(value: fraction).tint(Theme.blue)
                    } else {
                        ProgressView().progressViewStyle(.linear).tint(Theme.blue)
                    }
                    HStack {
                        Text(verbatim: phase.detail).font(.system(size: 11)).foregroundColor(Theme.text2)
                        Spacer(minLength: 8)
                        Button("Cancel") { model.cancelRuntimeDownload(variant) }.buttonStyle(TextAction(size: 11))
                    }
                }
            }
        }
    }
}
