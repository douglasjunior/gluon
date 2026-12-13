/// The Steam client DLLs `HKCU\Software\Valve\Steam\ActiveProcess` names: `SteamClientDll` for 32-bit games and
/// `SteamClientDll64` for 64-bit ones. The launcher decides them, `gluon_bridge.exe` is the only writer of the key and
/// receives them in the environment (ADR 0040).
struct ActiveProcessDlls: Equatable {
    /// Windows paths.
    var dll32: String
    var dll64: String

    /// lsteamclient itself, where `PrefixSetup` installs it: what a game gets when Valve's DLL is not in the prefix
    /// (setup could not fetch it), which keeps the games that do not check the file working (ADR 0039).
    static let lsteamclient = ActiveProcessDlls(
        dll32: windowsPath(in: #"C:\windows\"# + PrefixSetup.system32Folder, name: "lsteamclient.dll"),
        dll64: windowsPath(in: #"C:\windows\"# + PrefixSetup.system64Folder, name: "lsteamclient.dll"))

    /// Valve's DLL of each bitness when the prefix holds it, else lsteamclient's. `valveFilesInPrefix` is
    /// `PrefixSetup.placeSteamClients`'s result.
    static func choose(valveFilesInPrefix names: Set<String>) -> ActiveProcessDlls {
        func valve(_ name: String, else fallback: String) -> String {
            names.contains(name) ? windowsPath(in: PrefixSetup.steamFolder, name: name) : fallback
        }
        return ActiveProcessDlls(dll32: valve(LegacyCompat.steamClient32, else: lsteamclient.dll32),
                                 dll64: valve(LegacyCompat.steamClient64, else: lsteamclient.dll64))
    }

    /// The variables that hand the paths to `gluon_bridge.exe`.
    var environment: [String: String] {
        [EnvKey.steamClientDll: dll32, EnvKey.steamClientDll64: dll64]
    }

    private static func windowsPath(in folder: String, name: String) -> String { folder + "\\" + name }
}
