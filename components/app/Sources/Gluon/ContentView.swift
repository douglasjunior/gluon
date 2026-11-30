import SwiftUI
import GluonCore

struct AppIconView: View {
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: s * 0.225, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0x5B7CF0), Color(hex: 0x2B3FA8)], startPoint: .top, endPoint: .bottom))
                Image(systemName: "atom").font(.system(size: s * 0.56, weight: .regular)).foregroundColor(.white)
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
                .buttonStyle(RoundIcon()).accessibilityLabel(Text("Settings")).keyboardShortcut(",")
            Button { NSApp.keyWindow?.miniaturize(nil) } label: { Image(systemName: "minus") }
                .buttonStyle(RoundIcon()).accessibilityLabel(Text("Minimize"))
            Button { NSApp.keyWindow?.performClose(nil) } label: { Image(systemName: "xmark") }
                .buttonStyle(RoundIcon()).accessibilityLabel(Text("Close"))
        }.padding(.horizontal, 20).frame(height: 56)
    }
}

struct Stepper: View {
    var current: Int   // 0...3
    let names: [LocalizedStringKey] = ["Check Mac", "DirectX 12", "Steam", "Done"]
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
                .overlay(Capsule().stroke(i == current ? Color.clear : (i < current ? T.green.opacity(0.5) : T.borderSubtle), lineWidth: 1))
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
    var body: some View {
        ZStack {
            T.bgWindow.ignoresSafeArea()
            VStack(spacing: 0) {
                TopBar()
                if let s = stepIndex { Stepper(current: s).padding(.bottom, 12) }
                Group {
                    if m.moveNeeded { MoveView() } else { screen }
                }.padding(.horizontal, 40).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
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
        if m.showQuitConfirm {
            ConfirmDialog(title: "Quit Steam now?", message: "Steam is open. Gluon needs to close it to continue.", confirm: "Quit Steam",
                          onConfirm: { m.startJob() }, onCancel: { m.showQuitConfirm = false })
        }
        if m.showPostpone {
            ConfirmDialog(title: "Do this later?", message: "DirectX 12 games won't start until you add it. You can add it any time from the Gluon window.",
                          confirm: "Do this later", cancel: "Cancel", onConfirm: { m.postponeGptk() }, onCancel: { m.showPostpone = false })
        }
        if m.showCancel {
            ConfirmDialog(title: "Undo the steps so far?", message: "Gluon will stop and put back what it already changed.", confirm: "Undo and stop", cancel: "Keep going",
                          destructive: true, onConfirm: { m.cancelJob() }, onCancel: { m.showCancel = false })
        }
        if m.showSettings { SettingsView() }
    }
}
