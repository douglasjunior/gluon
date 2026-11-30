import Foundation

public enum PrefixSetup {
    /// Copies native DLLs (DXVK, vkd3d-proton, DXMT, lsteamclient) into the prefix, 64-bit and 32-bit.
    public static func installDlls(prefix: String, srcdir: String, names: [String], ops: Ops) throws {
        for (sub64, sub32) in [("x64", "x32"), ("x64", "x86"), ("x86_64-windows", "i386-windows")] {
            for (sub, target) in [(sub64, "system32"), (sub32, "syswow64")] {
                let src = FS.join(srcdir, sub)
                let dst = FS.join(prefix, "drive_c", "windows", target)
                if !FS.isDir(src) || !FS.isDir(dst) { continue }
                for name in names {
                    let f = FS.join(src, name + ".dll")
                    if FS.exists(f) { try ops.copy2(f, FS.join(dst, name + ".dll")) }
                }
            }
        }
    }

    /// Everything done to the prefix before Wine starts the game: first boot, profile layout, DLLs, registry.
    public static func prepare(ctx: Context, env: [String: String], wine: [String], prefix: String, backends b: Backends,
                               ops: Ops) throws {
        let lib = ctx.lib
        try ops.makedirs(prefix)
        if !FS.isDir(FS.join(prefix, "drive_c")) { ops.wine(wine + ["wineboot", "-u"], env: env) }
        let layout = ProfileLayout(variant: ctx.variant, login: ctx.login, ops: ops)
        layout.ensureSteamuser(prefix)
        layout.ensureRealShellDirs(prefix)
        layout.ensureLegacyUserPaths(prefix)
        try installDlls(prefix: prefix, srcdir: FS.join(lib, "wine"), names: ["lsteamclient", "steamclient64", "steamclient"], ops: ops)
        SteamRegistry.ensureActiveProcess(wine: wine, env: env, prefix: prefix, ops: ops)
        SteamRegistry.ensureSteamPath(ctx: ctx, wine: wine, env: env, prefix: prefix, ops: ops)
        if b.d3d11 == "dxmt" {
            try installDlls(prefix: prefix, srcdir: FS.join(lib, "dxmt"), names: ["d3d11", "d3d10core", "dxgi", "winemetal"], ops: ops)
        } else if b.d3d11 == "dxvk" {
            try installDlls(prefix: prefix, srcdir: FS.join(lib, "dxvk"), names: ["d3d11", "d3d10core", "dxgi"], ops: ops)
        }
        if b.d3d9 == "dxvk" { try installDlls(prefix: prefix, srcdir: FS.join(lib, "dxvk"), names: ["d3d9"], ops: ops) }
        if b.d3d12 == "vkd3d" {
            try installDlls(prefix: prefix, srcdir: FS.join(lib, "vkd3d-proton"), names: ["d3d12", "d3d12core"], ops: ops)
        }
    }
}
