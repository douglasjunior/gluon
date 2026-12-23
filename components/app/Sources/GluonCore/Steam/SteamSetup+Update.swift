import Foundation

/// Step: tell an install made by another build of Gluon, and start Gluon's records over before setting up over it
/// (ADR 0077).
extension SteamSetup {
    /// Something installed is not what this copy of Gluon carries: the tool, the anchor files the enabler reads, or the
    /// enabler in Steam.app. Decided from the files alone. False while no tool is installed, and in a copy of Gluon.app
    /// that holds none.
    public func needsSetupAgain() -> Bool {
        guard toolSourceIsComplete, let toolSource, paths.toolDir.entryExists else { return false }
        let carriedEnabler = toolSource.appendingPathComponent(Self.enablerInTool)
        return !Self.holds(paths.toolDir, filesOf: toolSource)
            || !Self.holds(anchorsDestination, filesOf: Paths.anchorsDir(inTool: toolSource), suffix: ".json")
            || (enablerDestination.entryExists
                && !FileManager.default.contentsEqual(atPath: carriedEnabler.path, andPath: enablerDestination.path))
    }

    /// Every file under `source` whose name ends in `suffix` is under `installed` with the same bytes.
    private static func holds(_ installed: URL, filesOf source: URL, suffix: String = "") -> Bool {
        let fileManager = FileManager.default
        let names = (try? fileManager.subpathsOfDirectory(atPath: source.path)) ?? []
        return names.filter { $0.hasSuffix(suffix) }.allSatisfy { name in
            let carried = source.appendingPathComponent(name)
            return carried.isExistingDirectory
                || fileManager.contentsEqual(atPath: carried.path,
                                             andPath: installed.appendingPathComponent(name).path)
        }
    }

    /// Gluon's settings and per-game files: what an install by another build recorded, which no build reads over.
    public var records: [URL] { [paths.settingsFile, paths.gamesDir] }

    /// Removes `records`, so they read as their defaults. Prefixes, runtimes, the imported toolkit and Steam's files
    /// are not among them.
    public func removeRecords() throws {
        do {
            for record in records where record.entryExists { try FileManager.default.removeItem(at: record) }
        } catch { throw SetupError(wrapping: error) }
    }
}
