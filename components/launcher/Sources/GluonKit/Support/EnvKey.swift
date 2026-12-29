/// Names of the environment variables the launcher reads or sets.
public enum EnvKey {
    // Gluon's own switches
    public static let d3d9 = "GLUON_D3D9"
    public static let d3d11 = "GLUON_D3D11"
    public static let d3d12 = "GLUON_D3D12"
    public static let resolvedBackends = "GLUON_RESOLVED"
    public static let runtimeRoot = "GLUON_RUNTIME_ROOT"
    public static let variant = "GLUON_VARIANT"
    public static let log = "GLUON_LOG"
    public static let logFile = "GLUON_LOG_FILE"
    public static let msync = "GLUON_MSYNC"
    public static let noOverlayShim = "GLUON_NO_OVERLAY_SHIM"
    public static let overlayShim = "GLUON_OVERLAY_SHIM"
    public static let overlayGlFix = "GLUON_OVERLAY_GLFIX"
    public static let noQuirks = "GLUON_NO_QUIRKS"
    public static let gptkDir = "GLUON_GPTK_DIR"
    public static let appSupport = "GLUON_APP_SUPPORT"
    public static let steamPath = "GLUON_STEAM_PATH"
    public static let steamStatusFile = "GLUON_STEAM_STATUS_FILE"
    public static let dryRun = "GLUON_DRY_RUN"
    static let gameDrive = "GLUON_GAME_DRIVE"
    /// Every Gluon variable above: what the launcher reads of its own, and what it hands to the programs it starts.
    public static let gluonVariables: Set<String> = [
        d3d9, d3d11, d3d12, resolvedBackends, runtimeRoot, variant, log, logFile, msync, noOverlayShim, overlayShim,
        overlayGlFix, noQuirks, gptkDir, appSupport, steamPath, steamStatusFile, dryRun, gameDrive,
        gameDyldInsertLibraries, steamClientDll, steamClientDll64,
    ]

    // Wine
    static let wineDebug = "WINEDEBUG"
    static let winePrefix = "WINEPREFIX"
    static let wineMsync = "WINEMSYNC"
    static let wineDllPath = "WINEDLLPATH"
    static let wineDllOverrides = "WINEDLLOVERRIDES"

    // Apple Metal: the Metal Performance HUD (frame rate, GPU time, memory) drawn over the game
    static let metalHud = "MTL_HUD_ENABLED"

    // DXMT and Vulkan
    static let dxmtShaderCachePath = "DXMT_SHADER_CACHE_PATH"
    static let dxmtLogLevel = "DXMT_LOG_LEVEL"
    static let vkDriverFiles = "VK_DRIVER_FILES"

    // Handed to gluon_bridge.exe, which sets it as DYLD_INSERT_LIBRARIES for the game only
    static let gameDyldInsertLibraries = "GLUON_GAME_DYLD_INSERT_LIBRARIES"
    // Handed to gluon_bridge.exe, which writes them as ActiveProcess's SteamClientDll and SteamClientDll64
    static let steamClientDll = "GLUON_STEAM_CLIENT_DLL"
    static let steamClientDll64 = "GLUON_STEAM_CLIENT_DLL64"

    // GStreamer, the media backend of Wine's winegstreamer
    static let gstPluginSystemPath = "GST_PLUGIN_SYSTEM_PATH_1_0"
    static let gstRegistry = "GST_REGISTRY_1_0"

    // macOS loader
    static let dyldInsertLibraries = "DYLD_INSERT_LIBRARIES"
    static let dyldFallbackLibraryPath = "DYLD_FALLBACK_LIBRARY_PATH"
    static let dyldFallbackFrameworkPath = "DYLD_FALLBACK_FRAMEWORK_PATH"

    // FEX: the folder it reads app configs from
    static let fexAppConfigLocation = "FEX_APP_CONFIG_LOCATION"
    // FEX-darwin: whether the emulated EFLAGS bits beyond NZCV and TF (PF, AF, DF) are reloaded from Wine's thread
    // context on every context sync (`WineVariant.environmentDefaults` sets it)
    static let fexCarryExtraEflags = "LMISXH_AKMOCL_EFLAGS"

    // Steam
    static let steamAppId = "SteamAppId"
    static let steamGameId = "SteamGameId"
    static let steamCompatDataPath = "STEAM_COMPAT_DATA_PATH"
    static let steamCompatInstallPath = "STEAM_COMPAT_INSTALL_PATH"
    static let steamCompatClientInstallPath = "STEAM_COMPAT_CLIENT_INSTALL_PATH"
    static let steamDyldInsertLibraries = "STEAM_DYLD_INSERT_LIBRARIES"
    static let steamOverlayGameId = "SteamOverlayGameId"
    static let steamCompatAppId = "STEAM_COMPAT_APP_ID"

    // Process
    static let home = "HOME"
    static let path = "PATH"
    static let user = "USER"
    static let logname = "LOGNAME"
    static let lname = "LNAME"
    static let username = "USERNAME"
    static let lang = "LANG"
    static let tmpdir = "TMPDIR"
    static let cfUserTextEncoding = "__CF_USER_TEXT_ENCODING"
}

/// Gluon's own variables (GLUON_*): empty counts as unset, and a switch is on unless set to "0". Other software's
/// variables (WINE*, DXMT_*, DYLD_*) keep their meaning: Gluon leaves any that is set alone, even when empty.
extension Dictionary where Key == String, Value == String {
    /// The value when it is set to something non-empty, else nil.
    public func nonEmpty(_ key: String) -> String? {
        guard let value = self[key], !value.isEmpty else { return nil }
        return value
    }

    /// A GLUON_* switch: on when set to anything but "0", else `defaultValue`.
    public func isOn(_ key: String, default defaultValue: Bool = false) -> Bool {
        guard let value = nonEmpty(key) else { return defaultValue }
        return value != "0"
    }
}
