import Foundation

/// Everything the launcher reads from the process: the runtime it runs on and its variant, the environment, the login
/// name and the GPTK location.
public struct Context {
    /// The runtime directory (`VariantResolver`).
    let root: String
    let env: [String: String]
    let variant: WineVariant
    /// Which rule chose `variant`.
    let variantSource: VariantResolver.Source
    /// What `D3D12Routing` decided for this launch, before the runtime was chosen.
    let routing: D3D12Routing.Outcome
    let gptk: String
    let login: String
    private let homeOverride: String?

    var lib: String { FileSystem.join(root, "lib") }

    /// The home directory: $HOME (trailing slashes stripped), else the passwd entry.
    var home: String { Context.home(env: env, override: homeOverride) }

    /// A path below the user's home directory.
    func expand(_ relative: String) -> String { home + "/" + relative }

    // MARK: Well-known locations

    /// The status file the enabler and lsteamclient write, in Gluon's app-support folder.
    public static let steamStatusFileName = "steam-status.jsonl"

    /// The log of the last game that ran, in Gluon's app-support folder unless `GLUON_LOG_FILE` moves it.
    public static let lastRunLogName = "last-run.log"

    /// Gluon's own files (settings, status file, an imported GPTK): $GLUON_APP_SUPPORT, else
    /// ~/Library/Application Support/gluon.
    var appSupportDir: String { Context.appSupportDir(env: env, home: home) }
    var cacheDir: String { Context.cacheDir(home: home) }
    var macSteamDir: String { expand("Library/Application Support/Steam") }

    // MARK: Creation

    /// The context of a real launch on the runtime `resolution` chose; the login and GPTK location come from `env`.
    init(resolution: VariantResolver.Resolution, env: [String: String], routing: D3D12Routing.Outcome) {
        self.init(root: resolution.runtime, env: env, variant: resolution.variant, variantSource: resolution.source,
                  routing: routing)
    }

    init(root: String, env: [String: String], variant: WineVariant, variantSource: VariantResolver.Source,
         routing: D3D12Routing.Outcome = .notRouted, gptk: String? = nil, login: String? = nil,
         homeOverride: String? = nil) {
        self.root = root
        self.env = env
        self.homeOverride = homeOverride
        self.variant = variant
        self.variantSource = variantSource
        self.routing = routing
        self.login = login ?? Context.loginName(env)
        let appSupport = Context.appSupportDir(env: env, home: Context.home(env: env, override: homeOverride))
        self.gptk = gptk ?? GptkLocation.path(env: env, appSupport: appSupport)
    }

    // MARK: Detection

    /// The login name: LOGNAME, USER, LNAME, USERNAME, then the passwd entry.
    static func loginName(_ env: [String: String]) -> String {
        for key in [EnvKey.logname, EnvKey.user, EnvKey.lname, EnvKey.username] {
            if let value = env[key], !value.isEmpty { return value }
        }
        if let pw = getpwuid(getuid()), let name = pw.pointee.pw_name { return String(cString: name) }
        return ""
    }

    private static func home(env: [String: String], override: String?) -> String {
        if let home = override { return home.removingTrailing("/") }
        if let home = env[EnvKey.home] { return home.removingTrailing("/") }
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return String(cString: dir).removingTrailing("/")
        }
        return ""
    }

    /// Gluon's caches: ~/Library/Caches/gluon.
    static func cacheDir(home: String) -> String { home + "/Library/Caches/gluon" }

    /// Gluon's caches for the process's home directory, before a context exists.
    static func cacheDir(env: [String: String]) -> String { cacheDir(home: home(env: env, override: nil)) }

    /// Gluon's own files for the process's home directory, before a context exists.
    static func appSupportDir(env: [String: String]) -> String {
        appSupportDir(env: env, home: home(env: env, override: nil))
    }

    /// Gluon's own files: $GLUON_APP_SUPPORT, else ~/Library/Application Support/gluon.
    public static func appSupportDir(env: [String: String], home: String) -> String {
        env.nonEmpty(EnvKey.appSupport) ?? home + "/Library/Application Support/gluon"
    }

    /// The SteamAppId / SteamGameId of the environment ("" when neither is set to something non-empty).
    static func appId(_ env: [String: String]) -> String {
        env.nonEmpty(EnvKey.steamAppId) ?? env.nonEmpty(EnvKey.steamGameId) ?? ""
    }
}
