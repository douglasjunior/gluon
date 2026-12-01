import SwiftUI
import GluonCore

/// Original app mark, drawn as vectors: a "G" ring (blue to green) whose open end releases a glowing particle,
/// on a dark navy tile. Used for the Dock/Finder icon (`--icon`) and for the in-app header.
struct AppIconView: View {
    /// `true` draws the tile at 80% of the canvas with a soft shadow, like Apple's icon template (used for the .icns).
    var padded = false
    var body: some View {
        if padded {
            GeometryReader { g in
                let s = min(g.size.width, g.size.height)
                AppIconView().frame(width: s * 0.8, height: s * 0.8)
                    .shadow(color: .black.opacity(0.35), radius: s * 0.012, x: 0, y: s * 0.008)
                    .frame(width: s, height: s)
            }
        } else { tile }
    }
    var tile: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            let r = s * 0.27          // ring radius
            let w = s * 0.125         // stroke width
            let c = CGPoint(x: s / 2, y: s / 2)
            let ang = Angle(degrees: -42)   // where the open end of the "G" stops
            let end = CGPoint(x: c.x + r * CGFloat(cos(ang.radians)), y: c.y + r * CGFloat(sin(ang.radians)))
            let ring = AngularGradient(stops: [.init(color: Color(hex: 0x5BE3A8), location: 0.0), .init(color: Color(hex: 0x3FB6C8), location: 0.18),
                                               .init(color: Color(hex: 0x4F86F0), location: 0.45), .init(color: Color(hex: 0x6F8CFF), location: 0.88)],
                                       center: .center, angle: .degrees(0))
            ZStack {
                RoundedRectangle(cornerRadius: s * 0.225, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0x1D2A5E), Color(hex: 0x0C1124)], startPoint: .topLeading, endPoint: .bottomTrailing))
                RoundedRectangle(cornerRadius: s * 0.225, style: .continuous)
                    .fill(RadialGradient(colors: [Color(hex: 0x4169E1).opacity(0.38), .clear], center: UnitPoint(x: 0.3, y: 0.22), startRadius: 0, endRadius: s * 0.75))
                RoundedRectangle(cornerRadius: s * 0.225 - s * 0.004, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.28), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom), lineWidth: s * 0.008)
                // soft glow under the ring
                Circle().trim(from: 0, to: 0.884).stroke(Color(hex: 0x4F86F0).opacity(0.55), style: StrokeStyle(lineWidth: w * 1.6, lineCap: .round))
                    .frame(width: r * 2, height: r * 2).blur(radius: s * 0.04).position(c)
                // the "G"
                Circle().trim(from: 0, to: 0.884).stroke(ring, style: StrokeStyle(lineWidth: w, lineCap: .round))
                    .frame(width: r * 2, height: r * 2).position(c)
                Path { p in p.move(to: CGPoint(x: c.x + r * 0.02, y: c.y)); p.addLine(to: CGPoint(x: c.x + r, y: c.y)) }
                    .stroke(LinearGradient(colors: [Color(hex: 0x4F86F0), Color(hex: 0x5BE3A8)], startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: w, lineCap: .round))
                // particle released from the open end
                Circle().fill(Color(hex: 0x9FE9FF).opacity(0.55)).frame(width: w * 1.9, height: w * 1.9).blur(radius: s * 0.02).position(end)
                Circle().fill(.white).frame(width: w * 0.62, height: w * 0.62).position(end)
                Circle().fill(Color(hex: 0x6FA8FF)).frame(width: w * 0.34, height: w * 0.34).position(x: end.x + r * 0.5, y: end.y - r * 0.2)
                Circle().fill(Color(hex: 0x5BE3A8)).frame(width: w * 0.22, height: w * 0.22).position(x: end.x + r * 0.28, y: end.y - r * 0.62)
            }.frame(width: s, height: s)
        }.accessibilityHidden(true)
    }
}

struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async {
            guard let w = v.window else { return }
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.styleMask.insert(.fullSizeContentView)
            w.styleMask.remove(.resizable)
            [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].forEach { w.standardWindowButton($0)?.isHidden = true }
            w.isMovableByWindowBackground = true
            w.backgroundColor = NSColor(T.bgWindow)
            w.appearance = NSAppearance(named: .darkAqua)
        }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct TopBar: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        HStack(spacing: 10) {
            AppIconView().frame(width: 28, height: 28)
            Text("Gluon").font(.system(size: 15, weight: .bold)).foregroundColor(T.text1)
            Text(verbatim: "v" + m.version).font(.system(size: 11)).foregroundColor(T.text2)
            Spacer()
            Button { m.showSettings = true } label: { Image(systemName: "gearshape") }
                .buttonStyle(RoundIcon()).accessibilityLabel(Text("Settings")).keyboardShortcut(",").help(Text("Settings"))
            Button { NSApp.keyWindow?.miniaturize(nil) } label: { Image(systemName: "minus") }
                .buttonStyle(RoundIcon()).accessibilityLabel(Text("Minimize")).help(Text("Minimize"))
            Button { NSApp.keyWindow?.performClose(nil) } label: { Image(systemName: "xmark") }
                .buttonStyle(RoundIcon()).accessibilityLabel(Text("Close")).help(Text("Close"))
        }.padding(.horizontal, 20).frame(height: 56)
    }
}

/// Discreet author credit with a link that invites people to star the project on GitHub.
struct CreditFooter: View {
    static let repo = URL(string: "https://github.com/douglasjunior/gluon")!
    @State private var hover = false
    var body: some View {
        HStack(spacing: 6) {
            Text("Made by Douglas Nassif Roma Junior")
            Text(verbatim: "·")
            Button { NSWorkspace.shared.open(Self.repo) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "star").font(.system(size: 10))
                    Text("Star Gluon on GitHub").underline(hover)
                }.foregroundColor(hover ? T.text1 : T.text2)
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help(Text(verbatim: Self.repo.absoluteString))
            .accessibilityHint(Text(verbatim: Self.repo.absoluteString))
        }
        .font(.system(size: 11)).foregroundColor(T.text3)
        .frame(maxWidth: .infinity).padding(.bottom, 12).padding(.top, 2)
    }
}

/// Small text link that opens a URL in the browser; brightens and underlines on hover (same style as the credit footer).
struct LinkText: View {
    let url: URL
    var icon: String? = nil
    let title: LocalizedStringKey?
    var verbatim: String? = nil
    @State private var hover = false
    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon).font(.system(size: 10)) }
                if let verbatim { Text(verbatim: verbatim).underline(hover) } else if let title { Text(title).underline(hover) }
            }.foregroundColor(hover ? T.text1 : T.text2)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(Text(verbatim: url.absoluteString))
        .accessibilityHint(Text(verbatim: url.absoluteString))
    }
}

struct Stepper: View {
    var current: Int   // 0...3
    let names: [LocalizedStringKey] = ["Your Mac", "DirectX 12", "Steam", "Done"]
    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<4, id: \.self) { i in
                HStack(spacing: 6) {
                    if i < current { Image(systemName: "checkmark") } else { Text(verbatim: "\(i + 1)").fontWeight(.bold) }
                    Text(names[i])
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(i < current ? T.green : (i == current ? .white : T.text3))
                .padding(.vertical, 5).padding(.horizontal, 12)
                .background(Capsule().fill(i == current ? T.blue : Color.clear))
                .overlay(Capsule().strokeBorder(i == current ? Color.clear : (i < current ? T.green.opacity(0.5) : T.borderSubtle), lineWidth: 1))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(verbatim: L("Step %lld of 4", i + 1)) + Text(verbatim: ", ") + Text(names[i]) + Text(verbatim: i == current ? ", " + L("current") : ""))
                if i < 3 { Image(systemName: "chevron.right").font(.system(size: 10)).foregroundColor(T.text3) }
            }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var m: AppModel
    var stepIndex: Int? {
        switch m.route { case .check: return 0; case .directx: return 1; case .connect, .preview, .progress: return m.previewMode == .install ? 2 : nil; default: return nil }
    }
    /// The credit line is shown only on the calm screens (welcome and home), never on progress screens or over dialogs.
    var showsCredit: Bool { m.route == .welcome || m.route == .home }
    var body: some View {
        ZStack {
            T.bgWindow.ignoresSafeArea()
            VStack(spacing: 0) {
                TopBar()
                if let s = stepIndex { Stepper(current: s).padding(.bottom, 12) }
                Group {
                    if m.moveNeeded { MoveView() } else { screen }
                }.padding(.horizontal, 40).frame(maxWidth: .infinity, maxHeight: .infinity)
                if showsCredit && !m.moveNeeded { CreditFooter() }
            }
            .disabled(m.modalOpen)   // keeps Return / Esc from reaching the screen behind an open dialog
            overlays
            WindowConfigurator().frame(width: 0, height: 0)
        }
        .frame(minWidth: 900, idealWidth: 960, minHeight: 560, idealHeight: 600)
        .preferredColorScheme(.dark)
    }
    @ViewBuilder var screen: some View {
        switch m.route {
        case .welcome: WelcomeView()
        case .check: CheckView()
        case .directx: DirectXView()
        case .connect: ConnectView()
        case .preview: PreviewView()
        case .progress: ProgressScreen()
        case .home: HomeView()
        }
    }
    @ViewBuilder var overlays: some View {
        if m.showSteamChoice { SteamChoiceDialog() }
        if let p = m.quitPrompt {
            switch p {
            case .install:
                ConfirmDialog(title: "Quit Steam now?", message: "Steam is open. Gluon will close it and open it again when finished. Downloads in progress will pause.", confirm: "Quit Steam",
                              onConfirm: { m.acceptQuitPrompt() }, onCancel: { m.cancelQuitPrompt() })
            case .changeDefault:
                ConfirmDialog(title: "Quit and reopen Steam?", message: "Steam has to restart for this change to take effect. Downloads in progress will pause.", confirm: "Quit and reopen Steam",
                              onConfirm: { m.acceptQuitPrompt() }, onCancel: { m.cancelQuitPrompt() })
            case .openSteam:
                ConfirmDialog(title: "Restart Steam to use Gluon?", message: "Steam is already open. It has to be restarted for Gluon to be registered and set as the default. Gluon will close it and open it again. Downloads in progress will pause.", confirm: "Quit and reopen",
                              onConfirm: { m.acceptQuitPrompt() }, onCancel: { m.cancelQuitPrompt() })
            }
        }
        if m.showPostpone {
            ConfirmDialog(title: "Do this later?", message: "DirectX 12 games won't start until you add it. You can add it any time from the Gluon window.",
                          confirm: "Do this later", cancel: "Cancel", onConfirm: { m.postponeGptk() }, onCancel: { m.showPostpone = false })
        }
        if m.showCancel {
            ConfirmDialog(title: "Undo the steps so far?", message: "Gluon will stop and put back what it already changed.", confirm: "Undo and stop", cancel: "Keep going",
                          destructive: true, onConfirm: { m.cancelJob() }, onCancel: { m.showCancel = false })
        }
        if m.showRemoveConfirm {
            ConfirmDialog(title: m.previewMode == .restore ? "Restore Steam?" : "Uninstall Gluon?",
                          message: m.previewMode == .restore
                            ? "Steam will close and open again. Gluon is taken out of Steam and Steam goes back to how it was. Your games and saves are not deleted."
                            : "Steam will close and open again. Gluon is taken out of Steam, and Gluon's files, including the DirectX 12 toolkit you added, are deleted from this Mac. Your games and saves are not deleted.",
                          confirm: m.previewMode == .restore ? "Restore Steam" : "Uninstall Gluon", destructive: true,
                          onConfirm: { m.showRemoveConfirm = false; m.startJob() }, onCancel: { m.showRemoveConfirm = false })
        }
        if m.showSettings { SettingsView() }
        if m.showAppManagement { AppManagementDialog() }
    }
}
