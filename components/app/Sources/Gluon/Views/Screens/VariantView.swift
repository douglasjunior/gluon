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
            HStack(alignment: .top, spacing: 16) {
                ForEach(WineVariant.allCases, id: \.self) { variant in VariantCard(variant: variant) }
            }.fixedSize(horizontal: false, vertical: true)
            Text("If a game has problems, try it with the other one from the Gluon window.")
                .font(.system(size: 12)).foregroundColor(Theme.text2)
            Spacer(minLength: 0)
            Footer {
                if let hint = downloadHint {
                    Text(verbatim: hint).font(.system(size: 11)).foregroundColor(Theme.text3)
                }
            } trailing: {
                HStack {
                    Button("Back") { model.go(.welcome) }.buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Continue") { model.go(.check) }.buttonStyle(FilledButton())
                        .keyboardShortcut(.defaultAction).disabled(model.setupVariant == nil)
                }
            }
        }
    }

    private var downloadHint: String? {
        guard let variant = model.setupVariant, !(model.runtimeStatus[variant]?.isUpToDate ?? false),
              let release = model.catalog?.release(for: variant) else { return nil }
        return L("Gluon downloads it during setup (%@).", RuntimeSize.text(release.size))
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
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.buttonStyle(.plain).disabled(note != nil).opacity(note == nil ? 1 : 0.55)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
