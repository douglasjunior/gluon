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

    /// Steam client bridge DLL, always installed. Valve's own `steamclient.dll` and `steamclient64.dll`, which Wine
    /// loads from the prefix's Steam folder and runs lsteamclient behind, come from `LegacyCompat` (ADR 0040).
    static let steamClientDlls = DllSet(libSubdir: "wine", names: ["lsteamclient"])

    /// Native replacement DLLs the chosen backends need (D3D11, then D3D9, then D3D12).
    static func backendDlls(for backends: Backends) -> [DllSet] {
        var sets: [DllSet] = []
        switch backends.d3d11 {
        case .dxmt:
            sets.append(DllSet(libSubdir: "dxmt", names: ["d3d11", "d3d10core", "dxgi", "winemetal"]))
        case .dxvk:
            sets.append(DllSet(libSubdir: "dxvk", names: ["d3d11", "d3d10core", "dxgi"]))
        case .wined3d, .d3dmetal, .vkd3d:
            break
        }
        if backends.d3d9 == .dxvk { sets.append(DllSet(libSubdir: "dxvk", names: ["d3d9"])) }
        if backends.d3d12 == .vkd3d {
            sets.append(DllSet(libSubdir: "vkd3d-proton", names: ["d3d12", "d3d12core"]))
        }
        return sets
    }

    // MARK: Effects

    struct Request {
        let ctx: Context
        let env: [String: String]
        let wine: [String]
        let prefix: String
        let backends: Backends
    }

    struct Outcome: Equatable {
        /// Valve's files could not be placed in the game's Steam library or the prefix (`LegacyCompat.place`).
        var legacyCompatFailed = false
    }

    /// Everything done to the prefix before Wine starts the game: first boot, profile layout, Steam keys, DLLs and
    /// Valve's legacycompat files in the prefix and in the game's Steam library. A file that cannot be placed is
    /// reported and the launch goes on (ADR 0039).
    @discardableResult
    static func prepare(_ req: Request, ops: Ops) throws -> Outcome {
        try ops.createDirectories(req.prefix)
        if !FileSystem.isDir(FileSystem.join(req.prefix, "drive_c")) {
            ops.wine(req.wine + ["wineboot", "-u"], env: req.env)
        }

        let layout = ProfileLayout(variant: req.ctx.variant, login: req.ctx.login, ops: ops)
        layout.ensureSteamuser(req.prefix)
        layout.ensureRealShellDirs(req.prefix)
        layout.ensureLegacyUserPaths(req.prefix)

        try install(steamClientDlls, lib: req.ctx.lib, prefix: req.prefix, ops: ops)
        let library = LegacyCompat.place(appSupport: req.ctx.appSupportDir,
                                         installPath: req.env[EnvKey.steamCompatInstallPath] ?? "", ops: ops)
        let inPrefix = LegacyCompat.placeInPrefix(appSupport: req.ctx.appSupportDir, prefix: req.prefix, ops: ops)
        SteamRegistry.ensureSteamPath(ctx: req.ctx, wine: req.wine, env: req.env, prefix: req.prefix, ops: ops)
        for set in backendDlls(for: req.backends) { try install(set, lib: req.ctx.lib, prefix: req.prefix, ops: ops) }
        return Outcome(legacyCompatFailed: library == .failed || inPrefix == .failed)
    }

    private static func install(_ set: DllSet, lib: String, prefix: String, ops: Ops) throws {
        try installDlls(prefix: prefix, srcdir: FileSystem.join(lib, set.libSubdir), names: set.names, ops: ops)
    }

    /// Copies native DLLs (DXVK, vkd3d-proton, DXMT, lsteamclient) into the prefix, 64-bit and 32-bit.
    static func installDlls(prefix: String, srcdir: String, names: [String], ops: Ops) throws {
        for (subdir64, subdir32) in architectureLayouts {
            for (subdir, target) in [(subdir64, "system32"), (subdir32, "syswow64")] {
                let source = FileSystem.join(srcdir, subdir)
                let destination = FileSystem.join(prefix, "drive_c", "windows", target)
                if !FileSystem.isDir(source) || !FileSystem.isDir(destination) { continue }
                for name in names {
                    let file = FileSystem.join(source, name + ".dll")
                    if FileSystem.exists(file) { try ops.copyFile(file, FileSystem.join(destination, name + ".dll")) }
                }
            }
        }
    }
}
