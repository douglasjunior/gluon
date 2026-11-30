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

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--icon"), i + 1 < args.count {
    MainActor.assumeIsolated { IconWriter.write(to: args[i + 1]) }
} else if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    MainActor.assumeIsolated { SnapshotRunner.run(dir: args[i + 1]) }
} else {
    GluonApp.main()
}
