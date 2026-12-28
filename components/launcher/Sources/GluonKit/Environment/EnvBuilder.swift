import Foundation

/// Builds the environment Wine is started with: tuning defaults, per-app quirks, D3D12 routing, backend selection, DLL routing,
/// library paths, GStreamer and the Steam overlay. The decisions live in `Tuning`, `Quirks`, `D3D12Routing`, `BackendSelection` and
/// `DllRouting`; this type reads the filesystem to feed them and applies the results to the environment.
enum EnvBuilder {

    struct Result {
        var env: [String: String]
        var backends: Backends
    }

    /// tune + quirks + the D3D12 routing the context carries + backend selection + dll overrides + library paths. `hiding` is the Direct3D generation the user
    /// asked to hide for this game (`LowerDirectX`).
    static func build(ctx: Context, env input: [String: String], hiding: DirectXVersion? = nil, ops: Ops) -> Result {
        var env = input
        // With SIP disabled, dyld can try Steam's libraries in arm64e system tools such as arch.
        env.removeValue(forKey: EnvKey.dyldInsertLibraries)
        tune(ctx: ctx, env: &env, ops: ops)
        Quirks.applyDefaults(env: &env)
        Quirks.applyFexConfig(ctx: ctx, env: &env, ops: ops)
        D3D12Routing.apply(ctx.routing, variant: ctx.variant, env: &env, ops: ops)

        let backends = selectBackends(ctx: ctx, env: &env, ops: ops)
        var routing = DllRouting.make(backends: backends, lib: ctx.lib, gptk: ctx.gptk)
        if let hidden = hiding {
            routing.overrides = LowerDirectX.hiding(hidden, in: routing.overrides)
            ops.notice(LowerDirectX.notice(hiding: hidden))
        }
        applyDllRouting(routing, env: &env)
        let icd = kosmicKrispICD(ctx)
        if FileSystem.exists(icd) { env[EnvKey.vkDriverFiles] = icd }
        applyLibraryPaths(ctx: ctx, env: &env)
        applyGStreamer(ctx: ctx, env: &env)
        applyOverlay(lib: ctx.lib, env: &env)
        if env.nonEmpty(EnvKey.steamStatusFile) == nil {
            env[EnvKey.steamStatusFile] = FileSystem.join(ctx.appSupportDir, Context.steamStatusFileName)
        }
        if let compat = env.nonEmpty(EnvKey.steamCompatDataPath) {
            env[EnvKey.winePrefix] = PrefixSlots.activePrefix(in: compat)
        }
        return Result(env: env, backends: backends)
    }

    // MARK: Tuning

    /// Performance defaults. Every value can be overridden by exporting the variable first.
    static func tune(ctx: Context, env: inout [String: String], ops: Ops) {
        // Defaults saved by Gluon.app (settings.json); explicit environment variables always win.
        GluonSettings.load(appSupport: ctx.appSupportDir).applyDefaults(to: &env)
        Tuning.applyLogging(to: &env)
        ensureShaderCache(ctx: ctx, env: &env, ops: ops)
        Tuning.applyDefaults(variant: ctx.variant, to: &env)
    }

    /// Persistent DXMT shader cache outside the prefix, one directory per variant and app id: each variant ships its
    /// own DXMT build.
    private static func ensureShaderCache(ctx: Context, env: inout [String: String], ops: Ops) {
        guard env[EnvKey.dxmtShaderCachePath] == nil else { return }
        let appId = Context.appId(env)
        let cache = FileSystem.join(ctx.cacheDir, "dxmt", ctx.variant.rawValue, appId.isEmpty ? "default" : appId)
        do {
            try ops.createDirectories(cache)
            env[EnvKey.dxmtShaderCachePath] = cache
        } catch {
            // The cache is an optimisation: run without it.
        }
    }

    // MARK: Backends

    private static func kosmicKrispICD(_ ctx: Context) -> String {
        FileSystem.join(ctx.lib, "vulkan", "kosmickrisp_icd.json")
    }

    private static func selectBackends(ctx: Context, env: inout [String: String], ops: Ops) -> Backends {
        let hasICD = FileSystem.exists(kosmicKrispICD(ctx))
        let capabilities = BackendSelection.Capabilities(
            variant: ctx.variant,
            hasKosmicKrispICD: hasICD,
            hasVulkanDriver: hasICD || FileSystem.exists(FileSystem.join(ctx.lib, "libMoltenVK.dylib")),
            hasGPTK: GptkLocation.isImported(at: ctx.gptk))
        let requested = Backends.requested(env: env)
        let outcome = BackendSelection.resolve(requested: requested.backends, capabilities: capabilities)
        (requested.notices + outcome.notices).forEach(ops.notice)
        env[EnvKey.resolvedBackends] = outcome.backends.summary
        return outcome.backends
    }

    // MARK: DLL routing

    private static func applyDllRouting(_ routing: DllRouting, env: inout [String: String]) {
        var overrides = routing.overrides
        if !routing.dllPath.isEmpty {
            let search = routing.dllPath + [env.nonEmpty(EnvKey.wineDllPath)].compactMap { $0 }
            env[EnvKey.wineDllPath] = search.joined(separator: ":")
        }
        overrides += ["lsteamclient=b"]
        env[EnvKey.wineDllOverrides] = overrides.joined(separator: ";") + ";" + (env[EnvKey.wineDllOverrides] ?? "")
    }

    // MARK: Library paths

    private static func applyLibraryPaths(ctx: Context, env: inout [String: String]) {
        let gptkExternal = FileSystem.join(ctx.gptk, "external")
        let hasGptkExternal = FileSystem.isDir(gptkExternal)
        var steamClientDir = env[EnvKey.steamCompatClientInstallPath] ?? ""
        if steamClientDir.isEmpty || !hasSteamClient(steamClientDir) {
            let found = locateSteamClient(configured: steamClientDir, ctx: ctx)
            if let found = found { env[EnvKey.steamCompatClientInstallPath] = found }
            steamClientDir = found ?? ""
        }
        var libraryPaths = [ctx.lib]
        if hasGptkExternal { libraryPaths.append(gptkExternal) }
        if !steamClientDir.isEmpty { libraryPaths.append(steamClientDir) }
        env[EnvKey.dyldFallbackLibraryPath] = libraryPaths.joined(separator: ":") + ":"
            + (env[EnvKey.dyldFallbackLibraryPath] ?? "")
        if hasGptkExternal {
            env[EnvKey.dyldFallbackFrameworkPath] = gptkExternal + ":" + (env[EnvKey.dyldFallbackFrameworkPath] ?? "")
        }
    }

    private static let steamClientLibrary = "steamclient.dylib"

    private static func hasSteamClient(_ dir: String) -> Bool {
        FileSystem.isFile(FileSystem.join(dir, steamClientLibrary))
    }

    /// The native Steam client's MacOS directory (holds steamclient.dylib), looked up under the configured install
    /// path first and the default Steam folder second.
    private static func locateSteamClient(configured: String, ctx: Context) -> String? {
        let bases = (configured.isEmpty ? [] : [configured]) + [ctx.macSteamDir]
        for base in bases {
            let candidate = FileSystem.join(base, "Steam.AppBundle", "Steam", "Contents", "MacOS")
            if hasSteamClient(candidate) { return candidate }
        }
        return nil
    }

    // MARK: GStreamer

    /// The media backend of winegstreamer: only the plugins the runtime ships (a GStreamer installed on the Mac is
    /// arm64 and must never be searched), and a registry per variant beside the game's prefix, so scanning the plugins
    /// costs the first start only and nothing is written to ~/.cache. GStreamer creates the registry's directory when
    /// it writes the file. A runtime without plugins is left alone.
    private static func applyGStreamer(ctx: Context, env: inout [String: String]) {
        let plugins = FileSystem.join(ctx.lib, GStreamerEnvironment.pluginDirectoryName)
        guard FileSystem.isDir(plugins) else { return }
        let base = env.nonEmpty(EnvKey.steamCompatDataPath) ?? ctx.cacheDir
        let registryDir = FileSystem.join(base, GStreamerEnvironment.registryDirectoryName)
        let variables = GStreamerEnvironment.variables(pluginDirectory: plugins, registryDirectory: registryDir,
                                                       variant: ctx.variant)
        env.merge(variables) { _, new in new }
    }

    // MARK: Steam overlay

    private static func applyOverlay(lib: String, env: inout [String: String]) {
        let inserted = env[EnvKey.steamDyldInsertLibraries] ?? ""
        // Steam overlay on D3DMetal 4 / HDR: Gluon's overlay shim. A user-set GLUON_OVERLAY_SHIM wins.
        let shim = FileSystem.join(lib, OverlayLibrary.shim)
        if !inserted.isEmpty && !env.isOn(EnvKey.noOverlayShim) && env.nonEmpty(EnvKey.overlayShim) == nil
            && FileSystem.isFile(shim) {
            env[EnvKey.overlayShim] = shim
        }
        // Overlay GL fix: cheap glBufferSubData for Valve's overlay on OpenGL games. GLUON_OVERLAY_GLFIX=0 opts out.
        let glFix = FileSystem.join(lib, OverlayLibrary.glFix)
        if !inserted.isEmpty && env.isOn(EnvKey.overlayGlFix, default: true) &&
            FileSystem.isFile(glFix) && !inserted.contains(glFix) {
            env[EnvKey.steamDyldInsertLibraries] = inserted + ":" + glFix
        }
        // The loader that brings those libraries into the game's process (and only there: gluon_bridge.exe hands
        // this variable to Wine for the game, so wineserver and Wine's helpers never load the overlay). The game
        // gets it whether or not it uses Steamworks.
        let loader = FileSystem.join(lib, OverlayLibrary.loader)
        if !inserted.isEmpty && FileSystem.isFile(loader) { env[EnvKey.gameDyldInsertLibraries] = loader }
    }
}
