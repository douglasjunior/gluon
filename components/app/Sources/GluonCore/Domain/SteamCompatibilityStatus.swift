import Foundation

private struct StatusLine: Decodable {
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

public struct SteamCompatibilityStatus: Equatable {
    public var steamBuild: String?
    public var features: [EnablerFeature: EnablerFeatureStatus]
    public var missingInterfaces: [MissingInterfaceReport]

    public init(steamBuild: String? = nil, features: [EnablerFeature: EnablerFeatureStatus] = [:],
                missingInterfaces: [MissingInterfaceReport] = []) {
        self.steamBuild = steamBuild
        self.features = features
        self.missingInterfaces = missingInterfaces
    }

    public var failedFeatures: [EnablerFeatureStatus] {
        features.values.filter { $0.state == .failed }.sorted { $0.feature < $1.feature }
    }

    public var pendingFeatures: [EnablerFeatureStatus] {
        features.values.filter { $0.state == .pending }.sorted { $0.feature < $1.feature }
    }

    public static func parse(_ content: String) -> SteamCompatibilityStatus {
        var result = SteamCompatibilityStatus()
        var seenInterfaces = Set<MissingInterfaceReport>()
        let decoder = JSONDecoder()

        for rawLine in content.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty,
                  let data = trimmed.data(using: .utf8),
                  let line = try? decoder.decode(StatusLine.self, from: data) else { continue }
            apply(line, to: &result, seenInterfaces: &seenInterfaces)
        }
        return result
    }

    private static func apply(_ line: StatusLine, to status: inout SteamCompatibilityStatus,
                              seenInterfaces: inout Set<MissingInterfaceReport>) {
        if line.source == "enabler" {
            let build = line.steamBuild.flatMap { $0.isEmpty ? nil : $0 }
            if let build, build != "unknown" {
                status.steamBuild = build
            } else if status.steamBuild == nil, let build {
                status.steamBuild = build
            }

            if line.event == "start", line.process == "steam_osx" {
                status.features.removeAll()
                status.missingInterfaces.removeAll()
                seenInterfaces.removeAll()
            } else if line.event == "feature", let rawFeat = line.feature, !rawFeat.isEmpty, let state = line.state {
                let feature = EnablerFeature(rawValue: rawFeat)
                status.features[feature] = EnablerFeatureStatus(
                    feature: feature, state: state, steamBuild: build ?? "unknown", detail: line.detail ?? ""
                )
            }
        } else if line.source == "lsteamclient", line.event == "missing_interface",
                  let iface = line.interfaceName, !iface.isEmpty {
            let report = MissingInterfaceReport(appID: line.appID ?? "unknown", interfaceName: iface)
            if seenInterfaces.insert(report).inserted {
                status.missingInterfaces.append(report)
            }
        }
    }
}
