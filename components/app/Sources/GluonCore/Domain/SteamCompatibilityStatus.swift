import Foundation
import GluonKit

public struct SteamCompatibilityStatus: Equatable {
    public var steamBuild: SteamBuild?
    public var features: [EnablerFeature: EnablerFeatureStatus]
    public var missingInterfaces: [MissingInterfaceReport]

    public init(steamBuild: SteamBuild? = nil, features: [EnablerFeature: EnablerFeatureStatus] = [:],
                missingInterfaces: [MissingInterfaceReport] = []) {
        self.steamBuild = steamBuild
        self.features = features
        self.missingInterfaces = missingInterfaces
    }

    public var failedFeatures: [EnablerFeatureStatus] {
        features.values.filter { $0.state == .failed }.sorted { $0.feature < $1.feature }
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
            if line.event == "start", line.process == SteamProcess.name {
                status.steamBuild = nil
                status.features.removeAll()
                status.missingInterfaces.removeAll()
                seenInterfaces.removeAll()
            } else if line.event == "feature", let rawFeat = line.feature, !rawFeat.isEmpty, let state = line.state {
                let feature = EnablerFeature(rawValue: rawFeat)
                status.features[feature] = EnablerFeatureStatus(feature: feature, state: state,
                                                                detail: line.detail ?? "")
            }
            if let build = line.steamBuild { status.steamBuild = build }
        } else if line.source == "lsteamclient", line.event == "missing_interface",
                  let iface = line.interfaceName, !iface.isEmpty {
            let report = MissingInterfaceReport(appID: line.knownAppID, interfaceName: iface)
            if seenInterfaces.insert(report).inserted {
                status.missingInterfaces.append(report)
            }
        }
    }
}
