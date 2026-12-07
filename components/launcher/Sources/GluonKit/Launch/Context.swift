import Foundation

/// Everything the launcher reads from the process: the runtime root, the environment, the login name, the
/// Wine variant and the GPTK location.
public struct Context {
    /// Wine variants shipped in `share/gluon/variant`.
    enum Variant {
        /// CodeWeavers base (also the default when the file is missing).
        static let codeWeavers = "cx"
        /// WineHQ Wine 11: no msync, no D3DMetal.
        static let upstream = "upstream"
    }

    let root: String
    let env: [String: String]
    let variant: String
    let gptk: String
    let login: String
    private let homeOverride: String?

    var lib: String { FileSystem.join(root, "lib") }

    /// The home directory: $HOME (trailing slashes stripped), else the passwd entry.
    var home: String { Context.home(env: env, override: homeOverride) }

    /// A path below the user's home directory.
    func expand(_ relative: String) -> String { home + "/" + relative }

    // MARK: Well-known locations

    var appSupportDir: String { expand("Library/Application Support/gluon") }
    var cacheDir: String { expand("Library/Caches/gluon") }
    var macSteamDir: String { expand("Library/Application Support/Steam") }

    // MARK: Creation

    /// The context of a real launch: the variant, login and GPTK location are detected from `root` and `env`.
    public init(root: String, env: [String: String]) {
        self.init(root: root, env: env, variant: nil, gptk: nil, login: nil, homeOverride: nil)
    }

    init(root: String, env: [String: String], variant: String?, gptk: String? = nil, login: String? = nil,
         homeOverride: String? = nil) {
        self.root = root
        self.env = env
        self.homeOverride = homeOverride
        self.variant = variant ?? Context.wineVariant(root)
        self.login = login ?? Context.loginName(env)
        self.gptk = gptk ?? Context.gptkDir(
            root: root, env: env, home: Context.home(env: env, override: homeOverride))
    }

    // MARK: Detection

    /// share/gluon/variant: "cx" (CodeWeavers base, also the default) or "upstream".
    static func wineVariant(_ root: String) -> String {
        guard let bytes = FileSystem.readBytes(FileSystem.join(root, "share", "gluon", "variant")) else {
            return Variant.codeWeavers
        }
        let text = (String(bytes: bytes, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? Variant.codeWeavers : text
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
        if let home = override { return home.rstrip("/") }
        if let home = env[EnvKey.home] { return home.rstrip("/") }
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir { return String(cString: dir).rstrip("/") }
        return ""
    }

    /// Where the user's own Game Porting Toolkit lives: $GLUON_GPTK_DIR, else lib/gptk inside the tree, else
    /// ~/Library/Application Support/gluon/gptk. Falls back to lib/gptk (possibly absent).
    private static func gptkDir(root: String, env: [String: String], home: String) -> String {
        let bundled = FileSystem.join(root, "lib", "gptk")
        let candidates = [env[EnvKey.gptkDir] ?? "", bundled, home + "/Library/Application Support/gluon/gptk"]
        return candidates.first { !$0.isEmpty && FileSystem.isDir($0) } ?? bundled
    }

    /// The SteamAppId / SteamGameId of the environment ("" when neither is set to something non-empty).
    static func appId(_ env: [String: String]) -> String {
        env.nonEmpty(EnvKey.steamAppId) ?? env.nonEmpty(EnvKey.steamGameId) ?? ""
    }
}
