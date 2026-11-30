import Foundation

/// Per-app fixes keyed by SteamAppId (Proton-style). Plain env entries are defaults (an exported variable wins);
/// exeReplace swaps the program Steam asks for with the first existing candidate next to it, keeping extra args.
public struct AppQuirk {
    public var env: [String: String] = [:]
    public var exeReplace: [String: [String]] = [:]
}

public enum Quirks {
    // 990080 Hogwarts Legacy (UE4, D3D12 only): DXMT-dxgi vs GPTK-d3d12 clash as The Witcher 3 (see launcher/gluon).
    // 292030 The Witcher 3: DXMT's dxgi.dll breaks D3D12CreateDevice (needs D3DMetal's); REDlauncher (CEF) segfaults.
    public static let table: [String: AppQuirk] = [
        "990080": AppQuirk(env: ["GLUON_D3D11": "d3dmetal"]),
        "292030": AppQuirk(env: ["GLUON_D3D11": "d3dmetal"], exeReplace: [
            "redprelauncher.exe": ["bin/x64_dx12/witcher3.exe", "bin/x64/witcher3.exe"],
            "redlauncher.exe": ["bin/x64_dx12/witcher3.exe", "bin/x64/witcher3.exe"],
        ]),
    ]

    /// Applies the per-app "exe_replace" quirk. Returns (args, cwd); extra arguments are preserved.
    public static func replaceExe(env: [String: String], args: [String], stderr: (String) -> Void) -> (args: [String], cwd: String?) {
        let rules = table[Context.appId(env)]?.exeReplace ?? [:]
        if args.isEmpty || !(env["GLUON_NO_QUIRKS"] ?? "").isEmpty { return (args, nil) }
        let base = FS.basename(args[0].replacingOccurrences(of: "\\", with: "/")).lowercased()
        for cand in rules[base] ?? [] {
            let new = FS.joinList(FS.dirname(args[0]), cand.split(separator: "/", omittingEmptySubsequences: false).map(String.init))
            if FS.isFile(new) {
                stderr("gluon: exe_replace \(args[0]) -> \(new)\n")
                return ([new] + args.dropFirst(), FS.dirname(new))
            }
        }
        return (args, nil)
    }

    /// APP_QUIRKS env defaults, then automatic D3D12 detection (D3DMetal's dxgi/d3d11 for D3D12 titles).
    /// An exported GLUON_D3D11 always wins; GLUON_NO_QUIRKS=1 skips everything.
    public static func apply(ctx: Context, env: inout [String: String], args: [String], ops: Ops) {
        if !(env["GLUON_NO_QUIRKS"] ?? "").isEmpty { return }
        for (k, v) in table[Context.appId(env)]?.env ?? [:] where env[k] == nil { env[k] = v }
        if let first = args.first, env["GLUON_D3D11"] == nil, FS.isFile(first) {
            let reason = D3D12Detector.detect(ctx: ctx, env: env, exe: first, ops: ops)
            if !reason.isEmpty {
                env["GLUON_D3D11"] = "d3dmetal"
                ops.stderr("gluon: D3D12 title detected (\(reason)), using D3DMetal dxgi\n")
            }
        }
    }
}
