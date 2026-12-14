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
        }.onAppear { model.refreshRuntimeSizes() }
    }

    private func row(_ variant: WineVariant) -> some View {
        let status = model.runtimeStatus[variant] ?? .notInstalled
        let busy = model.runtimeDownloads[variant]?.phase != nil
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Text(verbatim: variant.title).font(.system(size: 13)).foregroundColor(Theme.text1)
                Text(verbatim: variant.unsupportedNote(on: model.macOS) ?? statusText(variant, status))
                    .font(.system(size: 12)).foregroundColor(status == .outdated ? Theme.warn : Theme.text2)
                Spacer(minLength: 8)
                if !busy { actions(variant, status) }
            }
            RuntimeProgressView(variant: variant)
        }
    }

    @ViewBuilder private func actions(_ variant: WineVariant, _ status: RuntimeStatus) -> some View {
        let linked = model.runtimeStore.installed(variant)?.isLinked ?? false
        switch status {
        case .notInstalled:
            Button("Download") { Task { await model.downloadRuntime(variant) } }
                .buttonStyle(OutlineButton())
                .disabled(model.catalog?.release(for: variant) == nil || !model.isSupported(variant))
        case .outdated:
            Button("Update") { Task { await model.downloadRuntime(variant) } }.buttonStyle(OutlineButton())
                .disabled(!model.isSupported(variant))
            removeButton(variant)
        case .current:
            if !linked { removeButton(variant) }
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
        case .current:
            if model.runtimeStore.installed(variant)?.isLinked ?? false { return L("Development build") }
            return model.runtimeSizes[variant].map { L("Installed · %@", RuntimeSize.text($0)) } ?? L("Installed")
        }
    }
}
