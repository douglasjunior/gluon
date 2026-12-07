import Foundation

public enum SteamCompatibility {
    /// Single source of truth for the Steam client build Gluon was validated on.
    public static let validatedSteamBuild = "1794536281"
}

public struct EnablerFeatureStatus: Equatable {
    public enum State: String, Equatable {
        case ok
        case failed
        case skipped
    }

    public var feature: String
    public var state: State
    public var steamBuild: String
    public var detail: String

    public init(feature: String, state: State, steamBuild: String, detail: String) {
        self.feature = feature
        self.state = state
        self.steamBuild = steamBuild
        self.detail = detail
    }
}

public struct MissingInterfaceReport: Equatable, Hashable {
    public var appID: String
    public var interfaceName: String

    public init(appID: String, interfaceName: String) {
        self.appID = appID
        self.interfaceName = interfaceName
    }
}

public struct SteamCompatibilityStatus: Equatable {
    public var steamBuild: String?
    public var features: [String: EnablerFeatureStatus]
    public var missingInterfaces: [MissingInterfaceReport]

    public init(steamBuild: String? = nil, features: [String: EnablerFeatureStatus] = [:],
                missingInterfaces: [MissingInterfaceReport] = []) {
        self.steamBuild = steamBuild
        self.features = features
        self.missingInterfaces = missingInterfaces
    }

    public var failedFeatures: [EnablerFeatureStatus] {
        features.values.filter { $0.state == .failed }.sorted { $0.feature < $1.feature }
    }

    public static func load(_ url: URL) -> SteamCompatibilityStatus {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            return SteamCompatibilityStatus()
        }
        return parse(content)
    }

    public static func parse(_ content: String) -> SteamCompatibilityStatus {
        var steamBuild: String?
        var features: [String: EnablerFeatureStatus] = [:]
        var missingInterfaces: [MissingInterfaceReport] = []
        var seenInterfaces = Set<MissingInterfaceReport>()

        for rawLine in content.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty,
                  let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let source = obj["source"] as? String,
                  let event = obj["event"] as? String else { continue }

            if source == "enabler" {
                let build = (obj["steam_build"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                if let build, build != "unknown" {
                    steamBuild = build
                } else if steamBuild == nil, let build {
                    steamBuild = build
                }

                if event == "start", let proc = obj["process"] as? String, proc == "steam_osx" {
                    features.removeAll()
                    missingInterfaces.removeAll()
                    seenInterfaces.removeAll()
                } else if event == "feature",
                          let feature = obj["feature"] as? String,
                          let stateRaw = obj["state"] as? String,
                          let state = EnablerFeatureStatus.State(rawValue: stateRaw) {
                    let detail = obj["detail"] as? String ?? ""
                    features[feature] = EnablerFeatureStatus(feature: feature, state: state,
                                                             steamBuild: build ?? "unknown", detail: detail)
                }
            } else if source == "lsteamclient", event == "missing_interface",
                      let iface = obj["interface"] as? String, !iface.isEmpty {
                let appID = obj["appid"] as? String ?? "unknown"
                let report = MissingInterfaceReport(appID: appID, interfaceName: iface)
                if seenInterfaces.insert(report).inserted {
                    missingInterfaces.append(report)
                }
            }
        }

        return SteamCompatibilityStatus(steamBuild: steamBuild, features: features,
                                        missingInterfaces: missingInterfaces)
    }
}

public struct SteamCompatibilityNotice: Equatable {
    public var title: String
    public var summary: String
    public var detail: String

    public init(title: String, summary: String, detail: String) {
        self.title = title
        self.summary = summary
        self.detail = detail
    }

    public static func make(status: SteamCompatibilityStatus, games: [GameEntry],
                            validatedBuild: String = SteamCompatibility.validatedSteamBuild)
    -> SteamCompatibilityNotice? {
        let failed = status.failedFeatures
        let missing = status.missingInterfaces
        guard !failed.isEmpty || !missing.isEmpty else { return nil }

        let gameNames = Dictionary(uniqueKeysWithValues: games.map { ($0.id, $0.name) })
        var issues: [String] = failed.map { featureLabel($0.feature) }
        for item in missing {
            let gameLabel: String
            if let name = gameNames[item.appID] {
                gameLabel = name
            } else if item.appID != "unknown" && !item.appID.isEmpty {
                gameLabel = L("App %@", item.appID)
            } else {
                gameLabel = L("Unknown game")
            }
            issues.append(L("%@ (missing %@)", gameLabel, item.interfaceName))
        }

        let summary = L("Stopped working: %@.", issues.joined(separator: ", "))
        let detail: String
        if let installed = status.steamBuild, !installed.isEmpty, installed != "unknown" {
            detail = L("Installed Steam build: %@ (Gluon was validated on %@). A Gluon update is needed.",
                       installed, validatedBuild)
        } else {
            detail = L("Gluon was validated on Steam build %@. A Gluon update is needed.", validatedBuild)
        }

        return SteamCompatibilityNotice(title: L("Steam compatibility"), summary: summary, detail: detail)
    }

    private static func featureLabel(_ feature: String) -> String {
        switch feature {
        case "compat_enable": return L("Steam Play enablement")
        case "oslist_override": return L("Windows-only game install gate")
        case "compat_webui": return L("Compatibility picker routes")
        case "webpatch": return L("Compatibility UI panels")
        case "spawn_filter": return L("Child process environment filter")
        case "terminate_fallback": return L("Stop button process termination")
        default: return feature
        }
    }
}
