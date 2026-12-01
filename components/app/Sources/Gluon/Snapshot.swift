import SwiftUI
import GluonCore

/// Hidden debug helpers: `--snapshot <dir>` renders each screen to a PNG, `--icon <png>` renders the app icon.
enum IconWriter {
    @MainActor static func write(to path: String) {
        let r = ImageRenderer(content: AppIconView(padded: true).frame(width: 1024, height: 1024))
        r.scale = 1
        if let img = r.nsImage, let t = img.tiffRepresentation, let rep = NSBitmapImageRep(data: t),
           let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: path)) }
    }
}

/// Headless: no Dock icon, no visible window, always exits (a watchdog ends the process if rendering stalls).
@MainActor
enum SnapshotRunner {
    static func run(dir: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance = NSAppearance(named: .darkAqua)
        DispatchQueue.global().asyncAfter(deadline: .now() + 180) { FileHandle.standardError.write(Data("gluon: snapshot watchdog expired\n".utf8)); exit(3) }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let win = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 960, height: 600), styleMask: [.titled, .fullSizeContentView],
                           backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.alphaValue = 0
        win.ignoresMouseEvents = true
        win.orderBack(nil)
        var written = 0
        for (name, setup) in scenes {
            let model = AppModel()
            model.moveNeeded = false; model.steamChecked = true
            model.steamInstalls = steam; model.selectedSteam = steam[0].path
            setup(model)
            let host = NSHostingView(rootView: ContentView().environmentObject(model))
            host.frame = NSRect(x: 0, y: 0, width: 960, height: 600)
            win.contentView = host
            win.setContentSize(NSSize(width: 960, height: 600))
            spin(0.6)
            guard let v = win.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            v.cacheDisplay(in: v.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: dir + "/" + name + ".png")); written += 1 }
        }
        print("snapshots: wrote \(written) of \(scenes.count) to \(dir)")
        exit(0)
    }
    static func spin(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
    }

    static let steam = [SteamInstall(path: "/Applications/Steam.app", exists: true), SteamInstall(path: "/Users/player/Applications/Steam.app", exists: false)]
    static func chk(rosetta: CheckStatus = .needsAction) -> [CheckItem] {
        [CheckItem(id: .chip, status: .ok, detail: L("This Mac has an Apple chip.")), CheckItem(id: .macos, status: .ok, detail: L("macOS %@", "27.2")),
         CheckItem(id: .rosetta, status: rosetta, detail: rosetta == .ok ? L("Installed.") : L("Not installed yet. Gluon needs it to run Windows games.")),
         CheckItem(id: .steam, status: .ok, detail: L("Found at %@", "/Applications/Steam.app")),
         CheckItem(id: .space, status: .ok, detail: L("%lld GB free (about %lld GB needed).", 182, 2))]
    }
    static func tasks(_ m: AppModel, failedAt: String? = nil, detail: String? = nil) {
        m.jobTitle = L("Setting up Gluon"); m.previewMode = .install; m.failed = failedAt != nil
        m.tasks = [TaskRow(id: "quit", title: L("Quit Steam"), detail: L("Done"), status: .done, seconds: 4),
                   TaskRow(id: "register", title: L("Connect Gluon to Steam"), detail: L("Done"), status: .done, seconds: 1),
                   TaskRow(id: "enabler", title: L("Prepare the Steam app"), detail: L("Preparing the Steam app. This can take a minute…"), status: .running, seconds: nil),
                   TaskRow(id: "default", title: L("Use Gluon for Windows games"), detail: L("Windows-only games")),
                   TaskRow(id: "reopen", title: L("Reopen Steam"), detail: L("Waiting"))]
        if let f = failedAt, let i = m.tasks.firstIndex(where: { $0.id == f }) { m.tasks[i].status = .failed; m.tasks[i].detail = detail ?? "" }
    }
    static func games(_ m: AppModel) {
        m.state.steamMode = .installed; m.state.defaultForWindowsGames = true; m.state.lastCheck = Date().addingTimeInterval(-3600 * 5); m.state.setupComplete = true; m.gptkImported = true
        m.games = [GameEntry(id: "1", name: "Sample Game One", lastPlayed: Date().addingTimeInterval(-3 * 86400), sizeOnDisk: 2_100_000_000, isDefault: true),
                   GameEntry(id: "2", name: "Sample Game Two With A Long Title That Keeps Going", lastPlayed: Date().addingTimeInterval(-9 * 86400), sizeOnDisk: 16_000_000_000, isDefault: true),
                   GameEntry(id: "3", name: "Sample Game Three", lastPlayed: nil, sizeOnDisk: 700_000_000, isDefault: true)]
    }
    static let scenes: [(String, (AppModel) -> Void)] = [
        ("01-welcome", { $0.route = .welcome }),
        ("02-check-needs-action", { $0.checks = chk(); $0.route = .check }),
        ("02b-check-all-ok", { $0.checks = chk(rosetta: .ok); $0.route = .check }),
        ("02c-check-errors", { m in
            m.checks = [CheckItem(id: .chip, status: .failed, detail: L("This Mac has an Intel chip. Gluon only works on Macs with an Apple chip (M1 or newer).")),
                        CheckItem(id: .macos, status: .failed, detail: L("macOS %@ is too old. Update to macOS 13 or newer in System Settings, then check again.", "12.6")),
                        CheckItem(id: .rosetta, status: .needsAction, detail: L("The install did not finish. Press Install again and enter your Mac password when asked.")),
                        CheckItem(id: .steam, status: .needsAction, detail: L("Steam is not installed. Download it, install it, then press Check again.")),
                        CheckItem(id: .space, status: .failed, detail: L("Only %lld GB free. Gluon needs about %lld GB. Free up some space, then check again.", 1, 2))]
            m.route = .check }),
        ("02d-check-running", { m in
            m.checks = [CheckItem(id: .chip, status: .ok, detail: L("This Mac has an Apple chip.")), CheckItem(id: .macos, status: .ok, detail: L("macOS %@", "27.2")),
                        CheckItem(id: .rosetta, status: .checking, detail: L("Checking…")), CheckItem(id: .steam, status: .checking, detail: L("Checking…")),
                        CheckItem(id: .space, status: .ok, detail: L("%lld GB free (about %lld GB needed).", 182, 2))]
            m.route = .check }),
        ("03-directx-found", { $0.gptkImported = false; $0.gptkFound = URL(fileURLWithPath: "/x/Game_Porting_Toolkit_4.0.dmg"); $0.route = .directx }),
        ("03b-directx-empty", { $0.gptkImported = false; $0.route = .directx }),
        ("03c-directx-error", { $0.gptkImported = false; $0.gptkError = L("That file is not the Game Porting Toolkit. Download it again from Apple's page, then drop it here."); $0.route = .directx }),
        ("03d-directx-busy", { $0.gptkImported = false; $0.gptkBusy = true; $0.route = .directx }),
        ("03e-directx-details", { $0.gptkImported = false; $0.showDirectXDetails = true; $0.route = .directx }),
        ("04-directx-ready", { $0.gptkImported = true; $0.gptkSource = "Game_Porting_Toolkit_4.0.dmg"; $0.route = .directx }),
        ("05-connect-install", { $0.choice = .install; $0.route = .connect }),
        ("05b-connect-try-out", { $0.choice = .compat; $0.compatNote = L("Gluon could not open Steam. Open Steam yourself, or go back and choose Install into Steam."); $0.route = .connect }),
        ("05e-connect-install-only", { $0.tryOutAvailable = false; $0.route = .connect }),
        ("05c-connect-steam-missing", { $0.steamInstalls = []; $0.selectedSteam = nil; $0.route = .connect }),
        ("05d-connect-app-management", { $0.showAppManagement = true; $0.route = .connect }),
        ("06-steam-choice", { $0.route = .connect; $0.showSteamChoice = true; $0.steamInstalls = steam + [SteamInstall(path: "/Volumes/Games/Steam.app", exists: true)] }),
        ("07-preview-install", { $0.previewMode = .install; $0.setDefault = true; $0.route = .preview }),
        ("07b-preview-install-details", { $0.previewMode = .install; $0.setDefault = false; $0.showPreviewDetails = true; $0.route = .preview }),
        ("07c-preview-restore", { $0.previewMode = .restore; $0.route = .preview }),
        ("07d-preview-uninstall", { $0.previewMode = .uninstall; $0.route = .preview }),
        ("08-progress-running", { tasks($0); $0.route = .progress }),
        ("08b-progress-failed", { m in tasks(m, failedAt: "enabler", detail: L("Something went wrong. Press Try again. If it keeps happening, open Show details and share the log in a bug report.")); m.route = .progress }),
        ("08c-progress-app-management", { m in tasks(m, failedAt: "enabler", detail: L("Allow it in System Settings, then press Try again.")); m.showAppManagement = true; m.route = .progress }),
        ("08d-progress-quit-failed", { m in
            tasks(m, failedAt: "quit", detail: L("Steam is still open. Quit Steam yourself (Steam menu, then Quit), then press Try again."))
            m.tasks[0].seconds = nil; m.tasks[2].status = .waiting; m.tasks[2].detail = L("Waiting"); m.route = .progress }),
        ("08e-progress-restoring", { m in
            m.jobTitle = L("Restoring Steam"); m.previewMode = .restore; m.failed = false
            m.tasks = [TaskRow(id: "quit", title: L("Quit Steam"), detail: L("Done"), status: .done, seconds: 3),
                       TaskRow(id: "remove", title: L("Remove Gluon from Steam"), detail: L("Undoing the changes…"), status: .running),
                       TaskRow(id: "reopen", title: L("Reopen Steam"), detail: L("Waiting"))]
            m.route = .progress }),
        ("09-home", { games($0); $0.route = .home }),
        ("09b-home-try-out", { games($0); $0.state.steamMode = .compatibility; $0.state.defaultForWindowsGames = false; $0.route = .home }),
        ("10-home-dx12-postponed", { games($0); $0.gptkImported = false; $0.state.gptkPostponed = true; $0.route = .home }),
        ("10b-home-needs-setup", { games($0); $0.gptkImported = false; $0.route = .home }),
        ("10c-home-empty", { games($0); $0.games = []; $0.route = .home }),
        ("10d-home-steam-missing", { games($0); $0.steamInstalls = []; $0.selectedSteam = nil; $0.state.steamAppPath = nil; $0.route = .home }),
        ("11-settings", { games($0); $0.route = .home; $0.showSettings = true }),
        ("11b-settings-options-off", { games($0); $0.settings.overlayShim = false; $0.settings.msync = false; $0.settings.verboseLogging = true; $0.route = .home; $0.showSettings = true }),
        ("09d-home-try-out-steam-updated", { games($0); $0.state.steamMode = .compatibility; $0.tryOutAvailable = false; $0.route = .home }),
        ("09c-home-default-off", { games($0); $0.state.defaultForWindowsGames = false; $0.route = .home }),
        ("09e-home-default-pending", { games($0); $0.state.defaultForWindowsGames = true; $0.configDefault = false; $0.steamRunning = true; $0.route = .home }),
        ("12-quit-steam-confirm", { games($0); $0.previewMode = .install; $0.route = .preview; $0.quitPrompt = .install }),
        ("13-postpone-confirm", { $0.gptkImported = false; $0.route = .directx; $0.showPostpone = true }),
        ("14-cancel-confirm", { tasks($0); $0.route = .progress; $0.showCancel = true }),
        ("15-restore-confirm", { $0.previewMode = .restore; $0.route = .preview; $0.showRemoveConfirm = true }),
        ("15b-uninstall-confirm", { $0.previewMode = .uninstall; $0.route = .preview; $0.showRemoveConfirm = true }),
        ("16-move-to-applications", { $0.moveNeeded = true }),
        ("16b-move-failed", { $0.moveNeeded = true; $0.moveFailed = true }),
    ]
}
