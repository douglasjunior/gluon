import SwiftUI
import GluonCore

// Debug builds only: the screens rendered for design review are not part of the shipped app.
#if DEBUG
/// Hidden debug helper: `--snapshot <dir>` renders each screen to a PNG.
/// Headless: no Dock icon, no visible window, always exits (a watchdog ends the process if rendering stalls).
@MainActor
enum SnapshotRunner {
    private static let windowSize = NSSize(width: 960, height: 600)
    private static let watchdogSeconds: TimeInterval = 180
    private static let settleSeconds: TimeInterval = 0.6

    static func run(dir: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance = NSAppearance(named: .darkAqua)
        DispatchQueue.global().asyncAfter(deadline: .now() + watchdogSeconds) {
            FileHandle.standardError.write(Data("gluon: snapshot watchdog expired\n".utf8))
            exit(3)
        }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let window = offscreenWindow()
        var written = 0
        for (name, setup) in SnapshotScenes.all {
            let model = AppModel()
            SnapshotScenes.prepare(model)
            setup(model)
            let host = NSHostingView(rootView: ContentView().environmentObject(model))
            host.frame = NSRect(origin: .zero, size: windowSize)
            window.contentView = host
            window.setContentSize(windowSize)
            spin(settleSeconds)
            guard let view = window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
                written += 1
            }
        }
        print("snapshots: wrote \(written) of \(SnapshotScenes.all.count) to \(dir)")
        exit(0)
    }

    private static func offscreenWindow() -> NSWindow {
        let farAway = NSRect(origin: NSPoint(x: -30000, y: -30000), size: windowSize)
        let window = NSWindow(contentRect: farAway, styleMask: [.titled, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderBack(nil)
        return window
    }

    /// Runs the main run loop so SwiftUI lays out and renders before the view is captured.
    private static func spin(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
    }
}
#endif
