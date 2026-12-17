/// The environment GStreamer reads (winegstreamer's media backend). Pure: `EnvBuilder` decides where the directories
/// are.
enum GStreamerEnvironment {
    /// The plugin directory in the runtime's lib directory.
    static let pluginDirectoryName = "gstreamer-1.0"
    /// The directory beside the game's prefix that holds the registry, named as Proton names it.
    static let registryDirectoryName = "gstreamer-1.0"
    /// The registry of `variant`'s plugins: each variant ships plugins built for its own architecture.
    static func registryFileName(_ variant: WineVariant) -> String { "registry.\(variant.rawValue).bin" }

    /// `GST_PLUGIN_SYSTEM_PATH_1_0` replaces GStreamer's default plugin directories, so nothing outside the runtime is
    /// loaded; `GST_REGISTRY_1_0` is the file its plugin registry is cached in.
    static func variables(pluginDirectory: String, registryDirectory: String,
                          variant: WineVariant) -> [String: String] {
        [
            EnvKey.gstPluginSystemPath: pluginDirectory,
            EnvKey.gstRegistry: FileSystem.join(registryDirectory, registryFileName(variant)),
        ]
    }
}
