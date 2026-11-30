import SwiftUI
import GluonCore

struct GluonApp: App {
    @StateObject private var model = AppModel()
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .onAppear { NSApp.appearance = NSAppearance(named: .darkAqua); model.bootstrap() }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
    }
}

let usage = """
Gluon — runs Windows games from Steam on Apple silicon Macs.

Usage: Gluon [options]
  --dry-run          Do not change Steam or any file (testing).
  --snapshot <dir>   Hidden: render every screen to PNG files in <dir> without opening a window, then exit.
  --icon <png>       Hidden: render the 1024 px app icon to <png>, then exit.
  -h, --help         Show this text and exit.

Environment: GLUON_APP_SUPPORT, GLUON_STEAM_SUPPORT, GLUON_APP_RUNTIME, GLUON_GPTK_DIR redirect Gluon's folders.
"""

let args = CommandLine.arguments
let known: Set<String> = ["--dry-run", "--snapshot", "--icon", "--help", "-h"]
if args.contains("--help") || args.contains("-h") {
    print(usage); exit(0)
} else if let bad = args.dropFirst().first(where: { $0.hasPrefix("--") && !known.contains($0) }) {
    FileHandle.standardError.write(Data("Gluon: unknown option \(bad)\n\(usage)\n".utf8)); exit(2)
} else if let i = args.firstIndex(of: "--icon") {
    guard i + 1 < args.count else { FileHandle.standardError.write(Data("Gluon: --icon needs a file path\n".utf8)); exit(2) }
    MainActor.assumeIsolated { IconWriter.write(to: args[i + 1]) }
} else if let i = args.firstIndex(of: "--snapshot") {
    guard i + 1 < args.count else { FileHandle.standardError.write(Data("Gluon: --snapshot needs a folder\n".utf8)); exit(2) }
    MainActor.assumeIsolated { SnapshotRunner.run(dir: args[i + 1]) }
} else {
    GluonApp.main()
}
