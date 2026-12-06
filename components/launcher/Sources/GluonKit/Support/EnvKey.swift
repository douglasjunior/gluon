/// Names of the environment variables the launcher reads or sets.
enum EnvKey {
    // Gluon's own switches
    static let d3d9 = "GLUON_D3D9"
    static let d3d11 = "GLUON_D3D11"
    static let d3d12 = "GLUON_D3D12"
    static let resolvedBackends = "GLUON_RESOLVED"
    static let arch = "GLUON_ARCH"
    static let log = "GLUON_LOG"
    static let logFile = "GLUON_LOG_FILE"
    static let msync = "GLUON_MSYNC"
    static let noOverlayShim = "GLUON_NO_OVERLAY_SHIM"
    static let overlayGlFix = "GLUON_OVERLAY_GLFIX"
    static let noQuirks = "GLUON_NO_QUIRKS"
    static let gptkDir = "GLUON_GPTK_DIR"
    static let appSupport = "GLUON_APP_SUPPORT"
    static let steamPath = "GLUON_STEAM_PATH"

    // Wine
    static let wineDebug = "WINEDEBUG"
    static let winePrefix = "WINEPREFIX"
    static let wineMsync = "WINEMSYNC"
    static let wineDllPath = "WINEDLLPATH"
    static let wineDllOverrides = "WINEDLLOVERRIDES"

    // DXMT and Vulkan
    static let dxmtShaderCachePath = "DXMT_SHADER_CACHE_PATH"
    static let dxmtLogLevel = "DXMT_LOG_LEVEL"
    static let vkDriverFiles = "VK_DRIVER_FILES"

    // macOS loader
    static let dyldFallbackLibraryPath = "DYLD_FALLBACK_LIBRARY_PATH"
    static let dyldFallbackFrameworkPath = "DYLD_FALLBACK_FRAMEWORK_PATH"

    // Steam
    static let steamAppId = "SteamAppId"
    static let steamGameId = "SteamGameId"
    static let steamCompatDataPath = "STEAM_COMPAT_DATA_PATH"
    static let steamCompatClientInstallPath = "STEAM_COMPAT_CLIENT_INSTALL_PATH"
    static let steamDyldInsertLibraries = "STEAM_DYLD_INSERT_LIBRARIES"
    static let notprotonOverlayShim = "NOTPROTON_OVERLAY_SHIM"
    static let steamStatusFile = "GLUON_STEAM_STATUS_FILE"

    // Process
    static let home = "HOME"
}

extension Dictionary where Key == String, Value == String {
    /// The value when it is set to something non-empty, else nil.
    func nonEmpty(_ key: String) -> String? {
        guard let value = self[key], !value.isEmpty else { return nil }
        return value
    }
}
