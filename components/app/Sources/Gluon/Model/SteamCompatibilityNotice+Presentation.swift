import GluonCore

extension EnablerFeature {
    var localizedLabel: String {
        switch self {
        case .compatEnable: return L("Steam Play enablement")
        case .oslistOverride: return L("Windows-only game install gate")
        case .compatWebui: return L("Compatibility picker routes")
        case .webpatch: return L("Compatibility UI panels")
        case .spawnFilter: return L("Child process environment filter")
        case .terminateFallback: return L("Stop button process termination")
        case .other(let raw): return raw
        }
    }
}

extension SteamCompatibilityNotice {
    var localizedTitle: String { L("Steam compatibility") }

    var localizedSummary: String {
        var issues = failedFeatures.map(\.localizedLabel)
        for item in missingInterfaces {
            let gameLabel: String
            switch item.game {
            case .named(let name): gameLabel = name
            case .appID(let id): gameLabel = L("App %@", id)
            case .unknown: gameLabel = L("Unknown game")
            }
            issues.append(L("%@ (missing %@)", gameLabel, item.interfaceName))
        }
        return L("Stopped working: %@.", issues.joined(separator: ", "))
    }

    var localizedDetail: String {
        if let installed = installedBuild, !installed.isEmpty, installed != "unknown" {
            return L("Installed Steam build: %@ (Gluon was validated on %@). A Gluon update is needed.",
                     installed, validatedBuild)
        }
        return L("Gluon was validated on Steam build %@. A Gluon update is needed.", validatedBuild)
    }
}
