import Foundation

/// How Gluon.app opens a program of a game's Windows: it runs `gluon runprogram <host path> [args...]` with the
/// variables Steam gives a game, and the launcher does the rest (`Verb.runProgram`). This type is the single owner of
/// those variable names, so the app never spells them, and of the program's log.
public enum ProgramRun {
    /// The verb, as the app passes it to the launcher.
    public static let verb = Verb.runProgram.rawValue

    /// The log of the last program opened in the Windows of the game `appId`, beside the game's `last-run.log`. One
    /// per game: Gluon.app opens one program per game at a time, so no two runs write the same file. The launcher
    /// takes only a Steam app id here (`GameState.isValid`).
    public static func logPath(appSupport: String, appId: String) -> String {
        FileSystem.join(appSupport, "last-program-\(appId).log")
    }

    /// The launcher's exit status for `runprogram` when the program did not open: the runtime is missing or being
    /// replaced, the prefix cannot be set up, or Wine's shell could not start the file. 0 otherwise. No status of a
    /// Windows program reaches the launcher (`start.exe` returns once the program has started), and the value
    /// (`EX_UNAVAILABLE`) is no signal number, which is what Gluon.app sees of a launcher that was killed.
    public static let failureStatus: Int32 = 69

    /// What the launcher reads of a game's environment, for the game `appId` installed in `installPath` whose Steam
    /// data folder is `compatData`. The launcher finds the Steam client itself (`EnvBuilder`). Nothing here lets a
    /// program reach Steam's overlay or services: that is the game's, through Steam.
    public static func environment(appId: String, compatData: String, installPath: String) -> [String: String] {
        [EnvKey.steamAppId: appId, EnvKey.steamGameId: appId, EnvKey.steamCompatDataPath: compatData,
         EnvKey.steamCompatInstallPath: installPath]
    }

    /// The variables that tell Windows code and lsteamclient "this process is game X". Steam gives them to the game,
    /// and a launcher of the game's Windows that reads them takes itself for the game (the Rockstar launcher started
    /// GTA V on `SteamAppId`; lsteamclient registers the process as the game from `SteamAppId`/`SteamGameId`). The
    /// launcher reads the app id for its own decisions (runtime, quirks, prefix), so a program loses them only
    /// after the environment is built. `STEAM_COMPAT_DATA_PATH` and `STEAM_COMPAT_INSTALL_PATH` stay: Wine ignores
    /// them and lsteamclient reads only `STEAM_COMPAT_CLIENT_INSTALL_PATH` and the ids above.
    static let gameIdentityKeys = [EnvKey.steamAppId, EnvKey.steamGameId, EnvKey.steamOverlayGameId,
                                   EnvKey.steamCompatAppId]

    /// `env` as the Wine process of a program gets it.
    static func programEnvironment(_ env: [String: String]) -> [String: String] {
        env.filter { !gameIdentityKeys.contains($0.key) }
    }

    /// What the app passes on from its own environment: the user's session (home, login, language, temporary folder,
    /// search path) and the variables that say where Gluon's own files are, which the launcher and the app must
    /// agree on. Nothing else, so a variable of the shell the app was started from (`GLUON_VARIANT`,
    /// `GLUON_RUNTIME_ROOT`, a backend, `WINEDEBUG`, `DYLD_*`) cannot move a program off the game's runtime or
    /// settings.
    public static func passesOn(_ key: String) -> Bool {
        sessionKeys.contains(key) || key.hasPrefix("LC_") || gluonLocationKeys.contains(key)
    }

    private static let sessionKeys: Set<String> = [EnvKey.home, EnvKey.path, EnvKey.user, EnvKey.logname,
                                                   EnvKey.lang, EnvKey.tmpdir, EnvKey.cfUserTextEncoding]
    private static let gluonLocationKeys: Set<String> = [EnvKey.appSupport, EnvKey.gptkDir, EnvKey.steamPath,
                                                         EnvKey.steamStatusFile]
}
