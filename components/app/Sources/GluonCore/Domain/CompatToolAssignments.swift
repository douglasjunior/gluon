import GluonKit

/// What the compat tool mapping of Steam's config.vdf says about one tool: whether it is the global Steam Play default
/// and which apps are mapped to it or to another tool. An entry with an empty name is the "default" choice of a game's
/// Compatibility tab: no tool of its own, the same as no entry, so the game follows the global default.
struct CompatToolAssignments {
    var isGlobalDefault = false
    var apps = Set<String>()
    var otherToolApps = Set<String>()

    /// Reads the assignments of `tool` from config.vdf's text; a config.vdf with no mapping yet assigns nothing.
    init(configText: String, tool: String) {
        guard let mapping = VDF.find(SteamCompatMap.mappingBlock, in: VDF.parse(configText)) else { return }
        for (appID, value) in mapping {
            guard case .dict(let entry) = value, let name = VDF.string("name", entry), !name.isEmpty else { continue }
            let isGlobal = appID == SteamCompatMap.globalDefaultAppID
            if name == tool {
                if isGlobal { isGlobalDefault = true } else { apps.insert(appID) }
            } else if !isGlobal {
                otherToolApps.insert(appID)
            }
        }
    }
}
