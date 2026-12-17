import SwiftUI

extension Route {
    /// The stepper's name for a setup screen (`AppModel.setupRoutes`); nil for the screens outside setup.
    var setupStepName: LocalizedStringKey? {
        switch self {
        case .variant: return "Mode"
        case .check: return "Your Mac"
        case .directx: return "DirectX 12"
        case .connect: return "Steam"
        case .welcome, .preview, .progress, .home: return nil
        }
    }
}
