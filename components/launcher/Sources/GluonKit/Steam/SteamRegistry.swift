import Foundation

/// Registry values Steam-aware Windows games read, written through `wine reg add`. `ActiveProcess` is not here:
/// `gluon_bridge.exe` writes it at every start, with the paths of Valve's steamclient DLLs.
enum SteamRegistry {
    struct Value: Equatable {
        var key: String
        var name: String
        var type: String
        var data: String
    }

    // MARK: Pure: what to write

    /// The Z:\ form of a host path, as Wine sees it.
    static func windowsPath(of hostPath: String) -> String {
        "Z:" + hostPath.replacingOccurrences(of: "/", with: "\\")
    }

    static func steamPathValues(windowsSteamPath win: String) -> [Value] {
        [
            Value(key: #"HKCU\Software\Valve\Steam"#, name: "SteamPath", type: "REG_SZ", data: win),
            Value(key: #"HKCU\Software\Valve\Steam"#, name: "SteamExe", type: "REG_SZ", data: win + #"\steam.exe"#),
            Value(key: #"HKLM\Software\Wow6432Node\Valve\Steam"#, name: "InstallPath", type: "REG_SZ", data: win),
            Value(key: #"HKLM\Software\Valve\Steam"#, name: "InstallPath", type: "REG_SZ", data: win),
        ]
    }

    /// The `wine reg add` command line for one value.
    static func regAddCommand(_ value: Value, wine: [String]) -> [String] {
        wine + ["reg", "add", value.key, "/v", value.name, "/t", value.type, "/d", value.data, "/f"]
    }

    // MARK: Effects

    /// Writes the Steam install location (HKCU SteamPath/SteamExe, HKLM InstallPath) as Z:\ paths of the macOS Steam
    /// folder, only when user.reg lacks the value or holds another path (Hogwarts Legacy's Denuvo layer needs it).
    static func ensureSteamPath(ctx: Context, wine: [String], env: [String: String], prefix: String, ops: Ops) {
        let win = windowsPath(of: FileSystem.realpath(steamInstallDir(ctx: ctx, env: env)))
        let userReg = FileSystem.readBytes(FileSystem.join(prefix, "user.reg")) ?? []
        let registryForm = win.replacingOccurrences(of: "\\", with: "\\\\")
        if userReg.containsUTF8("\"SteamPath\"=\"\(registryForm)\"") { return }
        write(steamPathValues(windowsSteamPath: win), wine: wine, env: env, ops: ops)
    }

    /// The macOS Steam folder: the compat client install path or $GLUON_STEAM_PATH, skipping the app bundle.
    private static func steamInstallDir(ctx: Context, env: [String: String]) -> String {
        var steam = env.nonEmpty(EnvKey.steamPath) ?? ctx.macSteamDir
        for candidate in [env[EnvKey.steamCompatClientInstallPath], steam] {
            if let dir = candidate, !dir.isEmpty, FileSystem.isDir(dir), !dir.contains("Steam.AppBundle") {
                steam = dir
                break
            }
        }
        return steam
    }

    private static func write(_ values: [Value], wine: [String], env: [String: String], ops: Ops) {
        for value in values { ops.wine(regAddCommand(value, wine: wine), env: env, quiet: true) }
    }
}
