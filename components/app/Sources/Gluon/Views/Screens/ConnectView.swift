import SwiftUI

struct ConnectView: View {
    @EnvironmentObject var model: AppModel

    /// False when only "Install into Steam" is possible (the Steam.app on this Mac rejects the try-out).
    private var tryOutOffered: Bool { model.tryOutAvailable != false }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenTitle(title: "Connect to Steam",
                        subtitle: tryOutOffered ? "Choose one. Both can be undone."
                                                : "Add Gluon to Steam to play your Windows games.")
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 16) {
                        choiceCard(.install, "Install into Steam",
                                   "Your Windows games in Steam will run with Gluon. You can undo it any time.",
                                   "Changes Steam", "pencil.circle", recommended: tryOutOffered)
                        if tryOutOffered {
                            choiceCard(.compat, "Try it without changing Steam",
                                       "Opens Steam with Gluon from here. Steam.app itself is not modified.",
                                       "Steam.app untouched", "checkmark.shield", recommended: false)
                        }
                    }
                    defaultOption
                    if model.steamChecked && model.steamPath == nil {
                        WarningLabel(text: Text("Steam was not found on this Mac. Go back, install Steam, then check again."))
                    }
                    if let note = model.compatNote { WarningLabel(text: Text(verbatim: note)) }
                }.padding(2)
            }
            Spacer(minLength: 0)
            Footer {
                if model.choice == .install {
                    Text("Steam will be closed and reopened.").font(.system(size: 11)).foregroundColor(T.text3)
                }
            } trailing: {
                HStack {
                    Button("Back") { model.go(.directx) }.buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button { model.continueFromConnect() } label: {
                        Text(model.choice == .install ? "Install into Steam" : "Open Steam")
                    }
                    .buttonStyle(FilledButton()).keyboardShortcut(.defaultAction).disabled(model.steamPath == nil)
                }
            }
        }
    }

    private var defaultOption: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle("Use Gluon for all Windows games", isOn: $model.setDefault)
                .toggleStyle(.checkbox).foregroundColor(T.text1)
            Text("Native Mac games stay native. You can still pick another tool per game.")
                .font(.system(size: 11)).foregroundColor(T.text3).padding(.leading, 20)
            Text("You can change this later on the Home screen.")
                .font(.system(size: 11)).foregroundColor(T.text3).padding(.leading, 20)
        }
    }

    private func choiceCard(_ choice: Choice, _ title: LocalizedStringKey, _ body: LocalizedStringKey,
                            _ tag: LocalizedStringKey, _ icon: String, recommended: Bool) -> some View {
        let selected = model.choice == choice
        return Button { model.choice = choice } label: {
            Card(selected: selected) {
                VStack(alignment: .leading, spacing: 10) {
                    if tryOutOffered {
                        HStack {
                            Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                .foregroundColor(selected ? T.blue : T.text3)
                            Spacer()
                            if recommended { Badge(text: "Recommended", color: T.blue) }
                        }.frame(minHeight: 22)
                    }
                    Text(title).font(.system(size: 17, weight: .semibold)).foregroundColor(T.text1)
                        .multilineTextAlignment(.leading)
                    Text(body).font(.system(size: 13)).foregroundColor(T.text2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Badge(text: tag, icon: icon)
                }.frame(maxWidth: .infinity, minHeight: tryOutOffered ? 150 : 0, alignment: .leading)
            }
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
