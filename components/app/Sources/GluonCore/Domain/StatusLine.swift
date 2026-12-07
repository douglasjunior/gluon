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

    enum CodingKeys: String, CodingKey {
        case source, event, process, feature, state, detail
        case steamBuild = "steam_build"
        case interfaceName = "interface"
        case appID = "appid"
    }
}
