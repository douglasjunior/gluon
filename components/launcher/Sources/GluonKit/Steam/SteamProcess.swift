import Foundation

/// The macOS Steam client's process.
public enum SteamProcess {
    /// The client's executable name.
    public static let name = "steam_osx"

    public static func isRunning() -> Bool {
        Spawn.run(["/usr/bin/pgrep", "-x", name], env: [:], quiet: true) == 0
    }
}
