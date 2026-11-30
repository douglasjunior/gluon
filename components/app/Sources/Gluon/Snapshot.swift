import SwiftUI
import GluonCore

/// Hidden debug helpers: `--snapshot <dir>` renders each screen to a PNG, `--icon <png>` renders the app icon.
enum IconWriter {
    @MainActor static func write(to path: String) {
        let r = ImageRenderer(content: AppIconView().frame(width: 1024, height: 1024))
        r.scale = 1
        if let img = r.nsImage, let t = img.tiffRepresentation, let rep = NSBitmapImageRep(data: t),
           let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: path)) }
    }
}

@MainActor
enum SnapshotRunner {
    static func run(dir: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.appearance = NSAppearance(named: .darkAqua)
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let model = AppModel()
        model.moveNeeded = false
        let win = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 960, height: 600), styleMask: [.titled, .fullSizeContentView],
                           backing: .buffered, defer: false)
        win.contentView = NSHostingView(rootView: ContentView().environmentObject(model))
        win.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        Task { @MainActor in
            for (name, setup) in scenes {
                model.showSettings = false; model.showSteamChoice = false; model.showPostpone = false
                setup(model)
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard let v = win.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                v.cacheDisplay(in: v.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: dir + "/" + name + ".png")) }
            }
            exit(0)
        }
        app.run()
    }

    static let steam = [SteamInstall(path: "/Applications/Steam.app", exists: true), SteamInstall(path: NSHomeDirectory() + "/Applications/Steam.app", exists: false)]
    static func chk(_ r: CheckStatus = .needsAction) -> [CheckItem] {
        [CheckItem(id: .chip, status: .ok, detail: L("This Mac has an Apple chip.")), CheckItem(id: .macos, status: .ok, detail: L("macOS %@", "27.2")),
         CheckItem(id: .rosetta, status: r, detail: r == .ok ? L("Installed.") : L("Needed for Steam helpers.")),
         CheckItem(id: .steam, status: .ok, detail: L("Found at %@", "/Applications/Steam.app")),
         CheckItem(id: .space, status: .ok, detail: L("%lld GB free (about %lld GB needed).", 182, 2))]
    }
    static func tasks(_ m: AppModel) {
        m.jobTitle = L("Setting up Gluon"); m.previewMode = .install; m.failed = false; m.percent = 0.58
        m.tasks = [TaskRow(id: "quit", title: L("Quit Steam"), detail: L("Done"), status: .done, seconds: 4),
                   TaskRow(id: "register", title: L("Register Gluon"), detail: L("Done"), status: .done, seconds: 1),
                   TaskRow(id: "enabler", title: L("Install enabler"), detail: L("Re-signing Steam.app…"), status: .running, seconds: nil),
                   TaskRow(id: "default", title: L("Set default"), detail: L("Windows-only games")),
                   TaskRow(id: "reopen", title: L("Reopen Steam"), detail: L("Waiting"))]
    }
    static let scenes: [(String, (AppModel) -> Void)] = [
        ("01-welcome", { $0.route = .welcome }),
        ("02-check", { $0.checks = chk(); $0.route = .check }),
        ("03-directx", { $0.gptkImported = false; $0.gptkFound = URL(fileURLWithPath: "/x/Game_Porting_Toolkit_4.0.dmg"); $0.route = .directx }),
        ("04-directx-ready", { $0.gptkImported = true; $0.gptkSource = "Game_Porting_Toolkit_4.0.dmg"; $0.route = .directx }),
        ("05-connect", { $0.choice = .install; $0.steamInstalls = steam; $0.selectedSteam = steam[0].path; $0.route = .connect }),
        ("06-steam-choice", { $0.route = .connect; $0.showSteamChoice = true }),
        ("07-preview", { $0.previewMode = .install; $0.setDefault = true; $0.route = .preview }),
        ("08-progress", { tasks($0); $0.route = .progress }),
        ("09-home", { $0.state.steamMode = .installed; $0.state.defaultForWindowsGames = true; $0.state.lastCheck = Date(); $0.gptkImported = true
            $0.games = [GameEntry(id: "1", name: "Sample Game One", lastPlayed: Date().addingTimeInterval(-3 * 86400), sizeOnDisk: 2_100_000_000, isDefault: true),
                        GameEntry(id: "2", name: "Sample Game Two", lastPlayed: Date().addingTimeInterval(-9 * 86400), sizeOnDisk: 16_000_000_000, isDefault: true)]
            $0.route = .home }),
        ("10-home-needs-setup", { $0.gptkImported = false; $0.route = .home }),
        ("11-settings", { $0.route = .home; $0.showSettings = true }),
    ]
}
