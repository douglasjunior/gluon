import SwiftUI
import GluonCore
import GluonKit

/// Setup's first step: the runtime games use unless they choose another.
struct VariantView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenTitle(title: "How should your games run?",
                        subtitle: "Pick the default. You can change it for each game later.")
            // The row takes the taller card's height and every card fills it, so the choices line up.
            HStack(alignment: .top, spacing: 16) {
                ForEach(WineVariant.allCases, id: \.self) { variant in VariantCard(variant: variant) }
            }.fixedSize(horizontal: false, vertical: true)
            Text("If a game has problems, try it with the other one from the Gluon window.")
                .font(.system(size: 12)).foregroundColor(Theme.text2)
            Spacer(minLength: 0)
            Footer {
                if let variant = model.setupVariant, !(model.runtimeStatus[variant]?.isUpToDate ?? false) {
                    downloadHint(variant)
                }
            } trailing: {
                HStack {
                    Button("Back") { model.goToPreviousSetupStep(before: .variant) }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Continue") { model.goToNextSetupStep(after: .variant) }.buttonStyle(FilledButton())
                        .keyboardShortcut(.defaultAction)
                        .disabled(!(model.setupVariant.map(model.canProvide) ?? false))
                }
            }
        }
    }

    /// What setup does to get the chosen runtime, or why it cannot get it.
    @ViewBuilder private func downloadHint(_ variant: WineVariant) -> some View {
        switch model.runtimeRelease(variant) {
        case .success(let release):
            Text(verbatim: L("Gluon downloads it during setup (%@).", RuntimeSize.text(release.size)))
                .font(.system(size: 11)).foregroundColor(Theme.text3)
        case .failure(.catalogUnavailable) where model.catalog == nil && model.catalogFailure == nil:
            Text("Getting the list of runtimes…").font(.system(size: 11)).foregroundColor(Theme.text3)
        case .failure(let refusal):
            HStack(spacing: 8) {
                WarningLabel(text: Text(verbatim: refusal.message)).fixedSize(horizontal: false, vertical: true)
                if refusal == .catalogUnavailable {
                    Button("Try again") { Task { await model.refreshCatalog() } }.buttonStyle(TextAction())
                        .disabled(model.catalogRefreshing)
                }
            }
        }
    }
}

/// A radio card for one runtime.
private struct VariantCard: View {
    @EnvironmentObject var model: AppModel
    let variant: WineVariant

    var body: some View {
        let selected = model.setupVariant == variant
        let note = variant.unsupportedNote(on: model.macOS)
        Button { model.setupVariant = variant } label: {
            Card(selected: selected) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                            .foregroundColor(selected ? Theme.blue : Theme.text3)
                        Spacer()
                        if let text = note ?? variant.badge {
                            Badge(verbatim: text, color: note != nil ? Theme.warn : Theme.bgRaised)
                        }
                    }.frame(minHeight: 22)
                    Text(verbatim: variant.title).font(.system(size: 17, weight: .semibold))
                        .foregroundColor(Theme.text1)
                    Text(verbatim: variant.summary).font(.system(size: 13)).foregroundColor(Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(variant.traits, id: \.self) { trait in
                            Label { Text(verbatim: trait) } icon: {
                                Image(systemName: "circle.fill").font(.system(size: 4))
                            }
                        }
                    }.font(.system(size: 12)).foregroundColor(Theme.text2)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }.buttonStyle(.plain).disabled(note != nil).opacity(note == nil ? 1 : 0.55)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
