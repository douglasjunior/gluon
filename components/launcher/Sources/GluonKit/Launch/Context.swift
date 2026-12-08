import Foundation

/// Everything the launcher reads from the process: the runtime root, the environment, the login name, the
/// Wine variant and the GPTK location.
public struct Context {
    let root: String
    let env: [String: String]
    let variant: WineVariant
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

    /// Gluon's own files (settings, status file, an imported GPTK): $GLUON_APP_SUPPORT, else
    /// ~/Library/Application Support/gluon.
    var appSupportDir: String { Context.appSupportDir(env: env, home: home) }
    var cacheDir: String { expand("Library/Caches/gluon") }
    var macSteamDir: String { expand("Library/Application Support/Steam") }

    // MARK: Creation

    /// The context of a real launch: the variant, login and GPTK location are detected from `root` and `env`.
    public init(root: String, env: [String: String]) {
        self.init(root: root, env: env, variant: nil, gptk: nil, login: nil, homeOverride: nil)
    }

    init(root: String, env: [String: String], variant: WineVariant?, gptk: String? = nil, login: String? = nil,
         homeOverride: String? = nil) {
        self.root = root
        self.env = env
        self.homeOverride = homeOverride
        self.variant = variant ?? Context.wineVariant(root)
        self.login = login ?? Context.loginName(env)
        let appSupport = Context.appSupportDir(env: env, home: Context.home(env: env, override: homeOverride))
        self.gptk = gptk ?? GptkLocation.path(runtime: root, env: env, appSupport: appSupport)
    }

    // MARK: Detection

    /// share/gluon/variant, written by the build: "cx" or "upstream". A missing or unreadable file means the
    /// CodeWeavers base, the only variant Gluon.app ships.
    public static func wineVariant(_ root: String) -> WineVariant {
        guard let bytes = FileSystem.readBytes(FileSystem.join(root, "share", "gluon", "variant")),
              let text = String(bytes: bytes, encoding: .utf8) else { return .codeWeavers }
        return WineVariant(rawValue: text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .codeWeavers
    }

    /// The login name: LOGNAME, USER, LNAME, USERNAME, then the passwd entry.
    static func loginName(_ env: [String: String]) -> String {
        for key in ["LOGNAME", "USER", "LNAME", "USERNAME"] {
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

    /// Gluon's own files: $GLUON_APP_SUPPORT, else ~/Library/Application Support/gluon.
    public static func appSupportDir(env: [String: String], home: String) -> String {
        env.nonEmpty(EnvKey.appSupport) ?? home + "/Library/Application Support/gluon"
    }

    /// The SteamAppId / SteamGameId of the environment ("" when neither is set to something non-empty).
    static func appId(_ env: [String: String]) -> String {
        env.nonEmpty(EnvKey.steamAppId) ?? env.nonEmpty(EnvKey.steamGameId) ?? ""
    }
}
