import Foundation

/// Valve's `legacycompat` files: the Windows files games with Steam DRM load at start-up. Linux Steam fills a
/// `legacycompat` folder with them for Proton; macOS Steam has none, so setup fetches them from Valve into Gluon's
/// app-support folder (ADR 0039). SteamStub looks for `Steam.dll` only in the folders above the game's own, so the
/// launcher puts it at the root of the Steam library that holds the game (`GameLibrary`), and records every file it
/// wrote with the hash of what it wrote, so that uninstalling removes exactly those files and only while they are still
/// Gluon's.
/// Valve's `steamclient.dll` and `steamclient64.dll` belong to the prefix's Steam folder (`PrefixSetup` places them,
/// ADR 0040); this type only lists them. Valve's `SteamService.exe` stays in the app-support folder, where the enabler
/// runs it for Steam's CEG step (ADR 0055), and so does `iscriptevaluator.exe`, which the launcher runs when Steam asks
/// for its own (ADR 0072).
public enum LegacyCompat {
    /// The name of Valve's folder, in Gluon's app-support folder (the fetched files), in Valve's package and in Steam.
    public static let folderName = "legacycompat"

    /// Where a fetched file is used.
    public enum Home: Equatable {
        /// The root of the Steam library that holds the game, an ancestor of the game's folder.
        case steamLibrary
        /// The prefix's Steam folder (`PrefixSetup.steamFolder`), the folder `ActiveProcess` names.
        case prefixSteamFolder
        /// Gluon's app-support folder itself: the enabler runs it from there and nothing copies it.
        case appSupport
    }

    /// A file taken from Valve's package, and where it ends up.
    public struct File: Equatable {
        public let name: String
        /// The member's path in Valve's `bins_misc_ubuntu12` zip.
        public let packageMember: String
        public let home: Home
    }

    /// Valve's Steam client DLL for 32-bit and for 64-bit games.
    static let steamClient32 = "steamclient.dll"
    static let steamClient64 = "steamclient64.dll"

    /// Valve's Windows Steam service; its `/extractguids` mode reads a CEG executable's DRM GUIDs, the step Steam for
    /// Linux runs for Proton games and the enabler runs for Gluon's (ADR 0055). The enabler names the same file.
    static let steamService = "SteamService.exe"

    /// Valve's install script evaluator, which Steam runs through the compatibility tool before a game starts
    /// (ADR 0072).
    static let installScriptEvaluator = InstallScriptEvaluator.fileName

    /// The files taken from Valve's package, the only list of them. The overlay renderer is not here because the
    /// overlay is the macOS one.
    public static let files = [
        File(name: "Steam.dll", packageMember: "legacycompat/Steam.dll", home: .steamLibrary),
        File(name: steamClient32, packageMember: steamClient32, home: .prefixSteamFolder),
        File(name: steamClient64, packageMember: steamClient64, home: .prefixSteamFolder),
        File(name: steamService, packageMember: "legacycompat/" + steamService, home: .appSupport),
        File(name: installScriptEvaluator, packageMember: "legacycompat/" + installScriptEvaluator, home: .appSupport),
    ]

    private static let placementsFileName = "legacycompat-placements.txt"

    public static func sourceDir(appSupport: String) -> String { FileSystem.join(appSupport, folderName) }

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

    /// Puts the fetched files at the root of the game's Steam library (`GameLibrary`) when one is missing, or
    /// differs and is one Gluon wrote earlier and nobody changed. A file that is already there and not Gluon's is left
    /// alone and not recorded. Nothing happens for a file that was not fetched or a game outside a library. Placing
    /// is a convenience for the game, never a reason to stop the launch: a failure, a library that fails the checks
    /// included, is a notice and `.failed`.
    static func place(appSupport: String, library: GameLibrary.Lookup, ops: Ops) -> Placement {
        let names = files.filter { $0.home == .steamLibrary }.map(\.name)
        let root: String
        switch library {
        case .noGame, .noLibrary:
            return .complete
        case .unusable(let folder):
            let fetched = names.filter { FileSystem.isFile(FileSystem.join(sourceDir(appSupport: appSupport), $0)) }
            guard !fetched.isEmpty else { return .complete }
            ops.notice("gluon: could not place \(fetched.joined(separator: ", ")) in \(folder): the Steam library "
                + "is not writable, or its steamapps folder fails the checks (ADR 0053)\n")
            return .failed
        case .found(let found):
            root = found.root
        }
        var records = placed(appSupport: appSupport)
        let before = records
        do {
            for name in names {
                try place(name, into: root, appSupport: appSupport, records: &records, ops: ops)
            }
            if records != before {
                try ops.createDirectories(appSupport)
                try ops.writeFile(placementsFile(appSupport: appSupport), text(of: records))
            }
            return .complete
        } catch {
            ops.notice("gluon: could not place \(names.joined(separator: ", ")) in \(root): \(error)\n")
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
