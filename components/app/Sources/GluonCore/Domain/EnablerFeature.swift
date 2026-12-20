public enum EnablerFeature: Equatable, Hashable, Comparable {
    case compatEnable
    case oslistOverride
    case nativeBuildCheck
    case compatWebui
    case webpatch
    case spawnFilter
    case terminateFallback
    case cegExtract
    case cegServicecall
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "compat_enable": self = .compatEnable
        case "oslist_override": self = .oslistOverride
        case "native_build_check": self = .nativeBuildCheck
        case "compat_webui": self = .compatWebui
        case "webpatch": self = .webpatch
        case "spawn_filter": self = .spawnFilter
        case "terminate_fallback": self = .terminateFallback
        case "ceg_extract": self = .cegExtract
        case "ceg_servicecall": self = .cegServicecall
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .compatEnable: return "compat_enable"
        case .oslistOverride: return "oslist_override"
        case .nativeBuildCheck: return "native_build_check"
        case .compatWebui: return "compat_webui"
        case .webpatch: return "webpatch"
        case .spawnFilter: return "spawn_filter"
        case .terminateFallback: return "terminate_fallback"
        case .cegExtract: return "ceg_extract"
        case .cegServicecall: return "ceg_servicecall"
        case .other(let value): return value
        }
    }

    public static func < (lhs: EnablerFeature, rhs: EnablerFeature) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
