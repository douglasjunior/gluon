import Foundation

/// Gluon.app's Settings window, saved as `settings.json` in Gluon's app-support folder. The launcher applies them as
/// defaults only: an explicit environment variable always wins.
public struct GluonSettings: Codable, Equatable {
    public static let fileName = "settings.json"

    public var overlayShim = true
    public var msync = true
    public var verboseLogging = false
    public var performanceHud = false
    /// The runtime chosen at setup for games with no choice of their own (ADR 0057); nil until setup chooses one.
    public var defaultVariant: WineVariant?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case overlayShim, msync, verboseLogging, performanceHud, defaultVariant
    }

    /// A missing key or a value of the wrong type (a flag that is not a boolean, a variant Gluon does not know) keeps
    /// the default, so a damaged file changes nothing.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func flag(_ key: CodingKeys, _ fallback: Bool) -> Bool {
            ((try? values.decodeIfPresent(Bool.self, forKey: key)) ?? nil) ?? fallback
        }
        let defaults = GluonSettings()
        overlayShim = flag(.overlayShim, defaults.overlayShim)
        msync = flag(.msync, defaults.msync)
        verboseLogging = flag(.verboseLogging, defaults.verboseLogging)
        performanceHud = flag(.performanceHud, defaults.performanceHud)
        defaultVariant = (try? values.decodeIfPresent(WineVariant.self, forKey: .defaultVariant)) ?? nil
    }

    /// The settings as the environment variables the launcher already understands, unless the user exported them.
    func applyDefaults(to env: inout [String: String]) {
        if !overlayShim && env.nonEmpty(EnvKey.noOverlayShim) == nil { env[EnvKey.noOverlayShim] = "1" }
        if !msync && env.nonEmpty(EnvKey.msync) == nil { env[EnvKey.msync] = "0" }
        if verboseLogging && env.nonEmpty(EnvKey.log) == nil { env[EnvKey.log] = "1" }
        if performanceHud && env.nonEmpty(EnvKey.metalHud) == nil { env[EnvKey.metalHud] = "1" }
    }

    /// The settings saved in `appSupport`, or the defaults when there are none.
    static func load(appSupport: String) -> GluonSettings {
        guard let bytes = FileSystem.readBytes(FileSystem.join(appSupport, fileName)) else { return GluonSettings() }
        return (try? JSONDecoder().decode(GluonSettings.self, from: Data(bytes))) ?? GluonSettings()
    }
}
