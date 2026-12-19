import Foundation
import GluonKit

/// Reads the games mapped to Gluon from Steam's config.vdf and appmanifests.
public struct SteamLibrary {
    public var steamSupport: URL

    public init(steamSupport: URL) { self.steamSupport = steamSupport }

    private var configFile: URL { steamSupport.appendingPathComponent(SteamCompatMap.configPath) }

    /// What config.vdf currently says about "Gluon for every Windows game" (compat tool of app "0"): `true` when it
    /// points to Gluon, `false` when it is unset or another tool's, `nil` when there is no readable config.vdf yet.
    public func globalDefaultIsGluon() -> Bool? {
        guard let text = try? String(contentsOf: configFile, encoding: .utf8) else { return nil }
        guard let mapping = VDF.find(SteamCompatMap.mappingBlock, in: VDF.parse(text)),
              case .dict(let entry)? = mapping.first(where: { $0.0 == SteamCompatMap.globalDefaultAppID })?.1,
              let toolName = VDF.string("name", entry) else { return false }
        return toolName == SteamSetup.toolID
    }

    /// The installed games that run with Gluon, most recently played first.
    public func games() -> [GameEntry] {
        guard let text = try? String(contentsOf: configFile, encoding: .utf8),
              let mapping = VDF.find(SteamCompatMap.mappingBlock, in: VDF.parse(text)) else { return [] }
        let compat = compatMappedAppIDs(in: mapping)
        let libraries = libraryFolders()
        var gluonIDs = compat.gluon
        if compat.globalDefault {
            gluonIDs.formUnion(compatdataAppIDs(in: libraries, excluding: compat.otherTools))
        }
        return gluonIDs
            .compactMap { id in entry(forAppID: id, in: libraries, isDefault: compat.globalDefault) }
            .sorted(by: Self.mostRecentlyPlayedFirst)
    }

    /// Whether Gluon is registered: the tool link exists.
    public func toolLinked() -> Bool {
        let link = steamSupport.appendingPathComponent(SteamSetup.toolsFolder)
            .appendingPathComponent(SteamSetup.toolID).path
        return (try? FileManager.default.destinationOfSymbolicLink(atPath: link)) != nil
    }

    func libraryFolders() -> [URL] {
        var folders = [steamSupport]
        let file = steamSupport.appendingPathComponent("steamapps/libraryfolders.vdf")
        if let text = try? String(contentsOf: file, encoding: .utf8) {
            let root = VDF.parse(text)
            if let listed = VDF.find("libraryfolders", in: root) ?? Optional(root) {
                for (_, value) in listed {
                    if case .dict(let folder) = value, let path = VDF.string("path", folder) {
                        folders.append(URL(fileURLWithPath: path))
                    }
                }
            }
        }
        var seen = Set<String>()
        return folders.filter { seen.insert($0.path).inserted }
    }

    // MARK: Helpers

    private struct CompatMapped {
        var globalDefault = false
        var gluon = Set<String>()
        var otherTools = Set<String>()
    }

    /// Splits the compat tool mapping into Gluon's apps, other tools' apps and whether Gluon is the global default.
    private func compatMappedAppIDs(in mapping: [String: VDF.Value]) -> CompatMapped {
        var result = CompatMapped()
        for (appID, value) in mapping {
            // An empty name is the "default" choice in the game's Compatibility tab: no tool of its own, so the game
            // follows the global default, like a game with no entry.
            guard case .dict(let entry) = value, let toolName = VDF.string("name", entry), !toolName.isEmpty else {
                continue
            }
            let isGlobalDefault = appID == SteamCompatMap.globalDefaultAppID
            if toolName == SteamSetup.toolID {
                if isGlobalDefault { result.globalDefault = true } else { result.gluon.insert(appID) }
            } else if !isGlobalDefault {
                result.otherTools.insert(appID)
            }
        }
        return result
    }

    /// With Gluon as the global default, every game that already has a Wine prefix runs with it unless another tool
    /// is mapped to it explicitly.
    private func compatdataAppIDs(in libraries: [URL], excluding otherTools: Set<String>) -> Set<String> {
        let fileManager = FileManager.default
        var ids = Set<String>()
        for library in libraries {
            let compatdata = library.appendingPathComponent("steamapps/compatdata")
            guard let entries = try? fileManager.contentsOfDirectory(atPath: compatdata.path) else { continue }
            for id in entries where isGluonCandidate(id, excluding: otherTools) {
                var isDirectory: ObjCBool = false
                let prefix = compatdata.appendingPathComponent(id).appendingPathComponent("pfx")
                if fileManager.fileExists(atPath: prefix.path, isDirectory: &isDirectory), isDirectory.boolValue {
                    ids.insert(id)
                }
            }
        }
        return ids
    }

    /// A numeric compatdata folder name that no other tool claims.
    private func isGluonCandidate(_ id: String, excluding otherTools: Set<String>) -> Bool {
        !id.isEmpty && id != SteamCompatMap.globalDefaultAppID && id.allSatisfy(\.isNumber) && !otherTools.contains(id)
    }

    /// The game's entry from its appmanifest, or nil when it is not installed (or is a tool/runtime app).
    private func entry(forAppID id: String, in libraries: [URL], isDefault: Bool) -> GameEntry? {
        for library in libraries {
            let manifest = library.appendingPathComponent("steamapps/appmanifest_\(id).acf")
            guard let text = try? String(contentsOf: manifest, encoding: .utf8) else { continue }
            let parsed = VDF.parse(text)
            let state = VDF.find("AppState", in: parsed) ?? parsed
            let lastPlayed = VDF.string("LastPlayed", state).flatMap(TimeInterval.init)
                .map { Date(timeIntervalSince1970: $0) }
            // Steam writes 0 for "never played".
            let neverPlayed = (lastPlayed ?? .distantPast) == Date(timeIntervalSince1970: 0)
            return GameEntry(id: id,
                             name: VDF.string("name", state) ?? "App \(id)",
                             lastPlayed: neverPlayed ? nil : lastPlayed,
                             sizeOnDisk: VDF.string("SizeOnDisk", state).flatMap(Int64.init),
                             isDefault: isDefault)
        }
        return nil
    }

    private static func mostRecentlyPlayedFirst(_ lhs: GameEntry, _ rhs: GameEntry) -> Bool {
        let lhsDate = lhs.lastPlayed ?? .distantPast
        let rhsDate = rhs.lastPlayed ?? .distantPast
        return lhsDate != rhsDate
            ? lhsDate > rhsDate
            : lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
    }
}
