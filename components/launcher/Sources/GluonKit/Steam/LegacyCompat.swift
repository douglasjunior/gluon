import Foundation

/// Valve's `legacycompat` files: the Windows files games with the original SteamStub DRM load at start-up. Linux Steam
/// fills a `legacycompat` folder with them for Proton; macOS Steam has none, so setup fetches them from Valve into
/// Gluon's app-support folder (ADR 0039). SteamStub looks for `Steam.dll` only in the folders above the game's own,
/// so the launcher puts it at the root of the Steam library that holds the game, and records every file it wrote with
/// the hash of what it wrote, so that uninstalling removes exactly those files and only while they are still Gluon's.
public enum LegacyCompat {
    /// The folder of the fetched files in Gluon's app-support folder.
    public static let appSupportFolder = "legacycompat"

    /// The files taken from Valve's `legacycompat` folder, the only list of them. `steamclient*.dll` are not here
    /// because Gluon's `lsteamclient` takes their place, nor the overlay renderer, because the overlay is the macOS one.
    public static let files = ["Steam.dll"]

    private static let placementsFileName = "legacycompat-placements.txt"

    public static func sourceDir(appSupport: String) -> String { FileSystem.join(appSupport, appSupportFolder) }

    /// The record of the files placed in Steam libraries: one `<sha256>\t<absolute path>` line each.
    public static func placementsFile(appSupport: String) -> String { FileSystem.join(appSupport, placementsFileName) }

    /// A file Gluon put in a Steam library and what it wrote there.
    struct Placed: Equatable {
        var path: String
        var sha256: String

        var line: String { sha256 + "\t" + path }

        init(path: String, sha256: String) {
            self.path = path
            self.sha256 = sha256
        }

        init?(line: Substring) {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            self.init(path: String(parts[1]), sha256: String(parts[0]))
        }
    }

    // MARK: Pure: where

    /// The Steam library root of a game folder `<library>/steamapps/common/<game>`: the folder that holds `steamapps`.
    static func libraryRoot(installPath: String) -> String? {
        let parts = installPath.split(separator: "/", omittingEmptySubsequences: true)
        guard let index = parts.indices.last(where: { parts[$0] == "steamapps" }),
              index + 1 < parts.count, parts[index + 1] == "common" else { return nil }
        return "/" + parts[..<index].joined(separator: "/")
    }

    // MARK: Record

    static func placed(appSupport: String) -> [Placed] {
        guard let bytes = FileSystem.readBytes(placementsFile(appSupport: appSupport)) else { return [] }
        return (String(bytes: bytes, encoding: .utf8) ?? "").split(separator: "\n").compactMap(Placed.init(line:))
    }

    /// The files placed so far.
    public static func placements(appSupport: String) -> [String] { placed(appSupport: appSupport).map(\.path) }

    private static func text(of records: [Placed]) -> String { records.map { $0.line + "\n" }.joined() }

    // MARK: Placing

    enum Placement: Equatable {
        /// Every file is in place, or none applies to this game.
        case complete
        /// A file could not be placed or recorded; the game may stop at its copy protection.
        case failed
    }

    /// Puts the fetched files at the root of the game's Steam library when one is missing, or differs and is one
    /// Gluon wrote earlier and nobody changed. A file that is already there and not Gluon's is left alone and not
    /// recorded. Nothing happens for a file that was not fetched or a game outside a `steamapps/common` folder.
    /// Placing is a convenience for the game, never a reason to stop the launch: a failure is a notice and `.failed`.
    static func place(appSupport: String, installPath: String, ops: Ops) -> Placement {
        guard let root = libraryRoot(installPath: installPath), FileSystem.isDir(root) else { return .complete }
        var records = placed(appSupport: appSupport)
        let before = records
        do {
            for name in files {
                try place(name, into: root, appSupport: appSupport, records: &records, ops: ops)
            }
            if records != before {
                try ops.createDirectories(appSupport)
                try ops.writeFile(placementsFile(appSupport: appSupport), text(of: records))
            }
            return .complete
        } catch {
            ops.notice("gluon: could not place \(files.joined(separator: ", ")) in \(root): \(error)\n")
            return .failed
        }
    }

    private static func place(_ name: String, into root: String, appSupport: String, records: inout [Placed],
                              ops: Ops) throws {
        let source = FileSystem.join(sourceDir(appSupport: appSupport), name)
        let destination = FileSystem.join(root, name)
        guard let wanted = Hashing.sha256Hex(file: source) else { return }
        let index = records.firstIndex { $0.path == destination }
        if FileSystem.entryExists(destination) {
            // Only a file Gluon wrote, still as it wrote it, is updated.
            guard let index, records[index].sha256 == Hashing.sha256Hex(file: destination),
                  records[index].sha256 != wanted else { return }
        }
        try ops.copyFile(source, destination)
        let entry = Placed(path: destination, sha256: wanted)
        if let index { records[index] = entry } else { records.append(entry) }
    }

    // MARK: Removing

    public struct Removal: Equatable {
        /// Files deleted.
        public var removed: [String] = []
        /// Files left alone because their content is no longer what Gluon placed; they are forgotten.
        public var changed: [String] = []
        /// Files that could not be deleted; they stay in the record, so a later uninstall tries again.
        public var failed: [String] = []
    }

    /// Deletes the files Gluon placed that still hold what it placed, and updates the record: it keeps only the
    /// files that could not be deleted, and is removed when none is left. A file that is already gone is forgotten.
    /// It changes the disk directly: callers run it under `SetupFlow.perform`, which skips it in a dry run.
    @discardableResult
    public static func removePlacements(appSupport: String) -> Removal {
        var removal = Removal()
        var kept: [Placed] = []
        for entry in placed(appSupport: appSupport) where FileSystem.isFile(entry.path) {
            guard Hashing.sha256Hex(file: entry.path) == entry.sha256 else {
                removal.changed.append(entry.path)
                continue
            }
            if (try? FileSystem.unlink(entry.path)) != nil {
                removal.removed.append(entry.path)
            } else {
                removal.failed.append(entry.path)
                kept.append(entry)
            }
        }
        let record = placementsFile(appSupport: appSupport)
        if kept.isEmpty {
            try? FileSystem.unlink(record)
        } else {
            try? FileSystem.writeText(text(of: kept), to: record)
        }
        return removal
    }
}
