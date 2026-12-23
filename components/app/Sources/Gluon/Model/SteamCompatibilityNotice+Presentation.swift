import GluonCore

extension EnablerFeature {
    var localizedLabel: String {
        switch self {
        case .compatEnable: return L("Steam Play enablement")
        case .oslistOverride: return L("Windows-only game install gate")
        case .nativeBuildCheck: return L("Default tool for 32-bit Mac games")
        case .compatWebui: return L("Compatibility picker routes")
        case .webpatch: return L("Compatibility UI panels")
        case .spawnFilter: return L("Child process environment filter")
        case .terminateFallback: return L("Stop button process termination")
        case .cegExtract: return L("Custom executables for CEG games")
        case .cegServicecall: return L("Steam service calls for CEG games")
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
        switch steamBuild {
        case .untested(let reference):
            return L("Your Steam is newer than the versions this Gluon knows (last tested build: %@). "
                     + "Gluon needs to be updated.", reference)
        case .tested(let build):
            return L(
                "Steam build %@ is supported by this version of Gluon, "
                + "but a compatibility check failed. Restart Steam or check the logs for details.",
                build
            )
        case .unidentified, nil:
            return L("Installed Steam build could not be identified. Restart Steam or check the logs for details.")
        }
    }
}
