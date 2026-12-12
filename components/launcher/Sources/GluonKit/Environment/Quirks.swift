import Foundation

/// Per-app fixes keyed by SteamAppId (Proton-style). Plain env entries are defaults (an exported variable wins);
/// exeReplace swaps the program Steam asks for with the first existing candidate next to it, keeping extra args.
struct AppQuirk {
    var env: [String: String] = [:]
    /// Lowercased file name Steam asks for -> candidate paths relative to that file's directory, best first.
    var exeReplace: [String: [String]] = [:]
}

enum Quirks {
    // 990080 Hogwarts Legacy (UE4, D3D12 only): DXMT-dxgi vs GPTK-d3d12 clash as The Witcher 3.
    // 292030 The Witcher 3: DXMT's dxgi.dll breaks D3D12CreateDevice (needs D3DMetal's); REDlauncher (CEF) segfaults.
    static let table: [String: AppQuirk] = [
        "990080": AppQuirk(env: [EnvKey.d3d11: Backend.d3dmetal.rawValue]),
        // Gotham Knights: D3D12-only UE4 game behind a 32-bit EOS bootstrapper; its install has no D3D12 file name and
        // its engine config is packed, so automatic detection cannot see it.
        "1496790": AppQuirk(env: [EnvKey.d3d11: Backend.d3dmetal.rawValue]),
        "292030": AppQuirk(env: [EnvKey.d3d11: Backend.d3dmetal.rawValue], exeReplace: [
            "redprelauncher.exe": ["bin/x64_dx12/witcher3.exe", "bin/x64/witcher3.exe"],
            "redlauncher.exe": ["bin/x64_dx12/witcher3.exe", "bin/x64/witcher3.exe"],
        ]),
    ]

    // MARK: Pure decisions

    /// GLUON_NO_QUIRKS=1 skips every per-app quirk and the automatic D3D12 detection.
    static func isDisabled(env: [String: String]) -> Bool { env.isOn(EnvKey.noQuirks) }

    /// The quirk's environment entries that should be set: only those the user has not exported.
    static func envDefaults(for appId: String, env: [String: String]) -> [String: String] {
        (table[appId]?.env ?? [:]).filter { env.nonEmpty($0.key) == nil }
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
    static func replaceExe(env: [String: String], args: [String], stderr: (String) -> Void)
        -> (args: [String], cwd: String)? {
        let rules = table[Context.appId(env)]?.exeReplace ?? [:]
        if args.isEmpty || isDisabled(env: env) { return nil }
        for candidate in replacementCandidates(rules: rules, program: args[0]) where FileSystem.isFile(candidate) {
            stderr("gluon: exe_replace \(args[0]) -> \(candidate)\n")
            return ([candidate] + args.dropFirst(), FileSystem.dirname(candidate))
        }
        return nil
    }

    /// APP_QUIRKS env defaults, then automatic D3D12 detection (D3DMetal's dxgi/d3d11 for D3D12 titles).
    /// An exported GLUON_D3D11 always wins; GLUON_NO_QUIRKS=1 skips everything.
    static func apply(ctx: Context, env: inout [String: String], args: [String], ops: Ops) {
        if isDisabled(env: env) { return }
        for (key, value) in envDefaults(for: Context.appId(env), env: env) { env[key] = value }
        if let program = args.first, env.nonEmpty(EnvKey.d3d11) == nil, FileSystem.isFile(program) {
            let reason = D3D12Detector.detect(ctx: ctx, env: env, exe: program, ops: ops)
            if !reason.isEmpty {
                env[EnvKey.d3d11] = Backend.d3dmetal.rawValue
                ops.stderr("gluon: D3D12 title detected (\(reason)), using D3DMetal dxgi\n")
            }
        }
    }
}
