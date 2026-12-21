import Foundation

/// Layout of the Wine profile inside a prefix: drive_c/users/<wine name> is the real directory, steamuser is a
/// relative symlink to it (Proton convention, what Steam Cloud follows). Nothing is ever deleted: conflicting
/// copies go to <prefix>/gluon-profile-backup/<timestamp>/.
struct ProfileLayout {
    static let steamuserName = "steamuser"
    static let backupDirName = "gluon-profile-backup"

    let variant: WineVariant
    let login: String
    let ops: Ops

    // MARK: Pure: names

    /// Profile directory names any variant's Wine may have used in this prefix (`WineVariant.profileName`); the one
    /// the current variant really uses comes first.
    var profileNames: [String] {
        let preferred = ([variant] + WineVariant.allCases.filter { $0 != variant }).map { $0.profileName(login: login) }
        var names: [String] = []
        for name in preferred where !name.isEmpty && name != Self.steamuserName && name != "Public"
            && !names.contains(name) {
            names.append(name)
        }
        return names
    }

    /// The folder of a prefix that holds the Windows profiles.
    static func usersDir(_ prefix: String) -> String { FileSystem.join(PrefixSlots.driveC(of: prefix), "users") }

    /// The profile Steam Cloud follows: steamuser, a link to the real profile once `ensureSteamuser` ran.
    static func steamuserDir(_ prefix: String) -> String { FileSystem.join(usersDir(prefix), steamuserName) }

    /// The real profile directory Wine uses; steamuser is only a symlink to it.
    func profileDir(_ prefix: String) -> String { FileSystem.join(Self.usersDir(prefix), profileNames[0]) }

    private func backupRoot(_ prefix: String, stamp: String) -> String {
        FileSystem.join(prefix, Self.backupDirName, stamp)
    }

    // MARK: steamuser

    /// Makes drive_c/users/steamuser a relative symlink to the profile Wine really uses, migrating old layouts
    /// (steamuser real + Wine name symlinked is swapped, two real profiles are merged). Idempotent.
    func ensureSteamuser(_ prefix: String) {
        let users = Self.usersDir(prefix)
        if !FileSystem.isDir(users) { return }
        let names = profileNames
        guard let primary = names.first else { return }
        let stamp = ops.stamp()
        guard linkSteamuser(users: users, prefix: prefix, primary: primary, stamp: stamp) else { return }
        for name in names.dropFirst() {
            aliasProfile(name, users: users, prefix: prefix, primary: primary, stamp: stamp)
        }
    }

    /// Returns false when steamuser was left alone or could not be linked (the alias step is then skipped).
    private func linkSteamuser(users: String, prefix: String, primary: String, stamp: String) -> Bool {
        let real = FileSystem.join(users, primary)
        let steam = FileSystem.join(users, Self.steamuserName)
        let steamIsRealDir = { FileSystem.isDir(steam) && !FileSystem.isLink(steam) }
        do {
            if FileSystem.isLink(real) {
                guard steamIsRealDir() else { return false }   // dangling or unknown: leave alone
                // Old layout: swap, steamuser's data becomes the real profile.
                try ops.unlink(real)
                try ops.rename(steam, real)
            } else if !FileSystem.entryExists(real) {
                guard steamIsRealDir() else { return false }   // fresh prefix: Wine creates it
                try ops.rename(steam, real)
            } else if steamIsRealDir() {
                let trash = FileSystem.join(backupRoot(prefix, stamp: stamp), Self.steamuserName)
                try mergeMissing(steam, real, trash)
                if FileSystem.isDir(steam) {                           // could not be emptied: keep the rest as backup
                    try ops.createDirectories(FileSystem.dirname(trash))
                    try ops.move(steam, trash + ".rest")
                }
            }
            if FileSystem.isLink(steam) && FileSystem.readlink(steam) != primary { try ops.unlink(steam) }
            if !FileSystem.entryExists(steam) { try ops.symlink(primary, steam) }
            return true
        } catch {
            ops.notice("gluon: could not link steamuser to \(primary): \(error)\n")
            return false
        }
    }

    /// Other Wine profile names that exist are aliased to the primary one too.
    private func aliasProfile(_ name: String, users: String, prefix: String, primary: String, stamp: String) {
        let path = FileSystem.join(users, name)
        do {
            if FileSystem.isLink(path) {
                if FileSystem.readlink(path) != primary {
                    try ops.unlink(path)
                    try ops.symlink(primary, path)
                }
            } else if FileSystem.isDir(path) {
                let trash = FileSystem.join(backupRoot(prefix, stamp: stamp), name)
                try mergeMissing(path, FileSystem.join(users, primary), trash)
                if FileSystem.isDir(path) {
                    try ops.createDirectories(FileSystem.dirname(trash))
                    try ops.move(path, trash + ".rest")
                }
                try ops.symlink(primary, path)
            }
        } catch {
            ops.notice("gluon: could not link profile \(name) to \(primary): \(error)\n")
        }
    }

    // MARK: Shell folders

    /// Real directories every profile gets, so games find them even before they create them. They hold the user's
    /// data that follows a game from one variant's prefix to another (`PrefixSlots`).
    static let shellDirs = ["Documents", "Saved Games", "AppData/Local", "AppData/Roaming"]

    /// Replaces Wine's shell-folder symlinks that leave the prefix (Documents, Downloads, ... -> Mac home) by real,
    /// empty directories (Steam Cloud only syncs real directories). Only the link is removed, never its target.
    func ensureRealShellDirs(_ prefix: String) {
        let steam = profileDir(prefix)
        if !FileSystem.isDir(steam) || FileSystem.isLink(steam) { return }
        let root = FileSystem.realpath(prefix)
        for parent in [steam, FileSystem.join(steam, "AppData")] {
            guard let names = try? FileSystem.directoryEntries(parent) else { continue }
            for name in names { replaceEscapingLink(FileSystem.join(parent, name), prefixRoot: root) }
        }
        for relative in Self.shellDirs { try? ops.createDirectories(FileSystem.join(steam, relative)) }
    }

    private func replaceEscapingLink(_ path: String, prefixRoot root: String) {
        do {
            if !FileSystem.isLink(path) { return }
            let target = FileSystem.realpath(path)
            if target == root || target.hasPrefix(root + "/") { return }   // alias inside the prefix
            try ops.unlink(path)
            try ops.mkdir(path)
        } catch {
            ops.notice("gluon: could not make \(path) a real directory: \(error)\n")
        }
    }

    // MARK: Legacy folder names

    /// Windows XP folder names and the modern folders they alias.
    private static let legacyPaths = [("My Documents", "Documents"), ("Application Data", "AppData/Roaming"),
                                      ("Local Settings/Application Data", "AppData/Local")]

    /// Maps Windows XP style folder names onto the modern ones: "My Documents" ->
    /// Documents, "Application Data" -> AppData/Roaming, "Local Settings/Application Data" -> AppData/Local, as
    /// relative symlinks. A real legacy directory is merged into the modern one first (newer mtime wins).
    func ensureLegacyUserPaths(_ prefix: String) {
        let steam = profileDir(prefix)
        if !FileSystem.isDir(steam) || FileSystem.isLink(steam) { return }
        let stamp = ops.stamp()
        for (legacy, target) in Self.legacyPaths {
            let path = FileSystem.join(steam, legacy)
            let modern = FileSystem.join(steam, target)
            let backup = FileSystem.join(backupRoot(prefix, stamp: stamp), legacy)
            do {
                try mapLegacyPath(path, to: modern, backup: backup)
            } catch {
                ops.notice("gluon: could not map \(legacy) to \(target): \(error)\n")
            }
        }
    }

    private func mapLegacyPath(_ path: String, to modern: String, backup: String) throws {
        let link = FileSystem.relativePath(modern, from: FileSystem.dirname(path))
        if FileSystem.isLink(path) {
            if FileSystem.readlink(path) == link { return }
            if FileSystem.realpath(path) == FileSystem.realpath(modern) { return }
            try ops.unlink(path)
        } else if FileSystem.isDir(path) {
            if FileSystem.isLink(modern) { return }
            try ops.createDirectories(modern)
            try mergeNewer(path, modern, backup)
            if FileSystem.isDir(path) { return }                       // could not be emptied: keep it
        } else if FileSystem.entryExists(path) {
            return
        }
        try ops.createDirectories(modern)
        try ops.createDirectories(FileSystem.dirname(path))
        try ops.symlink(link, path)
    }
}
