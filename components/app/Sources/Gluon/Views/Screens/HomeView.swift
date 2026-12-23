import SwiftUI
import GluonCore
import GluonKit

struct HomeView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            left.frame(width: 360)
            right
        }
    }

    // MARK: Text derived from the mode, the default choice and whether try-out still works

    private var status: String {
        switch model.state.steamMode {
        case .installed?: return L("Installed in Steam")
        case .compatibility?: return model.tryOutBroken ? L("Steam was updated") : L("Try-out mode")
        case nil: return L("Not connected to Steam yet")
        }
    }

    private var steamCardText: LocalizedStringKey {
        switch model.state.steamMode {
        case .installed?: return "Installed. Steam opens with Gluon every time."
        case .compatibility?:
            return model.tryOutBroken ? "Steam updated itself. Install Gluon again to keep using it."
                                      : "Try-out: open Steam from here."
        case nil: return "Not connected. Choose to connect."
        }
    }

    private var gameTag: LocalizedStringKey? {
        switch model.state.steamMode {
        case .installed?: return "Runs with Gluon"
        case .compatibility?: return model.tryOutBroken ? nil : "Runs with Gluon when Steam is opened from here"
        case nil: return nil
        }
    }

    private var directXSubtitle: LocalizedStringKey {
        if model.gptkImported { return "Ready" }
        return model.state.gptkPostponed ? "Postponed. These games won't start yet." : "Needs setup"
    }

    // MARK: Left column: status cards and the main action

    /// The title and the main actions stay in place; the cards between them scroll when they outgrow the window (a
    /// compatibility notice, a pending default, a larger text size).
    private var left: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Gluon").font(.system(size: 34, weight: .bold)).foregroundColor(Theme.text1)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: status).font(.system(size: 13)).foregroundColor(Theme.text2)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) { statusCards }
            }
            mainActions
            if model.steamChecked && !model.steamAvailable {
                WarningLabel(text: Text("Steam was not found on this Mac. Install Steam, then reopen Gluon."))
            } else if model.state.steamMode != .compatibility, let checked = model.state.lastCheck {
                Text(verbatim: L("Last checked %@", Self.relative(checked)))
                    .font(.system(size: 11)).foregroundColor(Theme.text3)
            }
        }.padding(.bottom, 24)
    }

    /// The notice reports what the installed enabler found, so it gives way while that enabler is another build's.
    @ViewBuilder private var statusCards: some View {
        if model.needsSetupAgain { setUpAgainCard }
        actionCard(ActionCardModel(icon: "cube.transparent", title: "DirectX 12", subtitle: directXSubtitle,
                                   warn: !model.gptkImported,
                                   button: model.gptkImported ? nil : "Add")) { model.go(.directx) }
        actionCard(ActionCardModel(icon: "gamecontroller", title: "Steam connection", subtitle: steamCardText,
                                   warn: model.tryOutBroken, button: nil)) {
            model.choice = .install
            model.go(.connect)
        }
        if !model.needsSetupAgain, let notice = model.steamCompatibilityNotice { compatibilityNoticeCard(notice) }
        if model.state.steamMode != nil && !model.tryOutBroken { defaultToggle }
    }

    @ViewBuilder private var mainActions: some View {
        if model.tryOutBroken {
            Button { model.installFromHome() } label: {
                Label("Install into Steam", systemImage: "arrow.down.circle").frame(maxWidth: .infinity)
            }.buttonStyle(FilledButton(height: 52)).keyboardShortcut(.defaultAction).disabled(!model.steamAvailable)
        } else {
            if model.state.steamMode == .compatibility {
                HStack(spacing: 12) {
                    Text("Then Steam always opens with Gluon.").font(.system(size: 11)).foregroundColor(Theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Install into Steam") { model.installFromHome() }
                        .buttonStyle(OutlineButton()).disabled(!model.steamAvailable)
                }
            }
            Button { model.openSteam() } label: {
                Label("Open Steam", systemImage: "arrow.up.forward.app").frame(maxWidth: .infinity)
            }
            .buttonStyle(FilledButton(color: Theme.green, label: Theme.bgWindow, height: 52))
            .keyboardShortcut(.defaultAction).disabled(!model.steamAvailable)
        }
    }

    private var defaultToggle: some View {
        let disabled = model.defaultBusy || model.modalOpen
        return Card {
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Use Gluon for all Windows games",
                       isOn: Binding(get: { model.state.defaultForWindowsGames },
                                     set: { model.requestGlobalDefault($0) }))
                    .toggleStyle(.checkbox).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text1)
                    .disabled(disabled)
                Text("When on, games set to \"Default\" in their Properties → Compatibility use Gluon.")
                    .font(.system(size: 12)).foregroundColor(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 20)
                if model.defaultPending {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Takes effect the next time you open Steam from Gluon.")
                            .font(.system(size: 12)).foregroundColor(Theme.text2)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Restart Steam now") { model.restartSteamToApplyDefault() }
                            .buttonStyle(TextAction()).disabled(disabled)
                    }.padding(.leading, 20)
                }
                if let note = model.homeNote { WarningLabel(text: Text(verbatim: note)).padding(.leading, 20) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var setUpAgainCard: some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 20))
                    .foregroundColor(Theme.warn).frame(width: 28)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Gluon was updated").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text1)
                    Text("Steam still has the previous version.").font(.system(size: 12)).foregroundColor(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("""
                        Setting up again resets Gluon's settings and per-game choices; your games, saves, downloaded \
                        runtimes and the Game Porting Toolkit are kept.
                        """)
                        .font(.system(size: 12)).foregroundColor(Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Set up again") { model.setUpAgain() }.buttonStyle(FilledButton())
                        .disabled(model.modalOpen)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func compatibilityNoticeCard(_ notice: SteamCompatibilityNotice) -> some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 20))
                    .foregroundColor(Theme.warn).frame(width: 28)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: notice.localizedTitle).font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.text1)
                    Text(verbatim: notice.localizedSummary).font(.system(size: 12)).foregroundColor(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: notice.localizedDetail).font(.system(size: 12)).foregroundColor(Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Check for updates") { model.checkForUpdates() }
                        .buttonStyle(TextAction())
                }
                Spacer(minLength: 0)
            }
        }
    }

    private struct ActionCardModel {
        let icon: String
        let title: LocalizedStringKey
        let subtitle: LocalizedStringKey
        let warn: Bool
        let button: LocalizedStringKey?
    }

    private func actionCard(_ item: ActionCardModel, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Card {
                HStack(spacing: 12) {
                    Image(systemName: item.warn ? "exclamationmark.triangle.fill" : item.icon)
                        .font(.system(size: 20))
                        .foregroundColor(item.warn ? Theme.warn : Theme.text2).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text1)
                            .lineLimit(1).layoutPriority(2)
                        Text(item.subtitle).font(.system(size: 12))
                            .foregroundColor(item.warn ? Theme.warn : Theme.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if let button = item.button {
                        Text(button).font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                            .padding(.horizontal, 12).padding(.vertical, 4).background(Capsule().fill(Theme.blue))
                    }
                    Image(systemName: "chevron.right").foregroundColor(Theme.text3)
                }
            }
        }.buttonStyle(.plain)
    }

    // MARK: Right column: the games

    private var right: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionLabel(text: "Your games")
                Spacer()
                Button { model.syncHome() } label: { Label("Refresh list", systemImage: "arrow.clockwise") }
                    .buttonStyle(TextAction())
            }
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(model.pendingRuntimes) { PendingRuntimeCard(pending: $0) }
                    if model.games.isEmpty {
                        emptyGames
                    } else {
                        ForEach(model.games) { game in GameCard(game: game, tag: gameTag) }
                    }
                }
            }
            footer
        }
    }

    private var emptyGames: some View {
        Card {
            VStack(spacing: 8) {
                Image(systemName: "gamecontroller").font(.system(size: 26)).foregroundColor(Theme.text3)
                Text("No games yet").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text1)
                Text("Open Steam, pick a Windows game and press Play. It shows up here after it runs with Gluon.")
                    .font(.system(size: 13)).foregroundColor(Theme.text2).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity).padding(.vertical, 12)
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            if !model.games.isEmpty {
                let totalBytes = model.games.compactMap(\.sizeOnDisk).reduce(0, +)
                Text(verbatim: L("Your games use %@", ByteCountFormatter.string(fromByteCount: totalBytes,
                                                                                countStyle: .file)))
                Text(verbatim: "·")
            }
            Button("Check for updates") { model.checkForUpdates() }
                .buttonStyle(TextAction(size: 11))
            Text(verbatim: "·")
            Button("Report a problem") { model.presented = .reportProblem }
                .buttonStyle(TextAction(size: 11))
        }.font(.system(size: 11)).foregroundColor(Theme.text3).padding(.bottom, 24)
    }

    // MARK: Formatting

    static func subtitle(_ game: GameEntry) -> String {
        var parts: [String] = []
        if let played = game.lastPlayed { parts.append(L("Last played %@", relative(played))) }
        if let size = game.sizeOnDisk {
            parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
        }
        return parts.joined(separator: " · ")
    }

    static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
