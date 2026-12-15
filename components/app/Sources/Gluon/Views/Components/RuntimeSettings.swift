import SwiftUI
import GluonCore
import GluonKit

/// Settings' runtimes: the default for games without their own choice, and each runtime with its state and actions.
struct RuntimeSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Default for games").foregroundColor(Theme.text1)
                    Text("Games set to Default on the Home screen use it.")
                        .font(.system(size: 12)).foregroundColor(Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Picker(selection: Binding(get: { model.defaultVariant }, set: { model.chooseDefaultVariant($0) })) {
                    ForEach(WineVariant.allCases, id: \.self) { variant in
                        Text(verbatim: variant.title).tag(variant).disabled(!model.isSupported(variant))
                    }
                } label: { Text("Default for games") }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            ForEach(WineVariant.allCases, id: \.self) { variant in row(variant) }
            if model.catalogUnavailable { catalogRetry }
        }.onAppear { model.refreshRuntimeSizes() }
    }

    private func row(_ variant: WineVariant) -> some View {
        let status = model.runtimeStatus[variant] ?? .notInstalled
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Text(verbatim: variant.title).font(.system(size: 13)).foregroundColor(Theme.text1)
                Text(verbatim: variant.unsupportedNote(on: model.macOS) ?? statusText(variant, status))
                    .font(.system(size: 12)).foregroundColor(status == .outdated ? Theme.warn : Theme.text2)
                Spacer(minLength: 8)
                if !model.runtimeDownloads.isBusy(variant) { actions(variant, status) }
            }
            if let note = model.runtimeNote(variant) {
                WarningLabel(text: Text(verbatim: note)).fixedSize(horizontal: false, vertical: true)
            }
            RuntimeProgressView(variant: variant)
        }
    }

    /// No catalog could be had: the runtimes cannot be downloaded until one is.
    private var catalogRetry: some View {
        HStack(spacing: 8) {
            WarningLabel(text: Text(verbatim: RuntimeInstallFailure.catalogUnavailable.message))
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") { Task { await model.refreshCatalog() } }.buttonStyle(TextAction())
                .disabled(model.catalogRefreshing)
        }
    }

    @ViewBuilder private func actions(_ variant: WineVariant, _ status: RuntimeStatus) -> some View {
        switch status {
        case .notInstalled:
            Button("Download") { Task { await model.downloadRuntime(variant) } }
                .buttonStyle(OutlineButton())
                .disabled(model.runtimeRefusal(variant) != nil || !model.isSupported(variant))
        case .outdated:
            Button("Update") { Task { await model.downloadRuntime(variant) } }.buttonStyle(OutlineButton())
                .disabled(model.runtimeRefusal(variant) != nil || !model.isSupported(variant))
            removeButton(variant)
        case .current:
            removeButton(variant)
        case .linked:
            EmptyView()
        }
    }

    /// The default runtime stays: games that use the default would have nothing to run on.
    private func removeButton(_ variant: WineVariant) -> some View {
        Button("Remove") { model.removeRuntime(variant) }
            .buttonStyle(OutlineButton(tint: Theme.danger)).disabled(variant == model.defaultVariant)
            .help(variant == model.defaultVariant ? Text("Choose another default first.") : Text("Remove"))
    }

    private func statusText(_ variant: WineVariant, _ status: RuntimeStatus) -> String {
        switch status {
        case .notInstalled: return L("Not installed")
        case .outdated: return L("Update available")
        case .linked: return L("Development build")
        case .current:
            return model.runtimeSizes[variant].map { L("Installed · %@", RuntimeSize.text($0)) } ?? L("Installed")
        }
    }
}
