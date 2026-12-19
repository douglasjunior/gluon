import Foundation
import GluonKit

extension AppModel {
    /// The setup screens run as setup until it is complete (the first run, or after Uninstall). Opened from Home
    /// afterwards (its DirectX 12 and Steam connection cards), they show no stepper and lead back to Home.
    var inSetup: Bool { !state.setupComplete }

    /// The setup screens in order. The DirectX 12 step is there whatever runtime is chosen: a game that needs Apple's
    /// toolkit runs on the runtime that has it, whichever is the default (`DirectXView` says so).
    var setupRoutes: [Route] { [.variant, .check, .directx, .connect] }

    /// The runtime that DirectX 12 screen speaks for: the one chosen in setup, else the default.
    var directXVariant: WineVariant { inSetup ? setupVariant ?? defaultVariant : defaultVariant }

    /// The stepper position of a route during setup: the install's preview and progress are part of the Steam step.
    func setupStep(of route: Route) -> Int? {
        guard inSetup else { return nil }
        switch route {
        case .preview, .progress: return previewMode.isSetup ? setupRoutes.firstIndex(of: .connect) : nil
        default: return setupRoutes.firstIndex(of: route)
        }
    }

    func goToNextSetupStep(after route: Route) {
        guard inSetup else { return go(.home) }
        guard let index = setupRoutes.firstIndex(of: route), index + 1 < setupRoutes.count else { return }
        go(setupRoutes[index + 1])
    }

    func goToPreviousSetupStep(before route: Route) {
        guard inSetup else { return go(.home) }
        guard let index = setupRoutes.firstIndex(of: route), index > 0 else { return go(.welcome) }
        go(setupRoutes[index - 1])
    }
}
