import Foundation

/// Per-app fixes keyed by SteamAppId (Proton-style). Plain env entries are defaults (an exported variable wins);
/// exeReplace swaps the program Steam asks for with the first existing candidate next to it, keeping extra args;
/// variant is the runtime the game runs on unless the user chose one (`VariantResolver`); fexConfig sets FEX options
/// for single programs of the game on the arm64 variant (`applyFexConfig`); arguments are switches the game's own
/// command line gets (`extraArguments`).
struct AppQuirk {
    var env: [String: String] = [:]
    /// Lowercased file name Steam asks for -> candidate paths relative to that file's directory, best first.
    var exeReplace: [String: [String]] = [:]
    var variant: WineVariant?
    /// Program file name, as FEX names its app config -> FEX option -> value.
    var fexConfig: [String: [String: String]] = [:]
    /// Switches the launcher appends to the game's command line unless the user's own launch arguments name them.
    var arguments: [String] = []
    /// What the user has to do themselves (`GameTip`); Gluon shows it before the game's first start and on Home.
    var tips: [GameTip] = []
}

enum Quirks {
    // 990080 Hogwarts Legacy (UE4, D3D12 only): DXMT-dxgi vs GPTK-d3d12 clash as The Witcher 3.
    // 292030 The Witcher 3: DXMT's dxgi.dll breaks D3D12CreateDevice (needs D3DMetal's); REDlauncher (CEF) segfaults.
    // 1496790 Gotham Knights (UE4, D3D12 only) behind a 32-bit EOS bootstrapper: no D3D12 file name in its install and a
    // packed engine config, so automatic detection cannot see it.
    // 312660 Sniper Elite 4: its DRM uses the x86 debug registers, which Rosetta 2 does not provide (ADR 0056).
    // 271590 GTA V Legacy: its code protection keeps writing into pages of GTA5.exe that hold code, and FEX's page
    // tracking retranslated them every frame (1 fps). Only GTA5.exe: the Rockstar launcher's Chromium JIT needs it.
    // -nobattleye is Rockstar's own switch for starting Story Mode without BattlEye.
    static let table: [String: AppQuirk] = [
        "990080": AppQuirk(env: [EnvKey.d3d11: Backend.d3dmetal.rawValue]),
        "1496790": AppQuirk(env: [EnvKey.d3d11: Backend.d3dmetal.rawValue]),
        "292030": AppQuirk(env: [EnvKey.d3d11: Backend.d3dmetal.rawValue], exeReplace: [
            "redprelauncher.exe": ["bin/x64_dx12/witcher3.exe", "bin/x64/witcher3.exe"],
            "redlauncher.exe": ["bin/x64_dx12/witcher3.exe", "bin/x64/witcher3.exe"],
        ]),
        "312660": AppQuirk(variant: .arm64),
        "271590": AppQuirk(fexConfig: ["GTA5.exe": ["SMCChecks": "none"]], arguments: ["-nobattleye"], tips: [
            // The picture goes black in fullscreen (STATUS.md, known issue); only the user can change the window mode.
            GameTip(id: "windowed-mode", text: "Keep the game in windowed mode. In fullscreen the picture goes black."),
            // The launcher asks about cloud saves only while Documents/Rockstar Games/GTA V/Profiles is empty.
            GameTip(id: "rockstar-cloud-saves", text: """
                To get your Rockstar cloud saves back, choose "Enable Cloud Saves" when the Rockstar launcher asks at \
                the start. If it no longer asks, use "Reset this game's Windows" on the Home screen.
                """),
        ]),
    ]

    // MARK: Pure decisions

    /// GLUON_NO_QUIRKS=1 skips every per-app quirk, the automatic D3D12 routing (`D3D12Routing`) and the lower
    /// DirectX state: it is the one switch for everything Gluon decides per game.
    static func isDisabled(env: [String: String]) -> Bool { env.isOn(EnvKey.noQuirks) }

    /// The quirk's environment entries that should be set: only those the user has not exported.
    static func envDefaults(for appId: String, env: [String: String]) -> [String: String] {
        (table[appId]?.env ?? [:]).filter { env.nonEmpty($0.key) == nil }
    }

    /// The runtime the app's quirk asks for, or nil when it names none or quirks are off.
    static func variant(for appId: String, env: [String: String]) -> WineVariant? {
        isDisabled(env: env) ? nil : table[appId]?.variant
    }

    /// The quirk's switches that `args` (the program and the user's launch arguments) do not carry yet, in the table's
    /// order. A switch counts as carried when an argument equals it, ignoring case: the user who passes it themselves
    /// gets it once. Nothing when quirks are off.
    static func extraArguments(for appId: String, args: [String], env: [String: String]) -> [String] {
        guard !isDisabled(env: env) else { return [] }
        let given = Set(args.dropFirst().map { $0.lowercased() })
        return (table[appId]?.arguments ?? []).filter { !given.contains($0.lowercased()) }
    }

    /// A FEX app config holding `options`: the JSON FEX reads from `AppConfig/<program>.json`.
    static func fexAppConfig(_ options: [String: String]) -> String {
        let lines = options.keys.sorted().map { "    \(jsonString($0)): \(jsonString(options[$0]!))" }
        return "{\n  \"Config\": {\n" + lines.joined(separator: ",\n") + "\n  }\n}\n"
    }

    private static func jsonString(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed]),
              let json = String(bytes: data, encoding: .utf8) else { return "\"\"" }
        return json
    }

    /// Candidate programs (full paths, best first) that replace `program`, per the app's exe_replace rules.
    static func replacementCandidates(rules: [String: [String]], program: String) -> [String] {
        let name = FileSystem.basename(program.replacingOccurrences(of: "\\", with: "/")).lowercased()
        return (rules[name] ?? []).map { relative in
            FileSystem.joinList(FileSystem.dirname(program),
                        relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init))
        }
    }

    // MARK: Effects

    /// Applies the per-app "exe_replace" quirk: the replacement command line, run from the replacement's folder, or nil
    /// when the quirk does not apply. Extra arguments are preserved.
    static func replaceExe(env: [String: String], args: [String], ops: Ops)
        -> (args: [String], cwd: String)? {
        let rules = table[Context.appId(env)]?.exeReplace ?? [:]
        if args.isEmpty || isDisabled(env: env) { return nil }
        for candidate in replacementCandidates(rules: rules, program: args[0]) where FileSystem.isFile(candidate) {
            ops.notice("gluon: exe_replace \(args[0]) -> \(candidate)\n")
            return ([candidate] + args.dropFirst(), FileSystem.dirname(candidate))
        }
        return nil
    }

    /// Writes the app's FEX options as FEX app configs in a folder of the app's own and points FEX at it, on the arm64
    /// variant. FEX reads `<FEX_APP_CONFIG_LOCATION>/AppConfig/<program>.json` for each program it starts, so the
    /// options reach only the programs the quirk names. An exported FEX_APP_CONFIG_LOCATION wins; GLUON_NO_QUIRKS=1
    /// writes nothing. A folder that cannot be written leaves FEX on its defaults. FEX would put its portable folder in
    /// front of a path that does not start with "/", which the Z:\ form does not; Gluon never runs FEX portable.
    static func applyFexConfig(ctx: Context, env: inout [String: String], ops: Ops) {
        let appId = Context.appId(env)
        guard ctx.variant.translation == .fex, !isDisabled(env: env), env[EnvKey.fexAppConfigLocation] == nil,
              let programs = table[appId]?.fexConfig, !programs.isEmpty else { return }
        let dir = FileSystem.join(ctx.cacheDir, "fex", appId)
        do {
            try ops.createDirectories(FileSystem.join(dir, "AppConfig"))
            for (program, options) in programs {
                try ops.writeFile(FileSystem.join(dir, "AppConfig", program + ".json"), fexAppConfig(options))
            }
            env[EnvKey.fexAppConfigLocation] = FileSystem.windowsPath(of: dir) + "\\"
        } catch {
            ops.notice("gluon: could not write the FEX options of app \(appId): \(error)\n")
        }
    }

    /// Sets the app's table defaults for the variables the user has not exported (an exported variable always wins).
    /// GLUON_NO_QUIRKS=1 sets nothing.
    static func applyDefaults(env: inout [String: String]) {
        if isDisabled(env: env) { return }
        for (key, value) in envDefaults(for: Context.appId(env), env: env) { env[key] = value }
    }
}
