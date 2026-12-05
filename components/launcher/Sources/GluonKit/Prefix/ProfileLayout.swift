import Foundation

/// Layout of the Wine profile inside a prefix: drive_c/users/<wine name> is the real directory, steamuser is a
/// relative symlink to it (Proton convention, what Steam Cloud follows). Nothing is ever deleted: conflicting
/// copies go to <prefix>/gluon-profile-backup/<timestamp>/.
struct ProfileLayout {
    static let steamuserName = "steamuser"
    static let backupDirName = "gluon-profile-backup"

    let variant: String
    let login: String
    let ops: Ops

    init(variant: String, login: String, ops: Ops) {
        self.variant = variant
        self.login = login
        self.ops = ops
    }

    // MARK: Pure: names

    /// Profile directory names Wine may use: the CodeWeavers base hardcodes "crossover", upstream Wine names the
    /// profile after $USER. The one the current variant really uses comes first.
    var profileNames: [String] {
        let preferred = variant == Context.Variant.codeWeavers ? ["crossover", login] : [login, "crossover"]
        var names: [String] = []
        for name in preferred where !name.isEmpty && name != Self.steamuserName && name != "Public"
            && !names.contains(name) {
            names.append(name)
        }
        return names
    }

    /// The real profile directory Wine uses; steamuser is only a symlink to it.
    func profileDir(_ prefix: String) -> String { FS.join(prefix, "drive_c", "users", profileNames[0]) }

    private func backupRoot(_ prefix: String, stamp: String) -> String { FS.join(prefix, Self.backupDirName, stamp) }

    // MARK: steamuser

    /// Makes drive_c/users/steamuser a relative symlink to the profile Wine really uses, migrating old layouts
    /// (steamuser real + Wine name symlinked is swapped, two real profiles are merged). Idempotent.
    func ensureSteamuser(_ prefix: String) {
        let users = FS.join(prefix, "drive_c", "users")
        if !FS.isDir(users) { return }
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
        let real = FS.join(users, primary)
        let steam = FS.join(users, Self.steamuserName)
        let steamIsRealDir = { FS.isDir(steam) && !FS.isLink(steam) }
        do {
            if FS.isLink(real) {
                guard steamIsRealDir() else { return false }   // dangling or unknown: leave alone
                // Old layout: swap, steamuser's data becomes the real profile.
                try ops.unlink(real)
                try ops.rename(steam, real)
            } else if !FS.lexists(real) {
                guard steamIsRealDir() else { return false }   // fresh prefix: Wine creates it
                try ops.rename(steam, real)
            } else if steamIsRealDir() {
                let trash = FS.join(backupRoot(prefix, stamp: stamp), Self.steamuserName)
                try mergeMissing(steam, real, trash)
                if FS.isDir(steam) {                           // could not be emptied: keep the rest as backup
                    try ops.makedirs(FS.dirname(trash))
                    try ops.move(steam, trash + ".rest")
                }
            }
            if FS.isLink(steam) && FS.readlink(steam) != primary { try ops.unlink(steam) }
            if !FS.lexists(steam) { try ops.symlink(primary, steam) }
            return true
        } catch {
            ops.stderr("gluon: could not link steamuser to \(primary): \(error)\n")
            return false
        }
    }

    /// Other Wine profile names that exist are aliased to the primary one too.
    private func aliasProfile(_ name: String, users: String, prefix: String, primary: String, stamp: String) {
        let path = FS.join(users, name)
        do {
            if FS.isLink(path) {
                if FS.readlink(path) != primary {
                    try ops.unlink(path)
                    try ops.symlink(primary, path)
                }
            } else if FS.isDir(path) {
                let trash = FS.join(backupRoot(prefix, stamp: stamp), name)
                try mergeMissing(path, FS.join(users, primary), trash)
                if FS.isDir(path) {
                    try ops.makedirs(FS.dirname(trash))
                    try ops.move(path, trash + ".rest")
                }
                try ops.symlink(primary, path)
            }
        } catch {
            ops.stderr("gluon: could not link profile \(name) to \(primary): \(error)\n")
        }
    }

    // MARK: Shell folders

    /// Real directories every profile gets, so games find them even before they create them.
    private static let shellDirs = ["Documents", "Saved Games", "AppData/Local", "AppData/Roaming"]

    /// Replaces Wine's shell-folder symlinks that leave the prefix (Documents, Downloads, ... -> Mac home) by real,
    /// empty directories (Steam Cloud only syncs real directories). Only the link is removed, never its target.
    func ensureRealShellDirs(_ prefix: String) {
        let steam = profileDir(prefix)
        if !FS.isDir(steam) || FS.isLink(steam) { return }
        let root = FS.realpath(prefix)
        for parent in [steam, FS.join(steam, "AppData")] {
            guard let names = try? FS.listdir(parent) else { continue }
            for name in names { replaceEscapingLink(FS.join(parent, name), prefixRoot: root) }
        }
        for relative in Self.shellDirs { try? ops.makedirs(FS.join(steam, relative)) }
    }

    private func replaceEscapingLink(_ path: String, prefixRoot root: String) {
        do {
            if !FS.isLink(path) { return }
            let target = FS.realpath(path)
            if target == root || target.hasPrefix(root + "/") { return }   // alias inside the prefix
            try ops.unlink(path)
            try ops.mkdir(path)
        } catch {
            ops.stderr("gluon: could not make \(path) a real directory: \(error)\n")
        }
    }

    // MARK: Legacy folder names

    /// Windows XP folder names and the modern folders they alias.
    private static let legacyPaths = [("My Documents", "Documents"), ("Application Data", "AppData/Roaming"),
                                      ("Local Settings/Application Data", "AppData/Local")]

    /// Maps Windows XP style folder names onto the modern ones (NotProton's migrate_user_paths): "My Documents" ->
    /// Documents, "Application Data" -> AppData/Roaming, "Local Settings/Application Data" -> AppData/Local, as
    /// relative symlinks. A real legacy directory is merged into the modern one first (newer mtime wins).
    func ensureLegacyUserPaths(_ prefix: String) {
        let steam = profileDir(prefix)
        if !FS.isDir(steam) || FS.isLink(steam) { return }
        let stamp = ops.stamp()
        for (legacy, target) in Self.legacyPaths {
            let path = FS.join(steam, legacy)
            let modern = FS.join(steam, target)
            let backup = FS.join(backupRoot(prefix, stamp: stamp), legacy)
            do {
                try mapLegacyPath(path, to: modern, backup: backup)
            } catch {
                ops.stderr("gluon: could not map \(legacy) to \(target): \(error)\n")
            }
        }
    }

    private func mapLegacyPath(_ path: String, to modern: String, backup: String) throws {
        let link = FS.relpath(modern, start: FS.dirname(path))
        if FS.isLink(path) {
            if FS.readlink(path) == link { return }
            if FS.realpath(path) == FS.realpath(modern) { return }
            try ops.unlink(path)
        } else if FS.isDir(path) {
            if FS.isLink(modern) { return }
            try ops.makedirs(modern)
            try mergeNewer(path, modern, backup)
            if FS.isDir(path) { return }                       // could not be emptied: keep it, do not link over it
        } else if FS.lexists(path) {
            return
        }
        try ops.makedirs(modern)
        try ops.makedirs(FS.dirname(path))
        try ops.symlink(link, path)
    }
}
