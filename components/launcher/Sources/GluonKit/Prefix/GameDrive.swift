import Foundation

/// The game drive (ADR 0053), Proton's `gamedrive`: `S:` in the prefix is the game's Steam library (`GameLibrary`), so
/// a game installed under `~/Library/Application Support/Steam/steamapps/common/...` runs from
/// `S:\steamapps\common\...` and not from `Z:\Users\...`. Wine names a file through the deepest drive that contains
/// it (`find_drive_nt_root`), so nothing else has to change.
enum GameDrive {
    private static let drive = "s:"

    /// What a launch does to the drive.
    enum Target: Equatable {
        /// Point `S:` at this folder.
        case link(String)
        /// Remove `S:`: the drive is switched off, or the game has no library that passes the checks.
        case remove
        /// Leave `S:` as it is: the launch names no game, so it says nothing about the drive.
        case keep
    }

    // MARK: Pure: which folder

    /// The drive for the game's library, unless `GLUON_GAME_DRIVE=0`. A launch that names no game keeps the drive, as
    /// it says nothing about the library and the prefix is the game's (compatdata is per app); Proton removes it then.
    static func target(library: GameLibrary.Lookup, env: [String: String]) -> Target {
        guard env.isOn(EnvKey.gameDrive, default: true) else { return .remove }
        switch library {
        case .found(let library): return .link(library.root)
        case .noLibrary, .unusable: return .remove
        case .noGame: return .keep
        }
    }

    // MARK: Effect

    /// Makes `dosdevices/s:` of the prefix what `target(library:env:)` says. Done on every launch because a prefix
    /// outlives what set it up: the library may have moved, or `GLUON_GAME_DRIVE=0` may be set now. Only a link is
    /// ever replaced or removed. A failure is a notice and the game starts without the drive.
    static func sync(library: GameLibrary.Lookup, env: [String: String], prefix: String, ops: Ops) {
        let target = target(library: library, env: env)
        guard target != .keep else { return }
        let path = FileSystem.join(PrefixSlots.dosDevices(of: prefix), drive)
        do {
            if FileSystem.isLink(path) {
                if case .link(let folder) = target, FileSystem.readlink(path) == folder { return }
                try ops.unlink(path)
            } else if FileSystem.entryExists(path) {
                if target != .remove { ops.notice("gluon: could not set up the game drive: \(path) is not a link\n") }
                return
            }
            guard case .link(let folder) = target else { return }
            try ops.createDirectories(FileSystem.dirname(path))
            try ops.symlink(folder, path)
        } catch {
            ops.notice("gluon: could not set up the game drive at \(path): \(error)\n")
        }
    }
}
