import Foundation

struct StatusLine: Decodable {
    var source: String?
    var event: String?
    var process: String?
    var referenceBuild: String?
    var tested: Bool?
    var feature: String?
    var state: EnablerFeatureStatus.State?
    var detail: String?
    var interfaceName: String?
    var appID: String?

    /// `nil` on a line without a reference (no usable anchor file, or another writer).
    var steamBuild: SteamBuild? {
        guard let reference = Self.known(referenceBuild) else { return nil }
        guard let tested else { return .unidentified }
        return tested ? .tested(reference) : .untested(reference: reference)
    }
    /// The writers put "unknown" (or nothing) where they cannot tell; readers get nil instead.
    var knownAppID: String? { Self.known(appID) }

    private static func known(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value != "unknown" else { return nil }
        return value
    }

    enum CodingKeys: String, CodingKey {
        case source, event, process, feature, state, detail, tested
        case referenceBuild = "reference_build"
        case interfaceName = "interface"
        case appID = "appid"
    }
}
