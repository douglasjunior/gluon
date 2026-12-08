import Foundation

struct StatusLine: Decodable {
    var source: String?
    var event: String?
    var process: String?
    var steamBuild: String?
    var feature: String?
    var state: EnablerFeatureStatus.State?
    var detail: String?
    var interfaceName: String?
    var appID: String?

    /// The writers put "unknown" (or nothing) where they cannot tell; readers get nil instead.
    var knownSteamBuild: String? { Self.known(steamBuild) }
    var knownAppID: String? { Self.known(appID) }

    private static func known(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value != "unknown" else { return nil }
        return value
    }

    enum CodingKeys: String, CodingKey {
        case source, event, process, feature, state, detail
        case steamBuild = "steam_build"
        case interfaceName = "interface"
        case appID = "appid"
    }
}
