import Foundation

public struct SteamInstall: Equatable, Identifiable {
    public var path: String
    public var exists: Bool
    public var id: String { path }
    public init(path: String, exists: Bool) { self.path = path; self.exists = exists }
}

public enum SteamLocator {
    /// Candidate list: standard locations (always listed, flagged missing) plus Spotlight hits.
    public static func locate(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                              applicationDirs: [String] = ["/Applications"],
                              useSpotlight: Bool = true) async -> [SteamInstall] {
        var paths = applicationDirs.map { $0 + "/Steam.app" } + [home.appendingPathComponent("Applications/Steam.app").path]
        if useSpotlight,
           let r = try? await ProcessRunner.run("/usr/bin/mdfind", ["kMDItemCFBundleIdentifier == 'com.valvesoftware.steam'"], timeout: 10) {
            for l in r.output.split(separator: "\n") where l.hasSuffix("Steam.app") { paths.append(String(l)) }
        }
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }.map {
            SteamInstall(path: $0, exists: FileManager.default.fileExists(atPath: $0))
        }
    }
    public static func found(_ all: [SteamInstall]) -> [SteamInstall] { all.filter(\.exists) }
}
