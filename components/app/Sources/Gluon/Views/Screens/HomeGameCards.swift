import SwiftUI
import UniformTypeIdentifiers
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
                    tipsRow
                    variantRow
                    programsRow
                    resetRow
                    if let state = model.gameStates[game.id], let lower = state.lower {
                        lowerDirectXRow(state: state, lower: lower)
                    }
                }
                Spacer()
            }
        }
    }

    /// What the user has to do themselves for this game, in a dialog.
    @ViewBuilder private var tipsRow: some View {
        if !GameTips.tips(for: game.id).isEmpty {
            OptionRow(title: Text("Tips"), caption: Text("What only you can do for this game to work.")) {
                Button { model.showTips(appId: game.id, gameName: game.name) } label: {
                    Label("Show tips", systemImage: "lightbulb")
                }.buttonStyle(OutlineButton()).fixedSize().disabled(model.modalOpen)
            }.padding(.top, 6)
        }
    }

    /// The runtime this game runs on, and the download of one it was switched to.
    private var variantRow: some View {
        let selection = Binding<WineVariant?>(get: { model.gameStates[game.id]?.variant },
                                              set: { model.requestVariant($0, appId: game.id, gameName: game.name) })
        return VStack(alignment: .leading, spacing: 4) {
            OptionRow(title: Text("Runs with"), caption: Text("If a game has problems, try the other option.")) {
                Picker(selection: selection) {
                    Text(verbatim: L("Default: %@", model.defaultVariant(of: game.id).title)).tag(WineVariant?.none)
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

    /// The programs installed in the game's Windows, such as its launcher, and any other program in it. Hidden for a
    /// game that never ran, which has no Windows yet.
    @ViewBuilder private var programsRow: some View {
        if model.hasPrefix(game.id) {
            let programs = model.programs[game.id] ?? []
            let caption = Text("Open a program installed in this game's Windows, such as its launcher's settings.")
            OptionRow(title: Text("Other programs"), caption: caption) {
                Menu(model.gamesWithProgramRunning.contains(game.id) ? L("Running") : L("Open...")) {
                    ForEach(programs) { program in
                        Button { open(program.url, title: program.title) } label: {
                            Text(verbatim: menuTitle(program))
                        }
                    }
                    if !programs.isEmpty { Divider() }
                    Button("Other program...") { chooseProgram() }
                }.fixedSize().disabled(model.modalOpen || model.gamesWithProgramRunning.contains(game.id))
            }.padding(.top, 6)
        }
    }

    /// Starts the game's Windows over, for a game that has one.
    @ViewBuilder private var resetRow: some View {
        if model.hasPrefix(game.id) {
            let caption = Text("""
            Starts over as if the game never ran here: the next start builds it again and Steam Cloud brings the saves \
            back. It goes to the Trash.
            """)
            OptionRow(title: Text("Reset this game's Windows"), caption: caption) {
                Button("Reset...") { model.requestReset(appId: game.id, gameName: game.name) }
                    .buttonStyle(OutlineButton()).fixedSize().disabled(model.modalOpen)
            }.padding(.top, 6)
        }
    }

    private func menuTitle(_ program: PrefixProgram) -> String {
        program.folder.map { "\(program.title) (\($0))" } ?? program.title
    }

    private func open(_ file: URL, title: String) {
        model.openProgram(file, title: title, appId: game.id, gameName: game.name)
    }

    /// A file picker in the game's Windows, for a program that made no shortcut.
    private func chooseProgram() {
        let panel = NSOpenPanel()
        panel.message = L("Choose a program in %@'s Windows", game.name)
        panel.allowedContentTypes = [UTType(filenameExtension: "exe")].compactMap { $0 }
        panel.directoryURL = model.programPickerFolder(appId: game.id)
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let file = panel.url else { return }
        open(file, title: file.deletingPathExtension().lastPathComponent)
    }

    /// Only for games whose executable names more than one Direct3D generation.
    private func lowerDirectXRow(state: GameState, lower: DirectXVersion) -> some View {
        let caption = Text("Try it if the game closes early or misbehaves. It applies the next time the game starts.")
        return OptionRow(title: Text(verbatim: RunSuggestionOffer.switchTitle(lower: lower)), caption: caption) {
            Toggle(isOn: Binding(get: { state.useLowerDirectX },
                                 set: { model.setLowerDirectX($0, appId: game.id) })) { Text(verbatim: game.name) }
                .labelsHidden().toggleStyle(.switch).tint(Theme.blue)
        }.padding(.top, 6)
    }
}

/// A per-game option: a title and caption with its control on the right, or under them when the control leaves the
/// text too little room (a runtime menu sizes itself to its longest entry), so the text is never squeezed.
private struct OptionRow<Control: View>: View {
    let title: Text
    let caption: Text
    @ViewBuilder var control: Control

    var body: some View {
        OptionRowLayout {
            VStack(alignment: .leading, spacing: 2) {
                title.font(.system(size: 13)).foregroundColor(Theme.text1)
                caption.font(.system(size: 11)).foregroundColor(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            control
        }
    }
}

/// Places its two subviews, a label and a control at its ideal size, side by side when the label keeps at least
/// `minLabelWidth`, otherwise the control under the label.
private struct OptionRowLayout: Layout {
    var minLabelWidth: CGFloat = 220
    var spacing: CGFloat = 12
    var stackedSpacing: CGFloat = 6

    private struct Frames {
        var label: CGRect
        var control: CGRect
        var size: CGSize { CGSize(width: max(label.maxX, control.maxX), height: max(label.maxY, control.maxY)) }
    }

    private func frames(width proposed: CGFloat?, _ subviews: Subviews) -> Frames {
        let label = subviews[0], control = subviews[1]
        let controlSize = control.sizeThatFits(.unspecified)
        let width = proposed ?? label.sizeThatFits(.unspecified).width + spacing + controlSize.width
        let labelWidth = width - spacing - controlSize.width
        if labelWidth >= minLabelWidth {
            let labelSize = label.sizeThatFits(ProposedViewSize(width: labelWidth, height: nil))
            let height = max(labelSize.height, controlSize.height)
            return Frames(label: CGRect(origin: CGPoint(x: 0, y: (height - labelSize.height) / 2), size: labelSize),
                          control: CGRect(origin: CGPoint(x: width - controlSize.width,
                                                          y: (height - controlSize.height) / 2),
                                          size: controlSize))
        }
        let labelSize = label.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let controlWidth = min(controlSize.width, width)
        return Frames(label: CGRect(origin: .zero, size: labelSize),
                      control: CGRect(x: 0, y: labelSize.height + stackedSpacing,
                                      width: controlWidth, height: controlSize.height))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = frames(width: proposal.width, subviews).size
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let placed = frames(width: bounds.width, subviews)
        subviews[0].place(at: CGPoint(x: bounds.minX + placed.label.minX, y: bounds.minY + placed.label.minY),
                          proposal: ProposedViewSize(placed.label.size))
        subviews[1].place(at: CGPoint(x: bounds.minX + placed.control.minX, y: bounds.minY + placed.control.minY),
                          proposal: ProposedViewSize(placed.control.size))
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
