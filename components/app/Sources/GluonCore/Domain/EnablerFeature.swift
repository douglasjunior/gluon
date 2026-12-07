public enum EnablerFeature: Equatable, Hashable, Comparable {
    case compatEnable
    case oslistOverride
    case compatWebui
    case webpatch
    case spawnFilter
    case terminateFallback
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "compat_enable": self = .compatEnable
        case "oslist_override": self = .oslistOverride
        case "compat_webui": self = .compatWebui
        case "webpatch": self = .webpatch
        case "spawn_filter": self = .spawnFilter
        case "terminate_fallback": self = .terminateFallback
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .compatEnable: return "compat_enable"
        case .oslistOverride: return "oslist_override"
        case .compatWebui: return "compat_webui"
        case .webpatch: return "webpatch"
        case .spawnFilter: return "spawn_filter"
        case .terminateFallback: return "terminate_fallback"
        case .other(let value): return value
        }
    }

    public static func < (lhs: EnablerFeature, rhs: EnablerFeature) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
