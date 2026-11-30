import Foundation

/// Layout of the Wine profile inside a prefix: drive_c/users/<wine name> is the real directory, steamuser is a
/// relative symlink to it (Proton convention, what Steam Cloud follows). Nothing is ever deleted: conflicting
/// copies go to <prefix>/gluon-profile-backup/<timestamp>/.
public struct ProfileLayout {
    public let variant: String
    public let login: String
    public let ops: Ops

    public init(variant: String, login: String, ops: Ops) {
        self.variant = variant
        self.login = login
        self.ops = ops
    }

    /// Profile directory names Wine may use: the CodeWeavers base hardcodes "crossover", upstream Wine names the
    /// profile after $USER. The one the current variant really uses comes first.
    public var profileNames: [String] {
        let names = variant == "cx" ? ["crossover", login] : [login, "crossover"]
        var out: [String] = []
        for n in names where !n.isEmpty && n != "steamuser" && n != "Public" && !out.contains(n) { out.append(n) }
        return out
    }

    /// The real profile directory Wine uses; steamuser is only a symlink to it.
    public func profileDir(_ prefix: String) -> String { FS.join(prefix, "drive_c", "users", profileNames[0]) }

    /// Moves entries of src that dst lacks into dst; whatever conflicts goes to trash.
    func mergeMissing(_ src: String, _ dst: String, _ trash: String) throws {
        for name in try FS.listdir(src).sorted() {
            let s = FS.join(src, name), d = FS.join(dst, name)
            if !FS.lexists(d) {
                try ops.move(s, d)
            } else if FS.isDir(s) && !FS.isLink(s) && FS.isDir(d) && !FS.isLink(d) {
                try mergeMissing(s, d, FS.join(trash, name))
            } else if FS.isLink(s) && FS.isLink(d) && FS.readlink(s) == FS.readlink(d) {
                try ops.unlink(s)
            } else {
                try ops.makedirs(trash)
                try ops.move(s, FS.join(trash, name))
            }
        }
        try? ops.rmdir(src)
    }

    /// Merges src into dst. Missing entries are moved; on a file conflict the newer mtime stays in dst and the
    /// other copy goes to trash. Empty source directories are removed.
    func mergeNewer(_ src: String, _ dst: String, _ trash: String) throws {
        for name in try FS.listdir(src).sorted() {
            let s = FS.join(src, name), d = FS.join(dst, name), t = FS.join(trash, name)
            let bothFiles = FS.isFile(s) && FS.isFile(d) && !FS.isLink(s) && !FS.isLink(d)
            if !FS.lexists(d) {
                try ops.move(s, d)
            } else if FS.isDir(s) && !FS.isLink(s) && FS.isDir(d) && !FS.isLink(d) {
                try mergeNewer(s, d, t)
            } else if bothFiles && FS.size(s) == FS.size(d) && FS.readBytes(s) == FS.readBytes(d) {
                try ops.unlink(s)                         // identical duplicate
            } else {
                try ops.makedirs(trash)
                if bothFiles, let ms = FS.mtime(s, follow: false), let md = FS.mtime(d, follow: false), ms > md {
                    try ops.move(d, t)
                    try ops.move(s, d)
                } else {
                    try ops.move(s, t)
                }
            }
        }
        try? ops.rmdir(src)
    }

    /// Makes drive_c/users/steamuser a relative symlink to the profile Wine really uses, migrating old layouts
    /// (steamuser real + Wine name symlinked is swapped, two real profiles are merged). Idempotent.
    public func ensureSteamuser(_ prefix: String) {
        let users = FS.join(prefix, "drive_c", "users")
        if !FS.isDir(users) { return }
        let names = profileNames
        if names.isEmpty { return }
        let primary = names[0]
        let real = FS.join(users, primary)
        let steam = FS.join(users, "steamuser")
        let stamp = ops.stamp()
        let steamIsRealDir = { FS.isDir(steam) && !FS.isLink(steam) }
        do {
            if FS.isLink(real) {
                if steamIsRealDir() {
                    try ops.unlink(real)                  // old layout: swap, steamuser's data becomes the real profile
                    try ops.rename(steam, real)
                } else {
                    return                                // dangling or unknown: leave alone
                }
            } else if !FS.lexists(real) {
                if steamIsRealDir() { try ops.rename(steam, real) } else { return }   // fresh prefix: Wine creates it
            } else if steamIsRealDir() {
                let trash = FS.join(prefix, "gluon-profile-backup", stamp, "steamuser")
                try mergeMissing(steam, real, trash)
                if FS.isDir(steam) {                      // could not be emptied: keep the rest as backup
                    try ops.makedirs(FS.dirname(trash))
                    try ops.move(steam, trash + ".rest")
                }
            }
            if FS.isLink(steam) && FS.readlink(steam) != primary { try ops.unlink(steam) }
            if !FS.lexists(steam) { try ops.symlink(primary, steam) }
        } catch {
            ops.stderr("gluon: could not link steamuser to \(primary): \(error)\n")
            return
        }
        for name in names.dropFirst() {                   // other Wine profile names that exist: alias them too
            let path = FS.join(users, name)
            do {
                if FS.isLink(path) {
                    if FS.readlink(path) != primary {
                        try ops.unlink(path)
                        try ops.symlink(primary, path)
                    }
                } else if FS.isDir(path) {
                    let trash = FS.join(prefix, "gluon-profile-backup", stamp, name)
                    try mergeMissing(path, real, trash)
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
    }

    /// Replaces Wine's shell-folder symlinks that leave the prefix (Documents, Downloads, ... -> Mac home) by real,
    /// empty directories (Steam Cloud only syncs real directories). Only the link is removed, never its target.
    public func ensureRealShellDirs(_ prefix: String) {
        let steam = profileDir(prefix)
        if !FS.isDir(steam) || FS.isLink(steam) { return }
        let root = FS.realpath(prefix)
        for parent in [steam, FS.join(steam, "AppData")] {
            guard let names = try? FS.listdir(parent) else { continue }
            for name in names {
                let path = FS.join(parent, name)
                do {
                    if !FS.isLink(path) { continue }
                    let target = FS.realpath(path)
                    if target == root || target.hasPrefix(root + "/") { continue }   // alias inside the prefix
                    try ops.unlink(path)
                    try ops.mkdir(path)
                } catch {
                    ops.stderr("gluon: could not make \(path) a real directory: \(error)\n")
                }
            }
        }
        for rel in ["Documents", "Saved Games", "AppData/Local", "AppData/Roaming"] {
            try? ops.makedirs(FS.join(steam, rel))
        }
    }

    /// Maps Windows XP style folder names onto the modern ones (NotProton's migrate_user_paths): "My Documents" ->
    /// Documents, "Application Data" -> AppData/Roaming, "Local Settings/Application Data" -> AppData/Local, as
    /// relative symlinks. A real legacy directory is merged into the modern one first (newer mtime wins).
    public func ensureLegacyUserPaths(_ prefix: String) {
        let steam = profileDir(prefix)
        if !FS.isDir(steam) || FS.isLink(steam) { return }
        let stamp = ops.stamp()
        for (legacy, target) in [("My Documents", "Documents"), ("Application Data", "AppData/Roaming"),
                                 ("Local Settings/Application Data", "AppData/Local")] {
            let path = FS.join(steam, legacy)
            let modern = FS.join(steam, target)
            let link = FS.relpath(modern, start: FS.dirname(path))
            do {
                if FS.isLink(path) {
                    if FS.readlink(path) == link { continue }
                    if FS.realpath(path) == FS.realpath(modern) { continue }
                    try ops.unlink(path)
                } else if FS.isDir(path) {
                    if FS.isLink(modern) { continue }
                    try ops.makedirs(modern)
                    try mergeNewer(path, modern, FS.join(prefix, "gluon-profile-backup", stamp, legacy))
                    if FS.isDir(path) { continue }        // could not be emptied: keep it, do not link over it
                } else if FS.lexists(path) {
                    continue
                }
                try ops.makedirs(modern)
                try ops.makedirs(FS.dirname(path))
                try ops.symlink(link, path)
            } catch {
                ops.stderr("gluon: could not map \(legacy) to \(target): \(error)\n")
            }
        }
    }
}
