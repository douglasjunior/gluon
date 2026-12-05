import Foundation

enum PrefixSetup {
    /// Native DLLs to copy into the prefix from `<lib>/<libSubdir>`.
    struct DllSet: Equatable {
        var libSubdir: String
        var names: [String]
    }

    /// Source layouts inside a DLL directory: (64-bit subdir, 32-bit subdir), copied to system32 / syswow64.
    private static let architectureLayouts = [("x64", "x32"), ("x64", "x86"), ("x86_64-windows", "i386-windows")]

    // MARK: Pure: which DLLs

    /// Steam client bridge DLLs, always installed.
    static let steamClientDlls = DllSet(libSubdir: "wine", names: ["lsteamclient", "steamclient64", "steamclient"])

    /// Native replacement DLLs the chosen backends need (D3D11, then D3D9, then D3D12).
    static func backendDlls(for backends: Backends) -> [DllSet] {
        var sets: [DllSet] = []
        switch backends.d3d11 {
        case Backend.dxmt:
            sets.append(DllSet(libSubdir: "dxmt", names: ["d3d11", "d3d10core", "dxgi", "winemetal"]))
        case Backend.dxvk:
            sets.append(DllSet(libSubdir: "dxvk", names: ["d3d11", "d3d10core", "dxgi"]))
        default:
            break
        }
        if backends.d3d9 == Backend.dxvk { sets.append(DllSet(libSubdir: "dxvk", names: ["d3d9"])) }
        if backends.d3d12 == Backend.vkd3d {
            sets.append(DllSet(libSubdir: "vkd3d-proton", names: ["d3d12", "d3d12core"]))
        }
        return sets
    }

    // MARK: Effects

    /// Everything done to the prefix before Wine starts the game: first boot, profile layout, DLLs, registry.
    static func prepare(ctx: Context, env: [String: String], wine: [String], prefix: String, backends: Backends,
                        ops: Ops) throws {
        try ops.makedirs(prefix)
        if !FS.isDir(FS.join(prefix, "drive_c")) { ops.wine(wine + ["wineboot", "-u"], env: env) }

        let layout = ProfileLayout(variant: ctx.variant, login: ctx.login, ops: ops)
        layout.ensureSteamuser(prefix)
        layout.ensureRealShellDirs(prefix)
        layout.ensureLegacyUserPaths(prefix)

        try install(steamClientDlls, lib: ctx.lib, prefix: prefix, ops: ops)
        SteamRegistry.ensureActiveProcess(wine: wine, env: env, prefix: prefix, ops: ops)
        SteamRegistry.ensureSteamPath(ctx: ctx, wine: wine, env: env, prefix: prefix, ops: ops)
        for set in backendDlls(for: backends) { try install(set, lib: ctx.lib, prefix: prefix, ops: ops) }
    }

    private static func install(_ set: DllSet, lib: String, prefix: String, ops: Ops) throws {
        try installDlls(prefix: prefix, srcdir: FS.join(lib, set.libSubdir), names: set.names, ops: ops)
    }

    /// Copies native DLLs (DXVK, vkd3d-proton, DXMT, lsteamclient) into the prefix, 64-bit and 32-bit.
    static func installDlls(prefix: String, srcdir: String, names: [String], ops: Ops) throws {
        for (subdir64, subdir32) in architectureLayouts {
            for (subdir, target) in [(subdir64, "system32"), (subdir32, "syswow64")] {
                let source = FS.join(srcdir, subdir)
                let destination = FS.join(prefix, "drive_c", "windows", target)
                if !FS.isDir(source) || !FS.isDir(destination) { continue }
                for name in names {
                    let file = FS.join(source, name + ".dll")
                    if FS.exists(file) { try ops.copy2(file, FS.join(destination, name + ".dll")) }
                }
            }
        }
    }
}
