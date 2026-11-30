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
        switch id { case .chip: return L("Apple silicon"); case .macos: return L("macOS version"); case .rosetta: return L("Rosetta 2")
        case .steam: return L("Steam"); case .space: return L("Free space") }
    }
    func kind(_ s: CheckStatus) -> StatusKind {
        switch s { case .ok: return .ok; case .waiting: return .wait; case .checking: return .running; case .needsAction: return .warn; case .failed: return .error }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenTitle(title: "Check your Mac", subtitle: "Gluon needs these. Continue unlocks when the required ones pass.")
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
                Button("Show details") { m.showDetails.toggle() }.buttonStyle(TextAction())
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
        return c.id == .rosetta ? "Install" : (c.id == .steam ? "Open Steam download page" : nil)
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
    @State private var detailsOpen = false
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
                            Text("2. Download Game Porting Toolkit (the .dmg file)")
                            Text("3. Come back here.")
                        }.font(.system(size: 13)).foregroundColor(T.text2)
                        Button { NSWorkspace.shared.open(GptkImporter.applePage) } label: { Label("Open Apple's download page", systemImage: "safari") }
                            .buttonStyle(FilledButton())
                        DisclosureGroup(isExpanded: $detailsOpen) {
                            Text("The toolkit is Apple's translation layer for DirectX 12. It stays on this Mac only and is never uploaded.")
                                .font(.system(size: 12)).foregroundColor(T.text2)
                        } label: { Text("Details").font(.system(size: 12)).foregroundColor(T.text2) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        numbered(2, "Add it to Gluon")
                        if m.gptkImported && m.gptkError == nil { ready } else { dropZone }
                        if !m.gptkImported, !m.gptkBusy, let f = m.gptkFound {
                            HStack {
                                Text(verbatim: L("Found %@ in Downloads.", f.lastPathComponent)).font(.system(size: 11)).foregroundColor(T.text2).lineLimit(1)
                                Spacer()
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
                Text("Drop the .dmg here, or click to choose one.").font(.system(size: 13)).foregroundColor(T.text2).multilineTextAlignment(.center)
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
            ScreenTitle(title: "Connect to Steam", subtitle: "Choose one. Both can be undone.")
            HStack(alignment: .top, spacing: 16) {
                choiceCard(.install, "Install into Steam", "Games in Steam can run with Gluon. Permanent and reversible.", "Changes Steam", "pencil.circle", rec: true)
                choiceCard(.compat, "Just open Steam in compatibility mode", "Steam opens with Gluon for this session only.", "No changes", "checkmark.shield", rec: false)
            }
            if m.choice == .install {
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Make Gluon the default for Windows-only games", isOn: $m.setDefault).toggleStyle(.checkbox).foregroundColor(T.text1)
                    Text("Native Mac games stay native. You can still pick another tool per game.").font(.system(size: 11)).foregroundColor(T.text3).padding(.leading, 20)
                }
            }
            if m.showAppManagement { AppManagementBanner(showCheckAgain: true) { m.showAppManagement = false } }
            if let n = m.compatNote { Label { Text(verbatim: n) } icon: { Image(systemName: "exclamationmark.triangle.fill") }.font(.system(size: 12)).foregroundColor(T.warn) }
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
                    HStack {
                        Image(systemName: m.choice == c ? "largecircle.fill.circle" : "circle").foregroundColor(m.choice == c ? T.blue : T.text3)
                        Spacer()
                        if rec { Badge(text: "Recommended", color: T.blue) }
                    }
                    Text(title).font(.system(size: 17, weight: .semibold)).foregroundColor(T.text1).multilineTextAlignment(.leading)
                    Text(body).font(.system(size: 13)).foregroundColor(T.text2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Badge(text: tag, icon: icon)
                }.frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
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
            ScreenTitle(title: restoring ? "What changes in Steam" : "What changes in Steam",
                        subtitle: restoring ? "Nothing changes until you choose." : "Nothing changes until you choose Install.")
            HStack(spacing: 16) {
                side(restoring ? "Steam with Gluon" : "Steam today", [restoring ? "Gluon: compatibility tool" : "Gluon: not installed", restoring ? "Steam.app: modified" : "Default: Steam Play"], badge: false)
                Image(systemName: "arrow.right").font(.system(size: 18, weight: .semibold)).foregroundColor(T.text2)
                side(restoring ? "Steam as before" : "Steam with Gluon", restoring ? ["Gluon: removed", "Steam.app: original"] : ["Gluon: compatibility tool", "Steam.app"], badge: !restoring)
            }
            if restoring {
                Banner(text: m.previewMode == .restore ? "Steam goes back to how it was before Gluon." : "Removes Gluon's files and its Steam changes. Your games are not deleted.",
                       lines: m.previewMode == .uninstall ? ["Move Gluon to the Trash to finish."] : [])
            } else {
                Banner(text: "Enabler added to Steam.app and re-signed (ad hoc).",
                       lines: ["Gluon registered as a Steam compatibility tool."] + (m.setDefault ? ["Gluon set as default for Windows-only games."] : []))
                Toggle("Make Gluon the default for Windows-only games", isOn: $m.setDefault).toggleStyle(.checkbox).foregroundColor(T.text1)
            }
            Label { Text(verbatim: L("Backup first, to %@", "~/Library/Application Support/gluon/backups")) } icon: { Image(systemName: "folder") }
                .font(.system(size: 12)).foregroundColor(T.text2)
            Spacer(minLength: 0)
            Footer {
                Text("Steam will be closed and reopened.").font(.system(size: 11)).foregroundColor(T.text3)
            } trailing: {
                HStack {
                    Button("Back") { m.go(m.previewMode == .install ? .connect : .home) }.buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    if restoring {
                        Button(m.previewMode == .restore ? "Restore Steam" : "Uninstall Gluon") { m.requestInstall() }.buttonStyle(FilledButton(color: T.danger))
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
                    HStack { Text(l); if badge && i == lines.count - 1 { Badge(text: "Modified", color: T.warn) } }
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
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                ScreenTitle(title: LocalizedStringKey(m.jobTitle), subtitle: "You can keep using your Mac. Steam will reopen when done.")
                Spacer()
                VStack(alignment: .trailing) {
                    Text(verbatim: "\(Int(m.percent * 100))%").font(.system(size: 34, weight: .bold)).foregroundColor(T.text1)
                        .accessibilityLabel(Text(verbatim: L("%lld percent", Int(m.percent * 100))))
                    if !m.failed { Text(verbatim: L("About %lld min left", max(1, Int(ceil(Double(m.tasks.filter { $0.status != .done }.count) * 0.3))))).font(.system(size: 12)).foregroundColor(T.text2) }
                }
            }
            SegmentBar(fraction: m.percent, animate: !reduce)
            Card {
                VStack(spacing: 0) {
                    ForEach(Array(m.tasks.enumerated()), id: \.element.id) { i, t in
                        if i > 0 { Divider().overlay(T.borderSubtle) }
                        TaskRowView(kind: kind(t.status), title: t.title, detail: t.detail, trailing: t.seconds.map { L("%lld s", $0) })
                    }
                }.padding(-16).padding(.vertical, 4)
            }
            if m.showAppManagement { AppManagementBanner(showCheckAgain: false) }
            if m.showDetails { LogView(text: m.logLines.suffix(30).joined(separator: "\n")) }
            Spacer(minLength: 0)
            Footer {
                Button("Show details") { m.showDetails.toggle() }.buttonStyle(TextAction())
            } trailing: {
                if m.failed {
                    HStack {
                        Button("Restore Steam") { m.previewMode = .restore; m.go(.preview) }.buttonStyle(OutlineButton())
                        Button("Try again") { m.startJob() }.buttonStyle(FilledButton())
                    }
                } else {
                    Button(m.enablerRunning ? "Finishing…" : "Cancel") { m.showCancel = true }.buttonStyle(OutlineButton()).disabled(m.enablerRunning)
                }
            }
        }
    }
    func kind(_ s: TaskStatus) -> StatusKind { switch s { case .waiting: return .wait; case .running: return .running; case .done: return .ok; case .failed: return .error } }
}

struct SegmentBar: View {
    var fraction: Double
    var animate: Bool
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<12, id: \.self) { i in
                RoundedRectangle(cornerRadius: 3).fill(Double(i) < fraction * 12 ? T.blue : T.bgRaised).frame(height: 10)
            }
        }.animation(animate ? .easeInOut(duration: 0.25) : nil, value: fraction)
        .accessibilityElement().accessibilityLabel(Text("Progress")).accessibilityValue(Text(verbatim: "\(Int(fraction * 100))%"))
    }
}

struct AppManagementBanner: View {
    var showCheckAgain: Bool
    var onCheckAgain: (() -> Void)? = nil
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(T.warn)
            VStack(alignment: .leading, spacing: 6) {
                Text("Gluon needs permission to change Steam.").font(.system(size: 13, weight: .semibold)).foregroundColor(T.text1)
                VStack(alignment: .leading, spacing: 3) {
                    Text("1. Click Open System Settings below (Privacy & Security › App Management).")
                    Text("2. Turn on the switch next to Gluon (or click + and add Gluon from Applications).")
                    Text("3. Come back here and try again.")
                }
                .font(.system(size: 12)).foregroundColor(T.text2).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Open System Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")!)
                    }.buttonStyle(OutlineButton())
                    if showCheckAgain {
                        Button("Check again") { onCheckAgain?() }.buttonStyle(OutlineButton())
                    }
                }.padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(14).background(RoundedRectangle(cornerRadius: 10).fill(T.warn.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(T.warn.opacity(0.5)))
    }
}

// MARK: Home
struct HomeView: View {
    @EnvironmentObject var m: AppModel
    var status: String {
        switch m.state.steamMode {
        case .installed?: return m.state.defaultForWindowsGames ? L("Installed in Steam · Default for Windows games") : L("Installed in Steam")
        case .compatibility?: return L("Compatibility mode, this session only")
        case nil: return L("Not connected to Steam yet")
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
                Badge(text: LocalizedStringKey("v" + m.version))
            }
            Text(verbatim: status).font(.system(size: 13)).foregroundColor(T.text2)
            actionCard(icon: "cube.transparent", title: "DirectX 12", subtitle: m.gptkImported ? "Ready" : "Needs setup", warn: !m.gptkImported,
                       button: m.gptkImported ? nil : "Add") { m.go(.directx) }
            actionCard(icon: "gamecontroller", title: "Steam integration", subtitle: m.state.steamMode == .installed ? "Installed in Steam" : "Install into Steam", warn: false, button: nil) {
                m.choice = .install; m.go(.connect)
            }
            Spacer(minLength: 0)
            Button { m.openSteam() } label: {
                Label("Open Steam", systemImage: "arrow.up.forward.app").frame(maxWidth: .infinity)
            }.buttonStyle(FilledButton(color: T.green, label: T.bgWindow, height: 52)).keyboardShortcut(.defaultAction)
            Text(verbatim: L("Gluon was last checked %@.", m.state.lastCheck.map { relative($0) } ?? L("never")))
                .font(.system(size: 11)).foregroundColor(T.text3)
        }.padding(.bottom, 24)
    }
    func actionCard(icon: String, title: LocalizedStringKey, subtitle: LocalizedStringKey, warn: Bool, button: LocalizedStringKey?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Card {
                HStack(spacing: 12) {
                    Image(systemName: warn ? "exclamationmark.triangle.fill" : icon).font(.system(size: 20)).foregroundColor(warn ? T.warn : T.text2).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(T.text1)
                        Text(subtitle).font(.system(size: 12)).foregroundColor(warn ? T.warn : T.text2)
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
                Button("+ Check Steam library") { m.refreshHome() }.buttonStyle(TextAction())
            }
            if m.games.isEmpty {
                Card { Text("No games have run with Gluon yet. Start one from Steam.").font(.system(size: 13)).foregroundColor(T.text2).frame(maxWidth: .infinity, alignment: .leading) }
            } else {
                ScrollView { VStack(spacing: 10) { ForEach(m.games) { g in game(g) } } }
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Text(verbatim: L("Game data uses %@", ByteCountFormatter.string(fromByteCount: m.games.compactMap(\.sizeOnDisk).reduce(0, +), countStyle: .file)))
                Text(verbatim: "·")
                Button("Check for updates") { NSWorkspace.shared.open(URL(string: "https://github.com/douglasjunior/gluon/releases")!) }.buttonStyle(TextAction())
            }.font(.system(size: 11)).foregroundColor(T.text3).padding(.bottom, 24)
        }
    }
    func game(_ g: GameEntry) -> some View {
        Card {
            HStack(alignment: .top, spacing: 10) {
                if g.isDefault { Image(systemName: "star.fill").foregroundColor(T.warn).accessibilityLabel(Text("Gluon is the default")) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: g.name).font(.system(size: 15, weight: .semibold)).foregroundColor(T.text1)
                    Text(verbatim: sub(g)).font(.system(size: 12)).foregroundColor(T.text2)
                    Badge(text: "Gluon", icon: "cube")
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
        Modal(width: 600) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Settings").font(.system(size: 20, weight: .bold)).foregroundColor(T.text1)
                SectionLabel(text: "Logs")
                Button { NSWorkspace.shared.open(m.paths.logsDir) } label: { Label("Open log folder", systemImage: "folder") }.buttonStyle(OutlineButton())
                SectionLabel(text: "Advanced")
                toggle("Overlay shim", "Shows Steam's overlay in games.", $m.settings.overlayShim)
                toggle("msync", "Faster synchronization between game threads.", $m.settings.msync)
                toggle("Verbose logging", "Writes more detail to the log. Use it when asked.", $m.settings.verboseLogging)
                Text("Restart Steam to apply.").font(.system(size: 11)).foregroundColor(T.text3)
                SectionLabel(text: "Steam and removal")
                row("Restore Steam", "Remove Gluon from Steam and put Steam back the way it was.", .restore)
                row("Uninstall Gluon", "Removes Gluon's files and its Steam changes. Your games are not deleted.", .uninstall)
                HStack { Spacer(); Button("Close") { m.showSettings = false }.buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction) }
            }
        }
        .onChange(of: m.settings) { _ in m.saveSettings() }
    }
    func toggle(_ t: LocalizedStringKey, _ h: LocalizedStringKey, _ b: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) { Text(t).foregroundColor(T.text1); Text(h).font(.system(size: 11)).foregroundColor(T.text3) }
            Spacer()
            Toggle(isOn: b) { Text(t) }.labelsHidden().toggleStyle(.switch)
        }
    }
    func row(_ t: LocalizedStringKey, _ h: LocalizedStringKey, _ mode: PreviewMode) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) { Text(t).foregroundColor(T.text1); Text(h).font(.system(size: 11)).foregroundColor(T.text3) }
            Spacer()
            Button(t) { m.previewMode = mode; m.showSettings = false; m.go(.preview) }.buttonStyle(OutlineButton(tint: T.danger))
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
                Text("Gluon found more than one copy.").font(.system(size: 13)).foregroundColor(T.text2)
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
                    Button(confirm, action: onConfirm).buttonStyle(FilledButton(color: destructive ? T.danger : T.blue))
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
            Text("Gluon is running from a disk image. Move it to Applications first so Steam can find it later.")
                .font(.system(size: 14)).foregroundColor(T.text2).multilineTextAlignment(.center)
            Button { m.moveToApplications() } label: { Label("Move to Applications", systemImage: "folder.badge.plus") }.buttonStyle(FilledButton(height: 44))
            if m.moveFailed { Text("Gluon could not copy itself. Drag Gluon to Applications by hand.").font(.system(size: 12)).foregroundColor(T.danger) }
            Spacer()
        }.padding(.horizontal, 80)
    }
}
