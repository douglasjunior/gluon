import SwiftUI
import GluonCore
import GluonKit

/// A game on Home: its name and size, how it runs, and the per-game options (runtime, lower DirectX).
struct GameCard: View {
    @EnvironmentObject var model: AppModel
    let game: GameEntry
    /// "Runs with Gluon" or its try-out wording; nil hides the badge.
    let tag: LocalizedStringKey?

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: game.name).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text1)
                    Text(verbatim: HomeView.subtitle(game)).font(.system(size: 12)).foregroundColor(Theme.text2)
                    if let tag { Badge(text: tag, icon: "checkmark.circle") }
                    variantRow
                    if let state = model.gameStates[game.id], let lower = state.lower {
                        lowerDirectXRow(state: state, lower: lower)
                    }
                }
                Spacer()
            }
        }
    }

    /// The runtime this game runs on, and the download of one it was switched to.
    private var variantRow: some View {
        let selection = Binding<WineVariant?>(get: { model.gameStates[game.id]?.variant },
                                              set: { model.requestVariant($0, appId: game.id, gameName: game.name) })
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Runs with").font(.system(size: 13)).foregroundColor(Theme.text1)
                    Text("If a game has problems, try the other option.")
                        .font(.system(size: 11)).foregroundColor(Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Picker(selection: selection) {
                    Text(verbatim: L("Default (%@)", model.defaultVariant(of: game.id).title)).tag(WineVariant?.none)
                    ForEach(WineVariant.allCases, id: \.self) { variant in
                        Text(verbatim: variant.menuTitle(on: model.macOS, requirement: model.requirement(of: game.id)))
                            .tag(WineVariant?.some(variant))
                            .disabled(!model.canChoose(variant, appId: game.id))
                    }
                } label: { Text(verbatim: game.name) }
                    .labelsHidden().pickerStyle(.menu).fixedSize().disabled(model.modalOpen)
            }
            RuntimeProgressView(variant: model.effectiveVariant(of: game.id))
        }.padding(.top, 6)
    }

    /// Only for games whose executable names more than one Direct3D generation.
    private func lowerDirectXRow(state: GameState, lower: DirectXVersion) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: RunSuggestionOffer.switchTitle(lower: lower))
                    .font(.system(size: 13)).foregroundColor(Theme.text1)
                Text("Try it if the game closes early or misbehaves. It applies the next time the game starts.")
                    .font(.system(size: 11)).foregroundColor(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle(isOn: Binding(get: { state.useLowerDirectX },
                                 set: { model.setLowerDirectX($0, appId: game.id) })) { Text(verbatim: game.name) }
                .labelsHidden().toggleStyle(.switch).tint(Theme.blue)
        }.padding(.top, 6)
    }
}

/// The launcher stopped games because the runtime they need is not installed.
struct PendingRuntimeCard: View {
    @EnvironmentObject var model: AppModel
    let pending: PendingRuntime

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 20)).foregroundColor(Theme.blue)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: L("%@ needs %@", ListFormatter.localizedString(byJoining: model.gameNames(pending)),
                                     pending.variant.title))
                        .font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text1)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Gluon has to download it before the game can start.")
                        .font(.system(size: 12)).foregroundColor(Theme.text2)
                    if model.runtimeDownloads[pending.variant] == nil {
                        HStack(spacing: 12) {
                            Button("Download") { model.acceptPendingRuntime(pending.variant) }
                                .buttonStyle(FilledButton(height: 28))
                            Button("Not now") { model.dismissPendingRuntime(pending.variant) }
                                .buttonStyle(TextAction())
                        }
                    }
                    RuntimeProgressView(variant: pending.variant)
                }
                Spacer(minLength: 0)
            }
        }
    }
}
