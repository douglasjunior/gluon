/// The environment GStreamer reads (winegstreamer's media backend). Pure: `EnvBuilder` decides where the directories
/// are.
enum GStreamerEnvironment {
    /// The runtime's plugin directory (lib/gstreamer-1.0) and the registry directory name, which Proton also uses
    /// beside the prefix.
    static let directoryName = "gstreamer-1.0"
    static let registryFileName = "registry.bin"

    /// `GST_PLUGIN_SYSTEM_PATH_1_0` replaces GStreamer's default plugin directories, so nothing outside the runtime is
    /// loaded; `GST_REGISTRY_1_0` is the file its plugin registry is cached in.
    static func variables(pluginDirectory: String, registryDirectory: String) -> [String: String] {
        [
            EnvKey.gstPluginSystemPath: pluginDirectory,
            EnvKey.gstRegistry: FileSystem.join(registryDirectory, registryFileName),
        ]
    }
}
