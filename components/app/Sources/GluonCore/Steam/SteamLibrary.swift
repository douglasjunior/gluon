import Foundation
import GluonKit

/// Reads the games mapped to Gluon from Steam's config.vdf and appmanifests.
public struct SteamLibrary {
    /// Steamworks Common Redistributables: the installers games share. Steam gives it an appmanifest and a prefix like
    /// a game's, but nobody plays it.
    private static let redistributablesAppID = "228980"

    public var steamSupport: URL

    public init(steamSupport: URL) { self.steamSupport = steamSupport }

    private var configFile: URL { steamSupport.appendingPathComponent(SteamCompatMap.configPath) }

    /// What config.vdf currently says about "Gluon for every Windows game" (compat tool of app "0"): `true` when it
    /// points to Gluon, `false` when it is unset or another tool's, `nil` when there is no readable config.vdf yet.
    public func globalDefaultIsGluon() -> Bool? {
        assignments()?.isGlobalDefault
    }

    /// The installed games that run with Gluon, most recently played first.
    public func games() -> [GameEntry] {
        guard let compat = assignments() else { return [] }
        let libraries = libraryFolders()
        var gluonIDs = compat.apps
        if compat.isGlobalDefault {
            gluonIDs.formUnion(compatdataAppIDs(in: libraries, excluding: compat.otherToolApps))
        }
        return gluonIDs
            .subtracting([Self.redistributablesAppID])
            .compactMap { id in entry(forAppID: id, in: libraries, isDefault: compat.isGlobalDefault) }
            .sorted(by: Self.mostRecentlyPlayedFirst)
    }

    /// Where the installed game lives, or nil when no library has its appmanifest.
    public func installation(ofAppID id: String) -> GameInstallation? {
        for library in libraryFolders() {
            guard let state = appState(ofAppID: id, in: library),
                  let installDir = VDF.string("installdir", state), !installDir.isEmpty else { continue }
            return GameInstallation(appId: id, library: library, installDir: installDir)
        }
        return nil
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

    /// Gluon's compat tool assignments, or nil when there is no readable config.vdf.
    private func assignments() -> CompatToolAssignments? {
        guard let text = try? String(contentsOf: configFile, encoding: .utf8) else { return nil }
        return CompatToolAssignments(configText: text, tool: SteamSetup.toolID)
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
                let prefix = PrefixSlots.activePrefix(in: compatdata.appendingPathComponent(id).path)
                if fileManager.fileExists(atPath: prefix, isDirectory: &isDirectory), isDirectory.boolValue {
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

    /// The game's entry from its appmanifest, or nil when it is not installed.
    private func entry(forAppID id: String, in libraries: [URL], isDefault: Bool) -> GameEntry? {
        for library in libraries {
            guard let state = appState(ofAppID: id, in: library) else { continue }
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

    /// The `AppState` of the game's appmanifest in `library`, or nil when the library has none.
    private func appState(ofAppID id: String, in library: URL) -> [String: VDF.Value]? {
        let manifest = library.appendingPathComponent("steamapps/appmanifest_\(id).acf")
        guard let text = try? String(contentsOf: manifest, encoding: .utf8) else { return nil }
        let parsed = VDF.parse(text)
        return VDF.find("AppState", in: parsed) ?? parsed
    }

    private static func mostRecentlyPlayedFirst(_ lhs: GameEntry, _ rhs: GameEntry) -> Bool {
        let lhsDate = lhs.lastPlayed ?? .distantPast
        let rhsDate = rhs.lastPlayed ?? .distantPast
        return lhsDate != rhsDate
            ? lhsDate > rhsDate
            : lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
    }
}
