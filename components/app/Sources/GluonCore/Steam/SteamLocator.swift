import Foundation

public enum SteamLocator {
    private static let bundleIdentifier = "com.valvesoftware.steam"

    /// Candidate list: standard locations (always listed, flagged missing) plus Spotlight hits.
    public static func locate(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                              applicationDirs: [String] = ["/Applications"],
                              useSpotlight: Bool = true) async -> [SteamInstall] {
        var paths = applicationDirs.map { $0 + "/Steam.app" }
            + [home.appendingPathComponent("Applications/Steam.app").path]
        if useSpotlight,
           let result = try? await ProcessRunner.run("/usr/bin/mdfind",
                                                     ["kMDItemCFBundleIdentifier == '\(bundleIdentifier)'"],
                                                     timeout: 10) {
            for line in result.output.split(separator: "\n") where line.hasSuffix("Steam.app") {
                paths.append(String(line))
            }
        }
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }.map {
            SteamInstall(path: $0, exists: FileManager.default.fileExists(atPath: $0))
        }
    }

    public static func found(_ all: [SteamInstall]) -> [SteamInstall] { all.filter(\.exists) }

    public static func exists(at path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }
}
