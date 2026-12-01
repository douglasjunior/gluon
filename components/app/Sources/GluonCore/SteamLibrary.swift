import Foundation

public struct GameEntry: Identifiable, Equatable {
    public var id: String
    public var name: String
    public var lastPlayed: Date?
    public var sizeOnDisk: Int64?
    public var isDefault: Bool
    public init(id: String, name: String, lastPlayed: Date?, sizeOnDisk: Int64?, isDefault: Bool) {
        self.id = id; self.name = name; self.lastPlayed = lastPlayed; self.sizeOnDisk = sizeOnDisk; self.isDefault = isDefault
    }
}

/// Reads the games mapped to Gluon from Steam's config.vdf and appmanifests.
public struct SteamLibrary {
    public var steamSupport: URL
    public init(steamSupport: URL) { self.steamSupport = steamSupport }

    public static let toolIDs: Set<String> = ["gluon_proton", "gluon_proton_wine11"]

    private var configFile: URL { steamSupport.appendingPathComponent("config/config.vdf") }

    /// What config.vdf currently says about "Gluon for every Windows game" (compat tool of app "0"): `true` when it
    /// points to Gluon, `false` when it is unset or another tool's, `nil` when there is no readable config.vdf yet.
    public func globalDefaultIsGluon() -> Bool? {
        guard let text = try? String(contentsOf: configFile, encoding: .utf8) else { return nil }
        guard let map = VDF.find("CompatToolMapping", in: VDF.parse(text)),
              case .dict(let d)? = map.first(where: { $0.0 == "0" })?.1, let n = VDF.string("name", d) else { return false }
        return Self.toolIDs.contains(n)
    }

    public func games() -> [GameEntry] {
        guard let text = try? String(contentsOf: configFile, encoding: .utf8),
              let map = VDF.find("CompatToolMapping", in: VDF.parse(text)) else { return [] }
        var globalDefault = false
        var gluonIDs = Set<String>()
        var otherMappedIDs = Set<String>()
        for (appid, v) in map {
            guard case .dict(let d) = v, let n = VDF.string("name", d) else { continue }
            if Self.toolIDs.contains(n) {
                if appid == "0" { globalDefault = true } else { gluonIDs.insert(appid) }
            } else if appid != "0" {
                otherMappedIDs.insert(appid)
            }
        }
        let libs = libraryFolders()
        if globalDefault {
            let fm = FileManager.default
            for lib in libs {
                let compat = lib.appendingPathComponent("steamapps/compatdata")
                guard let entries = try? fm.contentsOfDirectory(atPath: compat.path) else { continue }
                for id in entries where !id.isEmpty && id != "0" && id.allSatisfy(\.isNumber) && !otherMappedIDs.contains(id) {
                    var isDir: ObjCBool = false
                    let pfx = compat.appendingPathComponent(id).appendingPathComponent("pfx")
                    if fm.fileExists(atPath: pfx.path, isDirectory: &isDir), isDir.boolValue {
                        gluonIDs.insert(id)
                    }
                }
            }
        }
        return gluonIDs.compactMap { id -> GameEntry? in
            for lib in libs {
                let f = lib.appendingPathComponent("steamapps/appmanifest_\(id).acf")
                if let t = try? String(contentsOf: f, encoding: .utf8),
                   let st = VDF.find("AppState", in: VDF.parse(t)) ?? Optional(VDF.parse(t)) {
                    let lp = VDF.string("LastPlayed", st).flatMap(TimeInterval.init).map { Date(timeIntervalSince1970: $0) }
                    return GameEntry(id: id, name: VDF.string("name", st) ?? "App \(id)", lastPlayed: (lp ?? .distantPast) == Date(timeIntervalSince1970: 0) ? nil : lp,
                                     sizeOnDisk: VDF.string("SizeOnDisk", st).flatMap(Int64.init), isDefault: globalDefault)
                }
            }
            return nil   // not installed (or tool/runtime app): not shown
        }.sorted {
            let d0 = $0.lastPlayed ?? .distantPast
            let d1 = $1.lastPlayed ?? .distantPast
            return d0 != d1 ? d0 > d1 : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func libraryFolders() -> [URL] {
        var out = [steamSupport]
        let f = steamSupport.appendingPathComponent("steamapps/libraryfolders.vdf")
        if let t = try? String(contentsOf: f, encoding: .utf8) {
            let root = VDF.parse(t)
            if let lf = VDF.find("libraryfolders", in: root) ?? Optional(root) {
                for (_, v) in lf { if case .dict(let d) = v, let p = VDF.string("path", d) { out.append(URL(fileURLWithPath: p)) } }
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.path).inserted }
    }

    /// Whether Gluon is registered: the tool link exists, and whether it is the global default.
    public func toolLinked() -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: steamSupport.appendingPathComponent("compatibilitytools.d/gluon_proton").path)) != nil
    }
}
