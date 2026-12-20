import Foundation

/// Where Steam keeps one installed game: the library that holds it, and the folders below it. Steam puts the game's
/// install folder and its Wine data (`compatdata/<appid>`, with the prefix in `pfx`) in the same library.
public struct GameInstallation: Equatable {
    public let appId: String
    /// The Steam library folder (the one holding `steamapps`).
    public let library: URL
    /// The folder name under `steamapps/common`, from the appmanifest's `installdir`.
    public let installDir: String

    public init(appId: String, library: URL, installDir: String) {
        self.appId = appId
        self.library = library
        self.installDir = installDir
    }

    public var installPath: URL {
        library.appendingPathComponent("steamapps/common").appendingPathComponent(installDir)
    }

    /// Steam's `STEAM_COMPAT_DATA_PATH` for the game.
    public var compatData: URL {
        library.appendingPathComponent("steamapps/compatdata").appendingPathComponent(appId)
    }
}
