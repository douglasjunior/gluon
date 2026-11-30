import Foundation

/// Registry values Steam-aware Windows games read, written through `wine reg add`.
public enum SteamRegistry {
    /// HKCU\Software\Valve\Steam\ActiveProcess (what lsteamclient / the bridge expect), only when user.reg lacks it.
    public static func ensureActiveProcess(wine: [String], env: [String: String], prefix: String, ops: Ops) {
        let userReg = FS.join(prefix, "user.reg")
        if FS.exists(userReg), let b = FS.readBytes(userReg), contains(b, "SteamClientDll64") { return }
        let key = #"HKCU\Software\Valve\Steam\ActiveProcess"#
        for (val, typ, data) in [
            ("SteamClientDll64", "REG_SZ", #"C:\windows\system32\lsteamclient.dll"#),
            ("SteamClientDll", "REG_SZ", #"C:\windows\syswow64\lsteamclient.dll"#),
            ("pid", "REG_DWORD", "1"),
            ("ActiveUser", "REG_DWORD", "1"),
            ("Universe", "REG_SZ", "Public"),
        ] {
            ops.wine(wine + ["reg", "add", key, "/v", val, "/t", typ, "/d", data, "/f"], env: env, quiet: true)
        }
    }

    /// Writes the Steam install location (HKCU SteamPath/SteamExe, HKLM InstallPath) as Z:\ paths of the macOS Steam
    /// folder, only when user.reg lacks the value or holds another path (Hogwarts Legacy's Denuvo layer needs it).
    public static func ensureSteamPath(ctx: Context, wine: [String], env: [String: String], prefix: String, ops: Ops) {
        var steam = env["GLUON_STEAM_PATH"].flatMap { $0.isEmpty ? nil : $0 } ?? ctx.expand("Library/Application Support/Steam")
        for cand in [env["STEAM_COMPAT_CLIENT_INSTALL_PATH"], steam] {
            if let c = cand, !c.isEmpty, FS.isDir(c), !c.contains("Steam.AppBundle") { steam = c; break }
        }
        let win = "Z:" + FS.realpath(steam).replacingOccurrences(of: "/", with: "\\")
        let have = FS.readBytes(FS.join(prefix, "user.reg")) ?? []
        if contains(have, "\"SteamPath\"=\"\(win.replacingOccurrences(of: "\\", with: "\\\\"))\"") { return }
        for (key, name, data) in [
            (#"HKCU\Software\Valve\Steam"#, "SteamPath", win),
            (#"HKCU\Software\Valve\Steam"#, "SteamExe", win + #"\steam.exe"#),
            (#"HKLM\Software\Wow6432Node\Valve\Steam"#, "InstallPath", win),
            (#"HKLM\Software\Valve\Steam"#, "InstallPath", win),
        ] {
            ops.wine(wine + ["reg", "add", key, "/v", name, "/t", "REG_SZ", "/d", data, "/f"], env: env, quiet: true)
        }
    }

    static func contains(_ hay: [UInt8], _ needle: String) -> Bool {
        let n = Array(needle.utf8)
        if n.isEmpty { return true }
        if hay.count < n.count { return false }
        var i = 0
        while i <= hay.count - n.count {
            if hay[i] == n[0] && Array(hay[i..<(i + n.count)]) == n { return true }
            i += 1
        }
        return false
    }
}
