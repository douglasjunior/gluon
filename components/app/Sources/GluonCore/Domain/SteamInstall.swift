import Foundation

/// A candidate Steam.app location and whether it exists on disk.
public struct SteamInstall: Equatable, Identifiable {
    public var path: String
    public var exists: Bool
    public var id: String { path }

    public init(path: String, exists: Bool) {
        self.path = path
        self.exists = exists
    }
}
