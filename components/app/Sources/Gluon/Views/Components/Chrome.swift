import SwiftUI
import GluonCore

/// Hides the standard window chrome: the app draws its own top bar and keeps the window dark and non-resizable.
struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            window.styleMask.remove(.resizable)
            [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .forEach { window.standardWindowButton($0)?.isHidden = true }
            window.isMovableByWindowBackground = true
            window.backgroundColor = NSColor(Theme.bgWindow)
            window.appearance = NSAppearance(named: .darkAqua)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct TopBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            AppIconView().frame(width: 28, height: 28)
            Text("Gluon").font(.system(size: 15, weight: .bold)).foregroundColor(Theme.text1)
            Text(verbatim: "v" + model.version).font(.system(size: 11)).foregroundColor(Theme.text2)
            Spacer()
            Button { model.presented = .settings } label: { Image(systemName: "gearshape") }
                .buttonStyle(RoundIcon()).accessibilityLabel(Text("Settings")).keyboardShortcut(",")
                .help(Text("Settings"))
            Button { NSApp.keyWindow?.miniaturize(nil) } label: { Image(systemName: "minus") }
                .buttonStyle(RoundIcon()).accessibilityLabel(Text("Minimize")).help(Text("Minimize"))
            Button { NSApp.keyWindow?.performClose(nil) } label: { Image(systemName: "xmark") }
                .buttonStyle(RoundIcon()).accessibilityLabel(Text("Close")).help(Text("Close"))
        }.padding(.horizontal, 20).frame(height: 56)
    }
}

/// The wizard steps shown above the runtime, check, DirectX and connect screens.
struct Stepper: View {
    /// The setup screens in order (`AppModel.setupRoutes`); the stepper ends with Done.
    var routes: [Route]
    var current: Int   // index into `routes`

    private var names: [LocalizedStringKey] { routes.map(Self.name) + ["Done"] }

    private static func name(_ route: Route) -> LocalizedStringKey {
        switch route {
        case .variant: return "Mode"
        case .check: return "Your Mac"
        case .directx: return "DirectX 12"
        case .connect: return "Steam"
        case .welcome, .preview, .progress, .home: return ""   // not setup screens; `setupRoutes` never lists them
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<names.count, id: \.self) { index in
                HStack(spacing: 6) {
                    if index < current {
                        Image(systemName: "checkmark")
                    } else {
                        Text(verbatim: "\(index + 1)").fontWeight(.bold)
                    }
                    Text(names[index])
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(index < current ? Theme.green : (index == current ? .white : Theme.text3))
                .padding(.vertical, 5).padding(.horizontal, 12)
                .background(Capsule().fill(index == current ? Theme.blue : Color.clear))
                .overlay(Capsule().strokeBorder(border(forStep: index), lineWidth: 1))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(accessibilityLabel(forStep: index))
                if index < names.count - 1 {
                    Image(systemName: "chevron.right").font(.system(size: 10)).foregroundColor(Theme.text3)
                }
            }
        }
    }

    private func border(forStep index: Int) -> Color {
        if index == current { return .clear }
        return index < current ? Theme.green.opacity(0.5) : Theme.borderSubtle
    }

    private func accessibilityLabel(forStep index: Int) -> Text {
        Text(verbatim: L("Step %lld of %lld", index + 1, names.count)) + Text(verbatim: ", ")
            + Text(names[index])
            + Text(verbatim: index == current ? ", " + L("current") : "")
    }
}
