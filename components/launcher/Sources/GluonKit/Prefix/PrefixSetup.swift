import Foundation

enum PrefixSetup {
    /// Native DLLs to copy into the prefix from `<lib>/<libSubdir>`.
    struct DllSet: Equatable {
        var libSubdir: String
        var names: [String]
    }

    /// Source layouts inside a DLL directory: (64-bit subdir, 32-bit subdir), copied to the prefix's 64-bit and 32-bit
    /// system folders. The backends' release archives use `x64` with `x32` or `x86`; Wine-built DLLs and archives that
    /// ship several architectures use Wine's folder names, of which only the variant's 64-bit one fits its prefix.
    static func architectureLayouts(for variant: WineVariant) -> [(String, String)] {
        [("x64", "x32"), ("x64", "x86"), (variant.windows64Folder, "i386-windows")]
    }

    /// Where a prefix keeps the DLLs of each bitness (in `C:\windows`).
    static let system64Folder = "system32"
    static let system32Folder = "syswow64"

    /// The Steam folder of a prefix as Windows names it: where Valve's steamclient DLLs are placed and what
    /// `ActiveProcess` names. The one definition; the host form below and the paths handed to `gluon_bridge.exe`
    /// (`ActiveProcessDlls`) come from it.
    static let steamFolder = #"C:\Program Files (x86)\Steam"#

    /// `steamFolder` inside the prefix's host folder.
    static let steamFolderInPrefix = PrefixSlots.driveCName + "/"
        + steamFolder.dropFirst(3).replacingOccurrences(of: "\\", with: "/")

    // MARK: Pure: which DLLs

    /// Steam client bridge DLL, always installed. Valve's own `steamclient.dll` and `steamclient64.dll`, which Wine
    /// loads from the prefix's Steam folder and runs lsteamclient behind, are placed by `placeSteamClients`.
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
        /// Whether this run may change which prefix is active (`Verb.switchesPrefix`).
        let switchesPrefix: Bool
    }

    struct Outcome: Equatable {
        /// A Valve file could not be placed or replaced, in the prefix (`placeSteamClients`) or in the game's Steam
        /// library (`LegacyCompat.place`).
        var legacyCompatFailed = false
        /// The DLLs `ActiveProcess` is to name, for `gluon_bridge.exe`.
        var activeProcessDlls = ActiveProcessDlls.lsteamclient
    }

    enum Failure: Error, CustomStringConvertible {
        case wineboot(Int32)
        case missingWindows(String)

        var description: String {
            let reason = switch self {
            case .wineboot(let status): "wineboot ended with status \(status)"
            case .missingWindows(let file): "wineboot did not install \(file)"
            }
            return "the game's Windows could not be set up: " + reason
        }
    }

    /// Everything done to the prefix before Wine starts the game: the variant's prefix made active, first boot,
    /// profile layout and the user's data carried over from the previous variant's prefix, game drive, Steam keys,
    /// DLLs and Valve's legacycompat files in the prefix and in the game's Steam library. A failed first boot stops
    /// setup. A Valve file that cannot be placed is reported and the launch goes on (ADR 0039).
    @discardableResult
    static func prepare(_ req: Request, ops: Ops) throws -> Outcome {
        let slots = PrefixSlots(prefix: req.prefix, ops: ops)
        if req.switchesPrefix {
            try slots.activate(req.ctx.variant)
        } else {
            try slots.requireActive(req.ctx.variant)
        }
        try bootIfNeeded(req, slots: slots, ops: ops)

        let layout = ProfileLayout(variant: req.ctx.variant, login: req.ctx.login, ops: ops)
        layout.ensureSteamuser(req.prefix)
        layout.ensureRealShellDirs(req.prefix)
        layout.ensureLegacyUserPaths(req.prefix)
        slots.carryPending(layout: layout)
        let lookup = GameLibrary.lookup(env: req.env)
        GameDrive.sync(library: lookup, env: req.env, prefix: req.prefix, ops: ops)

        let variant = req.ctx.variant

        try install(steamClientDlls, variant: variant, lib: req.ctx.lib, prefix: req.prefix, ops: ops)
        let steamDll = LegacyCompat.place(appSupport: req.ctx.appSupportDir, library: lookup, ops: ops)
        let clients = placeSteamClients(appSupport: req.ctx.appSupportDir, prefix: req.prefix, ops: ops)
        SteamRegistry.ensureSteamPath(ctx: req.ctx, wine: req.wine, env: req.env, prefix: req.prefix, ops: ops)
        for set in backendDlls(for: req.backends) {
            try install(set, variant: variant, lib: req.ctx.lib, prefix: req.prefix, ops: ops)
        }
        return Outcome(legacyCompatFailed: steamDll == .failed || clients.failed,
                       activeProcessDlls: ActiveProcessDlls.choose(valveFilesInPrefix: clients.placed))
    }

    private static func bootIfNeeded(_ req: Request, slots: PrefixSlots, ops: Ops) throws {
        guard !slots.isBooted else { return }
        try slots.completeDefaultDriveLayout()
        let status = ops.wine(req.wine + ["wineboot", "-u"], env: req.env)
        guard status == 0 else { throw Failure.wineboot(status) }
        // Wine can report success even when its installer did not populate Windows.
        let coreDll = "kernel32.dll"
        let installed = FileSystem.join(PrefixSlots.driveC(of: req.prefix), "windows", system64Folder, coreDll)
        guard ops.dryRun || FileSystem.isFile(installed) else { throw Failure.missingWindows(coreDll) }
        try slots.markBooted()
    }

    private static func install(_ set: DllSet, variant: WineVariant, lib: String, prefix: String, ops: Ops) throws {
        try installDlls(variant: variant, prefix: prefix, srcdir: FileSystem.join(lib, set.libSubdir),
                        names: set.names, ops: ops)
    }

    /// Copies native DLLs (DXVK, vkd3d-proton, DXMT, lsteamclient) into the prefix, 64-bit and 32-bit.
    static func installDlls(variant: WineVariant, prefix: String, srcdir: String, names: [String], ops: Ops) throws {
        for (subdir64, subdir32) in architectureLayouts(for: variant) {
            for (subdir, target) in [(subdir64, system64Folder), (subdir32, system32Folder)] {
                let source = FileSystem.join(srcdir, subdir)
                let destination = FileSystem.join(PrefixSlots.driveC(of: prefix), "windows", target)
                if !FileSystem.isDir(source) || !FileSystem.isDir(destination) { continue }
                for name in names {
                    let file = FileSystem.join(source, name + ".dll")
                    if FileSystem.exists(file) { try ops.copyFile(file, FileSystem.join(destination, name + ".dll")) }
                }
            }
        }
    }

    // MARK: Valve's steamclient DLLs

    /// What `placeSteamClients` left in the prefix.
    struct SteamClientsPlacement: Equatable {
        /// The names of Valve's DLLs now in the prefix's Steam folder.
        var placed: Set<String> = []
        /// A DLL could not be copied or removed; the launch goes on, naming lsteamclient for it.
        var failed = false
    }

    /// Makes the prefix's Steam folder hold exactly the Valve steamclient DLLs that setup fetched (ADR 0040): each
    /// fetched DLL is copied in, and a DLL setup no longer holds is removed, so the folder never keeps a file the
    /// fetch dropped. Like `installDlls` it always copies and never compares: a copy is cheap and a rule that skips
    /// "unchanged" files must trust a size and a time that a changed file can share. The prefix is Gluon's own, so
    /// nothing is recorded. A failure is a notice for that file, never a reason to stop the launch.
    static func placeSteamClients(appSupport: String, prefix: String, ops: Ops) -> SteamClientsPlacement {
        let folder = FileSystem.join(prefix, steamFolderInPrefix)
        var result = SteamClientsPlacement()
        for file in LegacyCompat.files where file.home == .prefixSteamFolder {
            let source = FileSystem.join(LegacyCompat.sourceDir(appSupport: appSupport), file.name)
            let destination = FileSystem.join(folder, file.name)
            do {
                if FileSystem.isFile(source) {
                    try ops.createDirectories(folder)
                    try ops.copyFile(source, destination)
                    result.placed.insert(file.name)
                } else if FileSystem.entryExists(destination) {
                    try ops.unlink(destination)
                }
            } catch {
                ops.notice("gluon: could not update \(file.name) in \(folder): \(error)\n")
                result.failed = true
            }
        }
        return result
    }
}
