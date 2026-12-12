import SwiftUI

struct GluonApp: App {
    @NSApplicationDelegateAdaptor(GluonAppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .onAppear {
                    NSApp.appearance = NSAppearance(named: .darkAqua)
                    model.bootstrap()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
    }
}
