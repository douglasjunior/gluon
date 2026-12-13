import Foundation

/// The game drive (ADR 0053), Proton's `gamedrive`: `S:` in the prefix is the folder that holds the Steam library's
/// `steamapps`, so a game installed under `~/Library/Application Support/Steam/steamapps/common/...` runs from
/// `S:\steamapps\common\...` and not from `Z:\Users\...`. Wine names a file through the deepest drive that contains
/// it (`find_drive_nt_root`), so nothing else has to change.
enum GameDrive {
    private static let drive = "s:"

    // MARK: Which folder

    /// The folder `S:` is to point at, or nil when the game has no usable library or the drive is switched off. As
    /// Proton does, the library is the first entry of `STEAM_COMPAT_LIBRARY_PATHS` that holds the game and it must be
    /// a `steamapps` folder whose parent is writable and on the same device. Unlike Proton, an entry that fails the
    /// checks is no drive at all (Proton points the drive at the entry itself). Reads the filesystem to check them.
    static func target(env: [String: String]) -> String? {
        guard env.isOn(EnvKey.gameDrive, default: true), let install = env.nonEmpty(EnvKey.steamCompatInstallPath),
              let list = env.nonEmpty(EnvKey.steamCompatLibraryPaths),
              let library = list.split(separator: ":").map(String.init).first(where: { contains($0, install) })
        else { return nil }
        return validatedParent(ofSteamapps: library)
    }

    /// Whether `path` is inside `folder`, by whole path components.
    private static func contains(_ folder: String, _ path: String) -> Bool {
        path.hasPrefix(FileSystem.normalized(folder) + "/")
    }

    private static func validatedParent(ofSteamapps path: String) -> String? {
        let steamapps = FileSystem.realpath(path)
        let parent = FileSystem.dirname(steamapps)
        guard FileSystem.isDir(steamapps), FileSystem.basename(steamapps) == "steamapps",
              access(parent, W_OK) == 0,
              let inner = FileSystem.statInfo(steamapps), let outer = FileSystem.statInfo(parent),
              inner.st_dev == outer.st_dev else { return nil }
        return parent
    }

    // MARK: Effect

    /// Makes `dosdevices/s:` of the prefix point at `target(env:)`, or removes it when there is none. Done on every
    /// launch because a prefix outlives what set it up: the library may have moved, `GLUON_GAME_DRIVE=0` may be set
    /// now, or `gluon run` may reuse the prefix without Steam's environment (compatdata is per app, so no other game
    /// shares it). Only a link is ever replaced or removed. A failure is a notice and the game starts without the drive.
    static func sync(env: [String: String], prefix: String, ops: Ops) {
        let path = FileSystem.join(prefix, "dosdevices", drive)
        let target = target(env: env)
        do {
            if FileSystem.isLink(path) {
                if let target, FileSystem.readlink(path) == target { return }
                try ops.unlink(path)
            } else if FileSystem.entryExists(path) {
                if target != nil { ops.notice("gluon: could not set up the game drive: \(path) is not a link\n") }
                return
            }
            guard let target else { return }
            try ops.createDirectories(FileSystem.dirname(path))
            try ops.symlink(target, path)
        } catch {
            ops.notice("gluon: could not set up the game drive at \(path): \(error)\n")
        }
    }
}
