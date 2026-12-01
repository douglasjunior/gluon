import SwiftUI
import UniformTypeIdentifiers
import GluonCore

// MARK: Welcome
struct WelcomeView: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            AppIconView().frame(width: 96, height: 96)
            Text("Play your Windows games on your Mac").font(.system(size: 32, weight: .bold)).foregroundColor(T.text1)
                .multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            Text("Steam games run through Gluon. Setup takes a couple of minutes.")
                .font(.system(size: 14)).foregroundColor(T.text2).multilineTextAlignment(.center)
            Button { m.go(.check) } label: { Label("Set up", systemImage: "arrow.down.circle") }
                .buttonStyle(FilledButton(height: 44)).keyboardShortcut(.defaultAction).padding(.top, 10)
            VStack(spacing: 4) {
                Text("Needs Steam and about 2 GB of free space")
                Text("Nothing changes in Steam until you choose.")
            }.font(.system(size: 11)).foregroundColor(T.text3).padding(.top, 8)
            Spacer()
        }.padding(.horizontal, 60)
    }
}

// MARK: Check
struct CheckView: View {
    @EnvironmentObject var m: AppModel
    func title(_ id: CheckItem.ID) -> String {
        switch id { case .chip: return L("Apple chip"); case .macos: return L("macOS version"); case .rosetta: return L("Rosetta (Apple's translator)")
        case .steam: return L("Steam"); case .space: return L("Free space") }
    }
    func kind(_ s: CheckStatus) -> StatusKind {
        switch s { case .ok: return .ok; case .waiting: return .wait; case .checking: return .running; case .needsAction: return .warn; case .failed: return .error }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenTitle(title: "Check your Mac", subtitle: "Gluon needs all of these to work. Continue turns on when they are ready.")
            Card {
                VStack(spacing: 0) {
                    ForEach(Array(m.checks.enumerated()), id: \.element.id) { i, c in
                        if i > 0 { Divider().overlay(T.borderSubtle) }
                        TaskRowView(kind: kind(c.status), title: title(c.id), detail: c.detail, trailing: nil,
                                    action: action(c), actionTitle: actionTitle(c), busy: c.id == .rosetta && m.rosettaBusy)
                    }
                }.padding(-16).padding(.vertical, 4)
            }
            if m.showDetails { LogView(text: m.logLines.isEmpty ? m.checks.map { "\($0.id.rawValue): \($0.detail)" }.joined(separator: "\n") : m.logLines.joined(separator: "\n")) }
            Spacer(minLength: 0)
            Footer {
                HStack(spacing: 16) {
                    Button("Show details") { m.showDetails.toggle() }.buttonStyle(TextAction())
                    if m.checks.contains(where: { $0.status == .needsAction || $0.status == .failed }) {
                        Button("Check again") { m.runChecks() }.buttonStyle(TextAction())
                    }
                }
            } trailing: {
                HStack {
                    Button("Back") { m.go(.welcome) }.buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Continue") { m.go(.directx) }.buttonStyle(FilledButton()).disabled(!m.requiredOK).keyboardShortcut(.defaultAction)
                }
            }
        }
    }
    func actionTitle(_ c: CheckItem) -> LocalizedStringKey? {
        guard c.status == .needsAction else { return nil }
        return c.id == .rosetta ? "Install" : (c.id == .steam ? "Download Steam" : nil)
    }
    func action(_ c: CheckItem) -> (() -> Void)? {
        guard c.status == .needsAction else { return nil }
        if c.id == .rosetta { return { m.installRosetta() } }
        if c.id == .steam { return { NSWorkspace.shared.open(URL(string: "https://store.steampowered.com/about/")!) } }
        return nil
    }
}

struct LogView: View {
    var text: String
    var body: some View {
        ScrollView {
            Text(verbatim: text.isEmpty ? " " : text).font(.system(size: 11, design: .monospaced)).foregroundColor(T.text2)
                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(10)
        }
        .frame(height: 90).background(RoundedRectangle(cornerRadius: 8).fill(T.bgSurface))
    }
}

// MARK: DirectX 12
struct DirectXView: View {
    @EnvironmentObject var m: AppModel
    @State private var targeted = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenTitle(title: "Add DirectX 12 support",
                        subtitle: "Many recent games use DirectX 12. Gluon runs them with Apple's free Game Porting Toolkit. Gluon can't include it, but getting it takes a few minutes.")
            HStack(alignment: .top, spacing: 16) {
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        numbered(1, "Download it from Apple")
                        VStack(alignment: .leading, spacing: 4) {
                            Text("1. Sign in with your Apple ID (the same one you use on this Mac)")
                            Text("2. Download Game Porting Toolkit (a .dmg file)")
                            Text("3. Come back here.")
                        }.font(.system(size: 13)).foregroundColor(T.text2)
                        Button { NSWorkspace.shared.open(GptkImporter.applePage) } label: { Label("Open Apple's download page", systemImage: "safari") }
                            .buttonStyle(FilledButton())
                        DetailsBox(open: $m.showDirectXDetails) {
                            Text("The toolkit is Apple's translation layer for DirectX 12. It stays on this Mac only and is never uploaded.")
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        numbered(2, "Add it to Gluon")
                        if m.gptkImported && m.gptkError == nil { ready } else { dropZone }
                        if !m.gptkImported, !m.gptkBusy, let f = m.gptkFound {
                            HStack {
                                Text(verbatim: L("Found %@ in Downloads.", f.lastPathComponent)).font(.system(size: 11)).foregroundColor(T.text2)
                                    .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Button("Add it") { m.importGptk(f) }.buttonStyle(FilledButton(height: 24))
                            }
                        }
                        if let e = m.gptkError { Label { Text(verbatim: e) } icon: { Image(systemName: "xmark.octagon.fill") }.font(.system(size: 12)).foregroundColor(T.danger) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Footer {
                Button("Do this later") { m.showPostpone = true }.buttonStyle(TextAction())
            } trailing: {
                HStack {
                    Button("Back") { m.go(.check) }.buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Continue") { m.go(.connect) }.buttonStyle(FilledButton()).disabled(!m.gptkImported).keyboardShortcut(.defaultAction)
                }
            }
        }
    }
    func numbered(_ n: Int, _ t: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            Text("\(n)").font(.system(size: 12, weight: .bold)).foregroundColor(.white).frame(width: 22, height: 22).background(Circle().fill(T.blue))
            Text(t).font(.system(size: 15, weight: .semibold)).foregroundColor(T.text1)
        }
    }
    var ready: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                StatusIcon(kind: .ok)
                VStack(alignment: .leading) {
                    Text("DirectX 12 ready").font(.system(size: 15, weight: .semibold)).foregroundColor(T.text1)
                    Text(verbatim: m.gptkSource.map { L("Game Porting Toolkit added. Source: %@.", $0) } ?? L("Game Porting Toolkit added."))
                        .font(.system(size: 12)).foregroundColor(T.text2)
                }
            }
            Button("Replace") { m.gptkImported = false }.buttonStyle(TextAction())
        }
    }
    var dropZone: some View {
        VStack(spacing: 8) {
            if m.gptkBusy {
                ProgressView().controlSize(.small); Text("Adding the toolkit…").font(.system(size: 13)).foregroundColor(T.text2)
            } else {
                Image(systemName: "arrow.down.doc").font(.system(size: 20)).foregroundColor(T.text2)
                Text("Drop the .dmg file here, or click to choose it.").font(.system(size: 13)).foregroundColor(T.text2).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 100)
        .background(RoundedRectangle(cornerRadius: 10).fill(targeted ? T.bgRaised : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(targeted ? T.blue : T.borderSubtle, style: StrokeStyle(lineWidth: 2, dash: [6, 4])))
        .contentShape(Rectangle())
        .onTapGesture { choose() }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            providers.first?.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
                if let d = item as? Data, let u = URL(dataRepresentation: d, relativeTo: nil) { DispatchQueue.main.async { m.importGptk(u) } }
            }
            return true
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Drop zone for the Game Porting Toolkit disk image. Press Choose to pick one."))
        .accessibilityAddTraits(.isButton)
    }
    func choose() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.diskImage]; p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { m.importGptk(u) }
    }
}

// MARK: Connect
struct ConnectView: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenTitle(title: "Connect to Steam", subtitle: m.tryOutAvailable == false ? "Add Gluon to Steam to play your Windows games." : "Choose one. Both can be undone.")
            ScrollView(showsIndicators: false) { VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                choiceCard(.install, "Install into Steam", "Your Windows games in Steam will run with Gluon. You can undo it any time.", "Changes Steam", "pencil.circle", rec: m.tryOutAvailable != false)
                if m.tryOutAvailable != false { choiceCard(.compat, "Try it without changing Steam", "Opens Steam with Gluon from here. Steam.app itself is not modified.", "Steam.app untouched", "checkmark.shield", rec: false) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Use Gluon for all Windows games", isOn: $m.setDefault).toggleStyle(.checkbox).foregroundColor(T.text1)
                Text("Native Mac games stay native. You can still pick another tool per game.").font(.system(size: 11)).foregroundColor(T.text3).padding(.leading, 20)
                Text("You can change this later on the Home screen.").font(.system(size: 11)).foregroundColor(T.text3).padding(.leading, 20)
            }
            if m.steamChecked && m.steamPath == nil {
                Label { Text("Steam was not found on this Mac. Go back, install Steam, then check again.") } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                    .font(.system(size: 12)).foregroundColor(T.warn)
            }
            if let n = m.compatNote { Label { Text(verbatim: n) } icon: { Image(systemName: "exclamationmark.triangle.fill") }.font(.system(size: 12)).foregroundColor(T.warn) }
            }.padding(2) }
            Spacer(minLength: 0)
            Footer {
                if m.choice == .install { Text("Steam will be closed and reopened.").font(.system(size: 11)).foregroundColor(T.text3) }
            } trailing: {
                HStack {
                    Button("Back") { m.go(.directx) }.buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button { m.continueFromConnect() } label: { Text(m.choice == .install ? "Install into Steam" : "Open Steam") }
                        .buttonStyle(FilledButton()).keyboardShortcut(.defaultAction).disabled(m.steamPath == nil)
                }
            }
        }
    }
    func choiceCard(_ c: Choice, _ title: LocalizedStringKey, _ body: LocalizedStringKey, _ tag: LocalizedStringKey, _ icon: String, rec: Bool) -> some View {
        Button { m.choice = c } label: {
            Card(selected: m.choice == c) {
                VStack(alignment: .leading, spacing: 10) {
                    if m.tryOutAvailable != false { HStack {
                        Image(systemName: m.choice == c ? "largecircle.fill.circle" : "circle").foregroundColor(m.choice == c ? T.blue : T.text3)
                        Spacer()
                        if rec { Badge(text: "Recommended", color: T.blue) }
                    }.frame(minHeight: 22) }
                    Text(title).font(.system(size: 17, weight: .semibold)).foregroundColor(T.text1).multilineTextAlignment(.leading)
                    Text(body).font(.system(size: 13)).foregroundColor(T.text2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Badge(text: tag, icon: icon)
                }.frame(maxWidth: .infinity, minHeight: m.tryOutAvailable == false ? 0 : 150, alignment: .leading)
            }
        }.buttonStyle(.plain).accessibilityAddTraits(m.choice == c ? .isSelected : [])
    }
}

// MARK: Preview
struct PreviewView: View {
    @EnvironmentObject var m: AppModel
    var restoring: Bool { m.previewMode != .install }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenTitle(title: "What changes in Steam",
                        subtitle: restoring ? "Nothing changes until you choose." : "Nothing changes until you choose Install.")
            HStack(spacing: 16) {
                side(restoring ? "Steam with Gluon" : "Steam today", restoring ? ["Gluon: set up", "Steam app: updated"] : ["Gluon: not set up", "Steam app: untouched"], badge: false)
                Image(systemName: "arrow.right").font(.system(size: 18, weight: .semibold)).foregroundColor(T.text2)
                side(restoring ? "Steam as before" : "Steam with Gluon", restoring ? ["Gluon: removed", "Steam app: back to the original"] : ["Gluon: ready to use", "Steam app: updated"], badge: !restoring)
            }
            if restoring {
                Banner(text: m.previewMode == .restore ? "Steam goes back to how it was before Gluon." : "Removes Gluon's files and its Steam changes. Your games are not deleted.",
                       lines: m.previewMode == .uninstall ? ["Move Gluon to the Trash to finish."] : [])
            } else {
                Banner(text: "Gluon adds a small helper to Steam so Steam can use it.",
                       lines: ["You choose Gluon for a game in its Properties, under Compatibility."] + (m.setDefault ? ["Gluon is also used for every Windows-only game."] : []))
                Toggle("Use Gluon for all Windows games", isOn: $m.setDefault).toggleStyle(.checkbox).foregroundColor(T.text1)
                Text("You can change this later on the Home screen.").font(.system(size: 11)).foregroundColor(T.text3).padding(.leading, 20)
            }
            Label { Text("A backup of Steam's settings is saved first.") } icon: { Image(systemName: "clock.arrow.circlepath") }
                .font(.system(size: 12)).foregroundColor(T.text2)
            DetailsBox(open: $m.showPreviewDetails) {
                VStack(alignment: .leading, spacing: 3) {
                    if m.previewMode == .install {
                        Text("The helper is added to Steam.app, which is signed again with an ad hoc signature. Gluon is registered as a Steam compatibility tool.")
                    } else {
                        Text("The helper is removed from Steam.app and Gluon's compatibility tool registration is deleted.")
                    }
                    Text(verbatim: L("Backups: %@", "~/Library/Application Support/gluon/backups"))
                }
            }
            Spacer(minLength: 0)
            Footer {
                Text("Steam will be closed and reopened.").font(.system(size: 11)).foregroundColor(T.text3)
            } trailing: {
                HStack {
                    Button("Back") { m.go(m.previewMode == .install ? .connect : .home) }.buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    if restoring {
                        Button(m.previewMode == .restore ? "Restore Steam" : "Uninstall Gluon") { m.showRemoveConfirm = true }.buttonStyle(FilledButton(color: T.danger))
                    } else {
                        Button("Install") { m.requestInstall() }.buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
    }
    func side(_ title: LocalizedStringKey, _ lines: [LocalizedStringKey], badge: Bool) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(T.text1)
                ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                    HStack { Text(l); if badge && i == lines.count - 1 { Badge(text: "Modified", color: T.warn.opacity(0.35)) } }
                        .font(.system(size: 13)).foregroundColor(T.text2)
                }
            }.frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
        }
    }
}

// MARK: Progress
struct ProgressScreen: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduce
    var doneCount: Int { m.tasks.filter { $0.status == .done }.count }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                ScreenTitle(title: LocalizedStringKey(m.jobTitle),
                            subtitle: m.failed ? "This did not finish. Nothing is broken: you can try again." : "You can keep using your Mac. Steam will reopen when done.")
                Spacer()
                if !m.failed {
                    Text(verbatim: L("Step %lld of %lld", min(doneCount + 1, m.tasks.count), m.tasks.count)).font(.system(size: 13, weight: .semibold)).foregroundColor(T.text2).padding(.top, 8)
                }
            }
            SegmentBar(total: m.tasks.count, done: doneCount, running: m.tasks.contains { $0.status == .running }, failed: m.failed, animate: !reduce)
            Card {
                VStack(spacing: 0) {
                    ForEach(Array(m.tasks.enumerated()), id: \.element.id) { i, t in
                        if i > 0 { Divider().overlay(T.borderSubtle) }
                        TaskRowView(kind: kind(t.status), title: t.title, detail: t.status == .done || t.status == .waiting ? "" : t.detail, trailing: t.seconds.map { L("%lld s", $0) })
                    }
                }.padding(-16).padding(.vertical, 4)
            }
            if m.showDetails { LogView(text: m.logLines.suffix(30).joined(separator: "\n")) }
            Spacer(minLength: 0)
            Footer {
                Button("Show details") { m.showDetails.toggle() }.buttonStyle(TextAction())
            } trailing: {
                if m.failed {
                    HStack {
                        if m.previewMode == .install { Button("Restore Steam") { m.previewMode = .restore; m.go(.preview) }.buttonStyle(OutlineButton()) }
                        Button("Try again") { m.startJob() }.buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
                    }
                } else {
                    Button(m.enablerRunning ? "Please wait…" : "Cancel") { m.showCancel = true }.buttonStyle(OutlineButton()).disabled(m.enablerRunning).keyboardShortcut(.cancelAction)
                }
            }
        }
    }
    func kind(_ s: TaskStatus) -> StatusKind { switch s { case .waiting: return .wait; case .running: return .running; case .done: return .ok; case .failed: return .error } }
}

/// One segment per step. The running step pulses (its length is unknown); nothing pretends to know the time left.
struct SegmentBar: View {
    var total: Int
    var done: Int
    var running: Bool
    var failed = false
    var animate: Bool
    @State private var pulse = false
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(total, 1), id: \.self) { i in
                RoundedRectangle(cornerRadius: 3)
                    .fill(i < done ? T.blue : (i == done && failed ? T.danger : (i == done && running ? T.blue.opacity(pulse ? 0.9 : 0.35) : T.bgRaised)))
                    .frame(height: 10)
            }
        }
        .onAppear { if animate { withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true } } }
        .accessibilityElement().accessibilityLabel(Text("Progress")).accessibilityValue(Text(verbatim: L("Step %lld of %lld", min(done + 1, max(total, 1)), max(total, 1))))
    }
}

/// Shown when macOS blocks Gluon from changing Steam.app (App Management permission).
struct AppManagementDialog: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        Modal(width: 560) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "lock.shield.fill").font(.system(size: 22)).foregroundColor(T.warn)
                    Text("Gluon needs permission to change Steam.").font(.system(size: 18, weight: .bold)).foregroundColor(T.text1)
                }
                Text("macOS asks you to allow this once. It only takes a moment.").font(.system(size: 13)).foregroundColor(T.text2)
                VStack(alignment: .leading, spacing: 4) {
                    Text("1. Click Open System Settings below (Privacy & Security › App Management).")
                    Text("2. Turn on the switch next to Gluon (or click + and add Gluon from Applications).")
                    Text("3. Come back here and try again.")
                }.font(.system(size: 13)).foregroundColor(T.text1).fixedSize(horizontal: false, vertical: true)
                HStack { Spacer()
                    Button("Close") { m.showAppManagement = false }.buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Open System Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")!)
                    }.buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
                }.padding(.top, 4)
            }
        }
    }
}

// MARK: Home
struct HomeView: View {
    @EnvironmentObject var m: AppModel
    /// Everything on this screen is derived from the mode, the default choice and whether try-out still works.
    var status: String {
        switch m.state.steamMode {
        case .installed?: return L("Installed in Steam")
        case .compatibility?: return m.tryOutBroken ? L("Steam was updated") : L("Try-out mode")
        case nil: return L("Not connected to Steam yet")
        }
    }
    var steamCardText: LocalizedStringKey {
        switch m.state.steamMode {
        case .installed?: return "Installed. Steam opens with Gluon every time."
        case .compatibility?: return m.tryOutBroken ? "Steam updated itself. Install Gluon again to keep using it." : "Try-out: open Steam from here."
        case nil: return "Not connected. Choose to connect."
        }
    }
    var gameTag: LocalizedStringKey? {
        switch m.state.steamMode {
        case .installed?: return "Runs with Gluon"
        case .compatibility?: return m.tryOutBroken ? nil : "Runs with Gluon when Steam is opened from here"
        case nil: return nil
        }
    }
    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            left.frame(width: 360)
            right
        }
    }
    var left: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("Gluon").font(.system(size: 34, weight: .bold)).foregroundColor(T.text1).accessibilityAddTraits(.isHeader)
            }
            Text(verbatim: status).font(.system(size: 13)).foregroundColor(T.text2)
            actionCard(icon: "cube.transparent", title: "DirectX 12", subtitle: m.gptkImported ? "Ready" : (m.state.gptkPostponed ? "Postponed. These games won't start yet." : "Needs setup"), warn: !m.gptkImported,
                       button: m.gptkImported ? nil : "Add") { m.go(.directx) }
            actionCard(icon: "gamecontroller", title: "Steam connection", subtitle: steamCardText, warn: m.tryOutBroken, button: nil) {
                m.choice = .install; m.go(.connect)
            }
            if m.state.steamMode != nil && !m.tryOutBroken { defaultToggle }
            Spacer(minLength: 0)
            if m.tryOutBroken {
                Button { m.installFromHome() } label: {
                    Label("Install into Steam", systemImage: "arrow.down.circle").frame(maxWidth: .infinity)
                }.buttonStyle(FilledButton(height: 52)).keyboardShortcut(.defaultAction).disabled(!m.steamAvailable)
            } else {
                if m.state.steamMode == .compatibility {
                    HStack(spacing: 12) {
                        Text("Then Steam always opens with Gluon.").font(.system(size: 11)).foregroundColor(T.text3).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("Install into Steam") { m.installFromHome() }.buttonStyle(OutlineButton()).disabled(!m.steamAvailable)
                    }
                }
                Button { m.openSteam() } label: {
                    Label("Open Steam", systemImage: "arrow.up.forward.app").frame(maxWidth: .infinity)
                }.buttonStyle(FilledButton(color: T.green, label: T.bgWindow, height: 52)).keyboardShortcut(.defaultAction)
                    .disabled(!m.steamAvailable)
            }
            if m.steamChecked && !m.steamAvailable {
                Label { Text("Steam was not found on this Mac. Install Steam, then reopen Gluon.") } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                    .font(.system(size: 12)).foregroundColor(T.warn)
            } else if m.state.steamMode != .compatibility, let d = m.state.lastCheck {
                Text(verbatim: L("Last checked %@", relative(d))).font(.system(size: 11)).foregroundColor(T.text3)
            }
        }.padding(.bottom, 24)
    }
    var defaultToggle: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Use Gluon for all Windows games", isOn: Binding(get: { m.state.defaultForWindowsGames }, set: { m.requestGlobalDefault($0) }))
                    .toggleStyle(.checkbox).font(.system(size: 15, weight: .semibold)).foregroundColor(T.text1).disabled(m.defaultBusy || m.modalOpen)
                Text("When on, games set to \"Default\" in their Properties → Compatibility use Gluon.")
                    .font(.system(size: 12)).foregroundColor(T.text2).fixedSize(horizontal: false, vertical: true).padding(.leading, 20)
                if m.defaultPending {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Takes effect the next time you open Steam from Gluon.").font(.system(size: 12)).foregroundColor(T.text2).fixedSize(horizontal: false, vertical: true)
                        Button("Restart Steam now") { m.restartSteamToApplyDefault() }.buttonStyle(TextAction()).disabled(m.defaultBusy || m.modalOpen)
                    }.padding(.leading, 20)
                }
                if let n = m.defaultNote { Label { Text(verbatim: n) } icon: { Image(systemName: "exclamationmark.triangle.fill") }.font(.system(size: 12)).foregroundColor(T.warn).padding(.leading, 20) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    func actionCard(icon: String, title: LocalizedStringKey, subtitle: LocalizedStringKey, warn: Bool, button: LocalizedStringKey?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Card {
                HStack(spacing: 12) {
                    Image(systemName: warn ? "exclamationmark.triangle.fill" : icon).font(.system(size: 20)).foregroundColor(warn ? T.warn : T.text2).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(T.text1).lineLimit(1).layoutPriority(2)
                        Text(subtitle).font(.system(size: 12)).foregroundColor(warn ? T.warn : T.text2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if let button { Text(button).font(.system(size: 12, weight: .semibold)).foregroundColor(.white).padding(.horizontal, 12).padding(.vertical, 4).background(Capsule().fill(T.blue)) }
                    Image(systemName: "chevron.right").foregroundColor(T.text3)
                }
            }
        }.buttonStyle(.plain)
    }
    var right: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionLabel(text: "Your games")
                Spacer()
                Button { m.refreshHome() } label: { Label("Refresh list", systemImage: "arrow.clockwise") }.buttonStyle(TextAction())
            }
            if m.games.isEmpty {
                Card {
                    VStack(spacing: 8) {
                        Image(systemName: "gamecontroller").font(.system(size: 26)).foregroundColor(T.text3)
                        Text("No games yet").font(.system(size: 15, weight: .semibold)).foregroundColor(T.text1)
                        Text("Open Steam, pick a Windows game and press Play. It shows up here after it runs with Gluon.")
                            .font(.system(size: 13)).foregroundColor(T.text2).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity).padding(.vertical, 12)
                }
            } else {
                ScrollView { VStack(spacing: 10) { ForEach(m.games) { g in game(g) } } }
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                if !m.games.isEmpty { Text(verbatim: L("Your games use %@", ByteCountFormatter.string(fromByteCount: m.games.compactMap(\.sizeOnDisk).reduce(0, +), countStyle: .file))); Text(verbatim: "·") }
                Button("Check for updates") { NSWorkspace.shared.open(URL(string: "https://github.com/douglasjunior/gluon/releases")!) }.buttonStyle(TextAction(size: 11))
            }.font(.system(size: 11)).foregroundColor(T.text3).padding(.bottom, 24)
        }
    }
    func game(_ g: GameEntry) -> some View {
        Card {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: g.name).font(.system(size: 15, weight: .semibold)).foregroundColor(T.text1)
                    Text(verbatim: sub(g)).font(.system(size: 12)).foregroundColor(T.text2)
                    if let t = gameTag { Badge(text: t, icon: "checkmark.circle") }
                }
                Spacer()
            }
        }
    }
    func sub(_ g: GameEntry) -> String {
        var parts: [String] = []
        if let d = g.lastPlayed { parts.append(L("Last played %@", relative(d))) }
        if let s = g.sizeOnDisk { parts.append(ByteCountFormatter.string(fromByteCount: s, countStyle: .file)) }
        return parts.joined(separator: " · ")
    }
    func relative(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter(); f.unitsStyle = .full; f.dateTimeStyle = .named
        return f.localizedString(for: d, relativeTo: Date())
    }
}

// MARK: Settings
struct SettingsView: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        Modal(width: 620) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Settings").font(.system(size: 20, weight: .bold)).foregroundColor(T.text1)
                SectionLabel(text: "In games")
                toggle("Steam overlay in games", "Shows Steam's overlay (friends, chat, screenshots) while you play.", $m.settings.overlayShim)
                toggle("Faster multithreading (recommended)", "Helps many games run smoother. Turn it off only if a game misbehaves.", $m.settings.msync)
                toggle("Save detailed logs for bug reports", "Makes games a little slower. Turn it on only when asked, to help fix a problem.", $m.settings.verboseLogging)
                Text("Changes apply the next time a game starts.").font(.system(size: 11)).foregroundColor(T.text3)
                SectionLabel(text: "Help")
                row("Show logs in Finder", "Folder with the logs to attach to a bug report.", button: "Open", icon: "folder", tint: T.text1) { NSWorkspace.shared.open(m.paths.logsDir) }
                SectionLabel(text: "Remove")
                row("Restore Steam", "Take Gluon out of Steam and put Steam back the way it was.", button: "Restore Steam", icon: nil, tint: T.danger) { open(.restore) }
                row("Uninstall Gluon", "Removes Gluon's files and its Steam changes. Your games are not deleted.", button: "Uninstall Gluon", icon: nil, tint: T.danger) { open(.uninstall) }
                SectionLabel(text: "About")
                HStack(alignment: .bottom) {
                    about
                    Spacer()
                    Button("Close") { m.showSettings = false }.buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                }
            }
        }
        .onChange(of: m.settings) { _ in m.saveSettings() }
    }
    /// Compact, secondary block: version and license, author, project links.
    var about: some View {
        let dot = Text(verbatim: "·").foregroundColor(T.text3)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(verbatim: "Gluon v" + m.version).foregroundColor(T.text1)
                dot
                LinkText(url: URL(string: "https://github.com/douglasjunior/gluon/blob/main/LICENSE")!, title: "Open source, GPL-3.0-or-later")
            }
            HStack(spacing: 6) {
                Text("Made by Douglas Nassif Roma Junior")
                dot
                LinkText(url: URL(string: "https://douglasjunior.work")!, title: nil, verbatim: "douglasjunior.work")
            }
            HStack(spacing: 6) {
                LinkText(url: CreditFooter.repo, icon: "chevron.left.forwardslash.chevron.right", title: "Source code on GitHub")
                dot
                LinkText(url: CreditFooter.repo, icon: "star", title: "Star Gluon on GitHub")
            }
        }.font(.system(size: 12)).foregroundColor(T.text2)
    }
    func open(_ mode: PreviewMode) { m.previewMode = mode; m.showSettings = false; m.go(.preview) }
    func toggle(_ t: LocalizedStringKey, _ h: LocalizedStringKey, _ b: Binding<Bool>) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t).foregroundColor(T.text1)
                Text(h).font(.system(size: 12)).foregroundColor(T.text2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle(isOn: b) { Text(t) }.labelsHidden().toggleStyle(.switch).tint(T.blue)
        }
    }
    func row(_ t: LocalizedStringKey, _ h: LocalizedStringKey, button: LocalizedStringKey, icon: String?, tint: Color, action: @escaping () -> Void) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t).foregroundColor(T.text1)
                Text(h).font(.system(size: 12)).foregroundColor(T.text2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(action: action) { if let icon { Label(button, systemImage: icon) } else { Text(button) } }.buttonStyle(OutlineButton(tint: tint))
        }
    }
}

// MARK: Dialogs
struct SteamChoiceDialog: View {
    @EnvironmentObject var m: AppModel
    @State private var sel: String?
    var body: some View {
        Modal {
            VStack(alignment: .leading, spacing: 12) {
                Text("Which Steam should Gluon use?").font(.system(size: 20, weight: .bold)).foregroundColor(T.text1)
                Text("Gluon found more than one copy of Steam on this Mac. Pick the one you use.").font(.system(size: 13)).foregroundColor(T.text2)
                ForEach(m.steamInstalls) { s in
                    Button { if s.exists { sel = s.path } } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(verbatim: s.path).foregroundColor(s.exists ? T.text1 : T.text3)
                                Text(s.exists ? "Found" : "Not found on this Mac").font(.system(size: 11)).foregroundColor(T.text3)
                            }
                            Spacer()
                        }.padding(12).background(RoundedRectangle(cornerRadius: 10).fill(T.bgRaised.opacity(0.5)))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(sel == s.path ? T.blue : T.borderSubtle, lineWidth: sel == s.path ? 2 : 1))
                    }.buttonStyle(.plain).disabled(!s.exists)
                }
                HStack { Spacer()
                    Button("Cancel") { m.showSteamChoice = false }.buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Continue") { m.selectedSteam = sel; m.steamPicked = true; m.showSteamChoice = false; m.continueFromConnect() }
                        .buttonStyle(FilledButton()).disabled(sel == nil).keyboardShortcut(.defaultAction)
                }
            }
        }
    }
}

struct ConfirmDialog: View {
    var title: LocalizedStringKey
    var message: LocalizedStringKey
    var confirm: LocalizedStringKey
    var cancel: LocalizedStringKey = "Cancel"
    var destructive = false
    var onConfirm: () -> Void
    var onCancel: () -> Void
    var body: some View {
        Modal(width: 460) {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.system(size: 18, weight: .bold)).foregroundColor(T.text1)
                Text(message).font(.system(size: 13)).foregroundColor(T.text2)
                HStack { Spacer()
                    Button(cancel, action: onCancel).buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    if destructive { Button(confirm, action: onConfirm).buttonStyle(FilledButton(color: T.danger)) }
                    else { Button(confirm, action: onConfirm).buttonStyle(FilledButton()).keyboardShortcut(.defaultAction) }
                }
            }
        }
    }
}

struct MoveView: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            AppIconView().frame(width: 96, height: 96)
            Text("Move Gluon to Applications").font(.system(size: 28, weight: .bold)).foregroundColor(T.text1)
            Text("Gluon is running from the downloaded disk image. Move it to your Applications folder first, so it keeps working after you close the disk image.")
                .font(.system(size: 14)).foregroundColor(T.text2).multilineTextAlignment(.center)
            Button { m.moveToApplications() } label: { Label("Move to Applications", systemImage: "folder.badge.plus") }.buttonStyle(FilledButton(height: 44)).keyboardShortcut(.defaultAction)
            if m.moveFailed { Text("Gluon could not move itself. Drag the Gluon icon into your Applications folder, then open it from there.").font(.system(size: 12)).foregroundColor(T.danger).multilineTextAlignment(.center) }
            Spacer()
        }.padding(.horizontal, 80)
    }
}
