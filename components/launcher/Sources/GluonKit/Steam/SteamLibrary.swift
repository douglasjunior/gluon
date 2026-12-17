import Foundation

/// The Steam library that holds the game being launched: the folder that holds its `steamapps`. The one place that
/// finds it; the game drive (`GameDrive`) points `S:` at it and `LegacyCompat` puts `Steam.dll` at its root.
///
/// It comes from `STEAM_COMPAT_INSTALL_PATH` alone, which every launch of a game has, the `run` steps the enabler
/// starts for a CEG game included; Proton's `STEAM_COMPAT_LIBRARY_PATHS` would only name the same ancestor of that
/// path (ADR 0053). The folder is checked as Proton's `get_validated_steamapps_parent` checks it.
struct SteamLibrary: Equatable {
    /// The library folder, the parent of its `steamapps` folder, with symlinks resolved.
    let root: String

    /// What the launch environment says about the game's library.
    enum Lookup: Equatable {
        /// The environment names no game: `STEAM_COMPAT_INSTALL_PATH` is unset or empty, as for `gluon run` outside
        /// Steam. Nothing is known about the library, so nothing that depends on it is to change.
        case noGame
        /// The game is not inside an existing `steamapps/common` folder.
        case noLibrary
        /// The game is in the library at `root`, which fails the checks.
        case unusable(root: String)
        case found(SteamLibrary)
    }

    // MARK: Pure: where

    /// The `steamapps` folder of a game folder `<library>/steamapps/common/<game>[/...]`, as the path names it: the
    /// last `steamapps` component followed by `common`. Nil for a path outside any library.
    static func steamapps(installPath: String) -> String? {
        let parts = FileSystem.normalized(installPath).split(separator: "/", omittingEmptySubsequences: true)
        guard installPath.hasPrefix("/"),
              let index = parts.indices.last(where: { parts[$0] == "steamapps" }),
              index + 1 < parts.count, parts[index + 1] == "common" else { return nil }
        return "/" + parts[...index].joined(separator: "/")
    }

    // MARK: Reads the filesystem

    /// The game's library from the launch environment.
    static func lookup(env: [String: String]) -> Lookup {
        guard let installPath = env.nonEmpty(EnvKey.steamCompatInstallPath) else { return .noGame }
        return lookup(installPath: installPath)
    }

    /// The library that holds the game at `installPath`, checked as Proton checks it: the `steamapps` folder, symlinks
    /// resolved, is still named `steamapps`, and its parent, the library, is writable and on the same device.
    static func lookup(installPath: String) -> Lookup {
        guard let named = steamapps(installPath: installPath) else { return .noLibrary }
        let steamapps = FileSystem.realpath(named)
        let root = FileSystem.dirname(steamapps)
        guard FileSystem.isDir(steamapps) else { return .noLibrary }
        guard FileSystem.basename(steamapps) == "steamapps", FileSystem.isWritable(root),
              let inner = FileSystem.statInfo(steamapps), let outer = FileSystem.statInfo(root),
              inner.st_dev == outer.st_dev else { return .unusable(root: root) }
        return .found(SteamLibrary(root: root))
    }
}
