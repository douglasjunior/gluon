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

    public func games() -> [GameEntry] {
        let cfg = steamSupport.appendingPathComponent("config/config.vdf")
        guard let text = try? String(contentsOf: cfg, encoding: .utf8),
              let map = VDF.find("CompatToolMapping", in: VDF.parse(text)) else { return [] }
        var globalDefault = false
        var ids: [String] = []
        for (appid, v) in map {
            guard case .dict(let d) = v, let n = VDF.string("name", d), Self.toolIDs.contains(n) else { continue }
            if appid == "0" { globalDefault = true } else { ids.append(appid) }
        }
        let libs = libraryFolders()
        return ids.compactMap { id -> GameEntry? in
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
        }.sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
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
