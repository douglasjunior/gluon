import SwiftUI
import GluonCore
import GluonKit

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

/// Offers a remedy for a game that closed early: its lower DirectX path or the other runtime.
struct RunSuggestionDialog: View {
    @EnvironmentObject var model: AppModel
    let offer: RunSuggestionOffer

    var body: some View {
        Modal(width: 460) {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: offer.heading).font(.system(size: 18, weight: .bold)).foregroundColor(Theme.text1)
                Text(verbatim: offer.message).font(.system(size: 13)).foregroundColor(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: offer.reason).font(.system(size: 13)).foregroundColor(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: offer.undoHint).font(.system(size: 12)).foregroundColor(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button { model.declineOffer(offer) } label: { Text(verbatim: offer.notNowTitle) }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button { model.acceptOffer(offer) } label: { Text(verbatim: offer.acceptTitle) }
                        .buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
                }
            }
        }
    }
}

/// Offers the runtime a game needs for DirectX 12, which the one it was going to run on does not have.
struct RuntimeOfferDialog: View {
    @EnvironmentObject var model: AppModel
    let offer: RuntimeOffer

    var body: some View {
        Modal(width: 460) {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: offer.heading).font(.system(size: 18, weight: .bold)).foregroundColor(Theme.text1)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: offer.message(size: try? model.runtimeRelease(offer.variant).get().size))
                    .font(.system(size: 13)).foregroundColor(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                if let refusal = model.runtimeRefusal(offer.variant) {
                    WarningLabel(text: Text(verbatim: refusal.message)).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button { model.declineRuntimeOffer(offer) } label: { Text(verbatim: offer.notNowTitle) }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button { model.acceptRuntimeOffer(offer) } label: { Text(verbatim: offer.acceptTitle) }
                        .buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
                        .disabled(model.runtimeRefusal(offer.variant) != nil)
                }
            }
        }
    }
}

/// Confirms a change of a game's runtime: each runtime keeps its own copy of the game's Windows files.
struct VariantChangeDialog: View {
    @EnvironmentObject var model: AppModel
    let change: VariantChange

    private var target: WineVariant { change.variant ?? model.defaultVariant(of: change.appId) }

    var body: some View {
        Modal(width: 500) {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: L("Run %@ with %@?", change.gameName, target.title))
                    .font(.system(size: 18, weight: .bold)).foregroundColor(Theme.text1)
                    .fixedSize(horizontal: false, vertical: true)
                Text("""
                Each option keeps its own copy of the game's Windows files. Gluon moves your saves in Documents, \
                Saved Games and AppData over to the one in use.
                """).font(.system(size: 13)).foregroundColor(Theme.text2).fixedSize(horizontal: false, vertical: true)
                WarningLabel(text: Text("""
                Progress the game keeps anywhere else can be lost, unless the game uses Steam Cloud.
                """)).fixedSize(horizontal: false, vertical: true)
                if !model.isInstalled(target) {
                    Text("Gluon downloads it first. The game can start once the download is done.")
                        .font(.system(size: 12)).foregroundColor(Theme.text3)
                }
                HStack {
                    Spacer()
                    Button("Cancel") { model.presented = nil }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Switch") { model.confirmVariantChange(change) }
                        .buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
                }
            }
        }
    }
}

/// Offers the runtime a game runs on, which a program of its Windows needs and which is not downloaded yet.
struct ProgramRuntimeDialog: View {
    @EnvironmentObject var model: AppModel
    let offer: ProgramRuntimeOffer

    var body: some View {
        Modal(width: 460) {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: L("%@ uses %@, which is not downloaded yet.", offer.gameName, offer.variant.title))
                    .font(.system(size: 18, weight: .bold)).foregroundColor(Theme.text1)
                    .fixedSize(horizontal: false, vertical: true)
                Text("""
                Programs in a game's Windows open with the same runtime as the game. \
                Download it, then open the program again.
                """)
                    .font(.system(size: 13)).foregroundColor(Theme.text2).fixedSize(horizontal: false, vertical: true)
                if let refusal = model.runtimeRefusal(offer.variant) {
                    WarningLabel(text: Text(verbatim: refusal.message)).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button("Cancel") { model.presented = nil }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Download") { model.acceptProgramRuntime(offer) }
                        .buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
                        .disabled(model.runtimeRefusal(offer.variant) != nil)
                }
            }
        }
    }
}

/// Says a program did not open, with what the launcher last said and the log.
struct ProgramFailedDialog: View {
    @EnvironmentObject var model: AppModel
    let failure: ProgramFailure

    var body: some View {
        Modal(width: 500) {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: failure.heading).font(.system(size: 18, weight: .bold)).foregroundColor(Theme.text1)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: failure.message).font(.system(size: 13)).foregroundColor(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                if !failure.detail.isEmpty {
                    Text(verbatim: failure.detail).font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Theme.text3).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button("Close") { model.closeProgramFailure(failure) }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Show log") { model.showProgramLog(failure) }
                        .buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
                }
            }
        }
    }
}

/// Confirms a reset of a game's Windows, which goes to the Trash.
struct GameResetDialog: View {
    @EnvironmentObject var model: AppModel
    let reset: GameReset

    var body: some View {
        Modal(width: 500) {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: L("Reset %@'s Windows?", reset.gameName))
                    .font(.system(size: 18, weight: .bold)).foregroundColor(Theme.text1)
                    .fixedSize(horizontal: false, vertical: true)
                Text("""
                The game's local saves and settings, and the programs installed in its Windows (such as its launcher), \
                are removed. The next time the game starts, it builds its Windows again, as on the first run.
                """).font(.system(size: 13)).foregroundColor(Theme.text2).fixedSize(horizontal: false, vertical: true)
                Text("""
                It goes to the Trash, so you can get it back. Games that use Steam Cloud get their saves back from \
                the cloud on the next start.
                """).font(.system(size: 13)).foregroundColor(Theme.text2).fixedSize(horizontal: false, vertical: true)
                WarningLabel(text: Text("""
                Progress the game keeps only on this Mac is lost, unless you restore it from the Trash.
                """)).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Cancel") { model.presented = nil }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Reset") { model.confirmReset(reset) }.buttonStyle(FilledButton(color: Theme.danger))
                }
            }
        }
    }
}

/// What the user has to do themselves for a game to work, shown when the game starts (ADR 0071).
struct GameTipsDialog: View {
    @EnvironmentObject var model: AppModel
    let offer: TipsOffer

    var body: some View {
        Modal(width: 480) {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: L("Before you play %@", offer.gameName))
                    .font(.system(size: 18, weight: .bold)).foregroundColor(Theme.text1)
                    .fixedSize(horizontal: false, vertical: true)
                GameTipList(tips: offer.tips)
                Text("The game keeps starting meanwhile. You can read this again on the game's card in Home.")
                    .font(.system(size: 12)).foregroundColor(Theme.text3).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Close") { model.closeTips(offer) }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Got it, don't show again") { model.dismissTips(offer) }
                        .buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
                }
            }
        }
    }
}

/// A game's tips, one per line.
struct GameTipList: View {
    let tips: [GameTip]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(tips, id: \.id) { tip in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "lightbulb.fill").font(.system(size: 12)).foregroundColor(Theme.warn)
                    Text(verbatim: L(tip.text)).font(.system(size: 13)).foregroundColor(Theme.text1)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// A game's tips, opened from its card: only to read.
struct GameTipsListDialog: View {
    @EnvironmentObject var model: AppModel
    let offer: TipsOffer

    var body: some View {
        Modal(width: 480) {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: L("Tips for %@", offer.gameName))
                    .font(.system(size: 18, weight: .bold)).foregroundColor(Theme.text1)
                    .fixedSize(horizontal: false, vertical: true)
                GameTipList(tips: offer.tips)
                HStack {
                    Spacer()
                    Button("Close") { model.presented = nil }
                        .buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
                }
            }
        }
    }
}
