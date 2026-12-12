import SwiftUI
import GluonCore

/// Asks which Steam.app to use when more than one copy was found.
struct SteamChoiceDialog: View {
    @EnvironmentObject var model: AppModel
    @State private var selection: String?

    var body: some View {
        Modal {
            VStack(alignment: .leading, spacing: 12) {
                Text("Which Steam should Gluon use?")
                    .font(.system(size: 20, weight: .bold)).foregroundColor(Theme.text1)
                Text("Gluon found more than one copy of Steam on this Mac. Pick the one you use.")
                    .font(.system(size: 13)).foregroundColor(Theme.text2)
                ForEach(model.steamInstalls) { install in option(install) }
                HStack {
                    Spacer()
                    Button("Cancel") { model.presented = nil }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Continue") {
                        model.selectedSteam = selection
                        model.steamPicked = true
                        model.presented = nil
                        model.continueFromConnect()
                    }
                    .buttonStyle(FilledButton()).disabled(selection == nil).keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private func option(_ install: SteamInstall) -> some View {
        let selected = selection == install.path
        return Button { if install.exists { selection = install.path } } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(verbatim: install.path).foregroundColor(install.exists ? Theme.text1 : Theme.text3)
                    Text(install.exists ? "Found" : "Not found on this Mac")
                        .font(.system(size: 11)).foregroundColor(Theme.text3)
                }
                Spacer()
            }
            .padding(12).background(RoundedRectangle(cornerRadius: 10).fill(Theme.bgRaised.opacity(0.5)))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(selected ? Theme.blue : Theme.borderSubtle, lineWidth: selected ? 2 : 1))
        }.buttonStyle(.plain).disabled(!install.exists)
    }
}

/// Shown when macOS blocks Gluon from changing Steam.app (App Management permission).
struct AppManagementDialog: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Modal(width: 560) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "lock.shield.fill").font(.system(size: 22)).foregroundColor(Theme.warn)
                    Text("Gluon needs permission to change Steam.").font(.system(size: 18, weight: .bold))
                        .foregroundColor(Theme.text1)
                }
                Text("macOS asks you to allow this once. It only takes a moment.")
                    .font(.system(size: 13)).foregroundColor(Theme.text2)
                VStack(alignment: .leading, spacing: 4) {
                    Text("1. Click Open System Settings below (Privacy & Security › App Management).")
                    Text("2. Turn on the switch next to Gluon (or click + and add Gluon from Applications).")
                    Text("3. Come back here and try again.")
                }.font(.system(size: 13)).foregroundColor(Theme.text1).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Close") { model.presented = nil }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Open System Settings") { NSWorkspace.shared.open(AppLinks.appManagementSettings) }
                        .buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
                }.padding(.top, 4)
            }
        }
    }
}

/// Offers the lower DirectX path when notifications are not allowed.
struct DirectXOfferDialog: View {
    @EnvironmentObject var model: AppModel
    let offer: DirectXOffer

    var body: some View {
        Modal(width: 460) {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: offer.gameName).font(.system(size: 18, weight: .bold)).foregroundColor(Theme.text1)
                Text(verbatim: offer.message).font(.system(size: 13)).foregroundColor(Theme.text2)
                Text("""
                    Gluon can start this game in the lower DirectX from now on. \
                    You can change it on the game's card.
                    """)
                    .font(.system(size: 13)).foregroundColor(Theme.text2)
                HStack {
                    Spacer()
                    Button { model.declineOffer(appId: offer.id) } label: { Text(verbatim: offer.notNowTitle) }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button { model.acceptOffer(appId: offer.id) } label: { Text(verbatim: offer.useTitle) }
                        .buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
                }
            }
        }
    }
}
